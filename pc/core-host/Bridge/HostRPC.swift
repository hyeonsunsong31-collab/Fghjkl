import Foundation

// MARK: - Binary payloads

/// Bytes that travel in the frame's binary section. In JSON a blob is `{"$bin":[offset,length]}`.
struct Blob: Codable, Equatable {
    var data: Data

    init(_ data: Data) { self.data = data }
    init(_ bytes: [UInt8]) { self.data = Data(bytes) }
    init(floats: [Float]) { self.data = floats.withUnsafeBufferPointer { Data(buffer: $0) } }
    init(uint32s: [UInt32]) { self.data = uint32s.withUnsafeBufferPointer { Data(buffer: $0) } }

    var bytes: [UInt8] { [UInt8](data) }
    var floats: [Float] {
        data.withUnsafeBytes { raw in Array(raw.bindMemory(to: Float.self).prefix(raw.count / 4)) }
    }

    private enum Keys: String, CodingKey { case bin = "$bin" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let range = try c.decode([Int].self, forKey: .bin)
        guard range.count == 2, let box = decoder.userInfo[.kyoraBinary] as? BinaryBox else {
            throw DecodingError.dataCorruptedError(forKey: .bin, in: c, debugDescription: "bad $bin reference")
        }
        let start = range[0], length = range[1]
        guard start >= 0, length >= 0, start + length <= box.data.count else {
            throw DecodingError.dataCorruptedError(forKey: .bin, in: c, debugDescription: "$bin out of range")
        }
        data = box.data.subdata(in: (box.data.startIndex + start)..<(box.data.startIndex + start + length))
    }

    func encode(to encoder: Encoder) throws {
        guard let box = encoder.userInfo[.kyoraBinary] as? BinaryBox else {
            throw EncodingError.invalidValue(data, .init(codingPath: encoder.codingPath, debugDescription: "no binary sink"))
        }
        // Keep float/int arrays aligned for zero-copy views on the other side.
        while box.data.count % 8 != 0 { box.data.append(0) }
        let offset = box.data.count
        box.data.append(data)
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode([offset, data.count], forKey: .bin)
    }
}

final class BinaryBox: @unchecked Sendable {
    var data: Data
    init(_ data: Data = Data()) { self.data = data }
}

extension CodingUserInfoKey {
    static let kyoraBinary = CodingUserInfoKey(rawValue: "kyora.binary")!
}

/// A JSON-safe 64-bit value (JavaScript numbers are exact only up to 2^53): sent as a decimal string.
struct U64: Codable, Equatable, Hashable {
    var value: UInt64
    init(_ value: UInt64) { self.value = value }
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let s = try? c.decode(String.self) {
            let t = s.lowercased()
            if t.hasPrefix("0x"), let v = UInt64(t.dropFirst(2), radix: 16) { value = v; return }
            guard let v = UInt64(s) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "not a UInt64: \(s)") }
            value = v
        } else {
            value = try c.decode(UInt64.self)
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(String(value))
    }
}

struct Empty: Codable {}

// MARK: - Errors

struct RPCError: Error, Codable, CustomStringConvertible {
    var code: Int
    var message: String
    var description: String { "\(code): \(message)" }

    static func invalid(_ message: String) -> RPCError { RPCError(code: -32602, message: message) }
    static func notFound(_ message: String) -> RPCError { RPCError(code: -32004, message: message) }
}

// MARK: - Dispatcher

/// How a method runs: `.state` methods touch long-lived objects (brain, scene, detector…) and run on
/// one serial queue in arrival order; `.pure` methods are stateless and run concurrently.
enum MethodLane { case state, pure }

final class KyoraRPC: @unchecked Sendable {
    enum Handler {
        case sync((_ header: Data, _ binary: BinaryBox, _ id: Int) throws -> (Data, Data))
        case async(@Sendable (_ header: Data, _ binary: BinaryBox, _ id: Int) async throws -> (Data, Data))
    }

    let io: HostIO
    private var handlers: [String: (MethodLane, Handler)] = [:]
    let stateQueue = DispatchQueue(label: "kyora.state")
    let pureQueue = DispatchQueue(label: "kyora.pure", attributes: .concurrent)

    private let pendingLock = NSLock()
    private var nextCallID = 1
    private var pending: [Int: CheckedContinuation<(Data, Data), Error>] = [:]

    init(io: HostIO) { self.io = io }

    static func makeEncoder(_ box: BinaryBox) -> JSONEncoder {
        let e = JSONEncoder()
        e.userInfo[.kyoraBinary] = box
        e.nonConformingFloatEncodingStrategy = .convertToString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        return e
    }

