import Foundation

/// Long-lived Core objects owned by the host, addressed from the app by handle ("brain1", "vad3"…).
/// Every access to them happens on the RPC state queue (or, for the lattice, its own queue).
final class HostState: @unchecked Sendable {
    let rpc: KyoraRPC
    private var counter = 0
    private var objects: [String: AnyObject] = [:]
    private let objectsLock = NSLock()

    init(rpc: KyoraRPC) { self.rpc = rpc }

    final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    struct Handle: Codable { var h: String }

    func store(_ prefix: String, _ object: AnyObject) -> Handle {
        objectsLock.withLock {
            counter += 1
            let h = "\(prefix)\(counter)"
            objects[h] = object
            return Handle(h: h)
        }
    }

    func get<T: AnyObject>(_ h: String, _ type: T.Type) throws -> T {
        guard let o = objectsLock.withLock({ objects[h] }) as? T else { throw RPCError.notFound("no object \(h)") }
        return o
    }

    func box<T>(_ h: String, _ type: T.Type) throws -> Box<T> { try get(h, Box<T>.self) }

    func free(_ h: String) { objectsLock.withLock { _ = objects.removeValue(forKey: h) } }

    func registerAll() {
        registerSystem()
        registerLanguage()
        registerNeuro()
        registerAgent()
        registerAudio()
        registerTTS()
        registerAttach()
        registerSpace()
        registerGesture()
        registerStudio()
        registerVideo()
    }

    func shutdown() {
        lattice?.stop()
    }

    // MARK: System

    struct PingResult: Codable { var pong: Bool; var time: Double }
    struct InfoResult: Codable {
        var build: String
        var protocolVersion: Int
        var totalNeurons: U64
        var methods: Int
    }
    struct FreeParams: Codable { var h: String }

    private func registerSystem() {
        rpc.on("sys.ping", .pure) { (_: Empty) in PingResult(pong: true, time: Date().timeIntervalSince1970) }
        rpc.on("sys.info", .pure) { (_: Empty) in
            InfoResult(build: KyoraHost.buildDate, protocolVersion: KyoraHost.protocolVersion,
                       totalNeurons: U64(Lattice3D.totalNeurons), methods: 0)
        }
        rpc.on("sys.free") { [unowned self] (p: FreeParams) -> Empty in self.free(p.h); return Empty() }
        rpc.on("sys.echoBinary", .pure) { (p: EchoParams) in p }
    }
    struct EchoParams: Codable { var text: String; var blob: Blob? }

    // MARK: Lattice (set up by registerNeuro)
    var lattice: LatticeLoop?

    /// Why a phonemizer has no neural G2P (by handle), for kokoro.info. State queue only.
    var kokoroG2PErrors: [String: String] = [:]
}