    static func makeDecoder(_ box: BinaryBox) -> JSONDecoder {
        let d = JSONDecoder()
        d.userInfo[.kyoraBinary] = box
        d.nonConformingFloatDecodingStrategy = .convertFromString(positiveInfinity: "Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        return d
    }

    private struct ParamsBox<P: Decodable>: Decodable { let params: P? }
    private struct ResultBox<R: Decodable>: Decodable { let result: R }
    private struct Response<R: Encodable>: Encodable { let id: Int; let result: R }
    private struct ErrorResponse: Encodable { let id: Int; let error: RPCError }
    private struct Notification<P: Encodable>: Encodable { let method: String; let params: P }
    private struct Call<P: Encodable>: Encodable { let id: Int; let method: String; let params: P }

    /// Registers a synchronous method.
    func on<P: Decodable, R: Encodable>(_ method: String, _ lane: MethodLane = .state, _ body: @escaping (P) throws -> R) {
        handlers[method] = (lane, .sync { header, box, id in
            let decoder = Self.makeDecoder(box)
            let p: P
            if let decoded = try decoder.decode(ParamsBox<P>.self, from: header).params { p = decoded }
            else if let empty = Empty() as? P { p = empty }
            else { throw RPCError.invalid("missing params for \(method)") }
            let r = try body(p)
            let out = BinaryBox()
            return (try Self.makeEncoder(out).encode(Response(id: id, result: r)), out.data)
        })
    }

    /// Registers an asynchronous method (it may call back into the app with `call`).
    func onAsync<P: Decodable, R: Encodable>(_ method: String, _ body: @escaping @Sendable (P) async throws -> R) {
        handlers[method] = (.pure, .async { header, box, id in
            let decoder = Self.makeDecoder(box)
            let p: P
            if let decoded = try decoder.decode(ParamsBox<P>.self, from: header).params { p = decoded }
            else if let empty = Empty() as? P { p = empty }
            else { throw RPCError.invalid("missing params for \(method)") }
            let r = try await body(p)
            let out = BinaryBox()
            return (try Self.makeEncoder(out).encode(Response(id: id, result: r)), out.data)
        })
    }

    /// Runs `body` on the state queue from async code.
    func onState<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            stateQueue.async { c.resume(with: Result { try body() }) }
        }
    }

    /// Calls a method of the app (reverse call) and waits for its result.
    func call<P: Encodable, R: Decodable>(_ method: String, _ params: P, as: R.Type = R.self) async throws -> R {
        let id: Int = pendingLock.withLock { defer { nextCallID += 1 }; return nextCallID }
        let box = BinaryBox()
        let header = try Self.makeEncoder(box).encode(Call(id: -id, method: method, params: params))
        let (h, b) = try await withCheckedThrowingContinuation { (c: CheckedContinuation<(Data, Data), Error>) in
            pendingLock.withLock { pending[id] = c }
            io.writeFrame(header: header, binary: box.data)
        }
        let rbox = BinaryBox(b)
        return try Self.makeDecoder(rbox).decode(ResultBox<R>.self, from: h).result
    }

    /// Sends a notification to the app.
    func notify<P: Encodable>(_ method: String, _ params: P) {
        let box = BinaryBox()
        guard let header = try? Self.makeEncoder(box).encode(Notification(method: method, params: params)) else { return }
        io.writeFrame(header: header, binary: box.data)
    }

    private struct Head: Decodable {
        let id: Int?
        let method: String?
        let error: RPCError?
    }

    /// Reads frames until stdin closes.
    func serve() {
        let group = DispatchGroup()
        while let frame = io.readFrame() {
            guard let head = try? JSONDecoder().decode(Head.self, from: frame.header) else {
                sendError(id: 0, RPCError(code: -32700, message: "unreadable header"))
                continue
            }
            // A response to one of our reverse calls (its id is negative).
            if head.method == nil, let id = head.id, id < 0 {
                let c = pendingLock.withLock { pending.removeValue(forKey: -id) }
                if let error = head.error { c?.resume(throwing: error) } else { c?.resume(returning: (frame.header, frame.binary)) }
                continue
            }
            guard let method = head.method else { continue }
            let id = head.id
            guard let (lane, handler) = handlers[method] else {
                if let id { sendError(id: id, RPCError(code: -32601, message: "unknown method \(method)")) }
                continue
            }
            let box = BinaryBox(frame.binary)
            let header = frame.header
            group.enter()
            switch handler {
            case .sync(let body):
                (lane == .state ? stateQueue : pureQueue).async { [self] in
                    defer { group.leave() }
                    self.finish(id: id) { try body(header, box, id ?? 0) }
                }
            case .async(let body):
                Task { [self] in
                    defer { group.leave() }
                    do {
                        let (h, b) = try await body(header, box, id ?? 0)
                        if id != nil { self.io.writeFrame(header: h, binary: b) }
                    } catch {
                        if let id { self.sendError(id: id, Self.rpcError(error)) }
                    }
                }
            }
        }
        // Stdin closed: let running work finish, then exit.
        _ = group.wait(timeout: .now() + 10)
    }

    private func finish(id: Int?, _ work: () throws -> (Data, Data)) {
        do {
            let (h, b) = try work()
            if id != nil { io.writeFrame(header: h, binary: b) }
        } catch {
            if let id { sendError(id: id, Self.rpcError(error)) }
        }
    }

    static func rpcError(_ error: Error) -> RPCError {
        if let e = error as? RPCError { return e }
        return RPCError(code: -32000, message: String(describing: error))
    }

    private func sendError(id: Int, _ error: RPCError) {
        let header = (try? JSONEncoder().encode(ErrorResponse(id: id, error: error))) ?? Data()
        io.writeFrame(header: header, binary: Data())
    }
}

// MARK: - Entry point

public enum KyoraHost {
    static let protocolVersion = 1
    static let buildDate = "2026.12.07"

    public static func main(_ arguments: [String]) {
        if arguments.contains("--version") {
            print("kyora-core \(buildDate) protocol \(protocolVersion)")
            return
        }
        let io = HostIO.takeOverStandardStreams()
        let rpc = KyoraRPC(io: io)
        let host = HostState(rpc: rpc)
        host.registerAll()
        rpc.notify("sys.ready", ReadyInfo(protocolVersion: protocolVersion, build: buildDate, pid: Int(ProcessInfo.processInfo.processIdentifier)))
        rpc.serve()
        host.shutdown()
    }

    struct ReadyInfo: Codable { var protocolVersion: Int; var build: String; var pid: Int }
}
