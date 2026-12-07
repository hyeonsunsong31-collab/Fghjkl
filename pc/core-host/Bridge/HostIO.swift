import Foundation
#if os(Windows)
import WinSDK
import ucrt
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// Frame transport for kyora-core.
///
/// Wire format (both directions), little endian:
///
///     [u32 header length][u32 binary length][header: UTF-8 JSON][binary bytes]
///
/// The JSON header follows JSON-RPC 2.0 shapes (`id`/`method`/`params`, `id`/`result`, `id`/`error`,
/// notifications without `id`). Large payloads travel in the binary section and are referenced
/// from the JSON as `{"$bin":[offset,length]}`, so audio, frames and meshes never go through base64.
final class HostIO: @unchecked Sendable {
    static let maxFrame = 512 * 1024 * 1024

    private let input: FileHandle
    private let output: FileHandle
    private let writeLock = NSLock()

    /// Takes over the process's standard output for frames.
    ///
    /// The original stdout is duplicated for the protocol, then descriptor 1 is pointed at stderr:
    /// a stray `print` anywhere can then never corrupt a frame. On Windows both streams are
    /// switched to binary mode so the C runtime never rewrites `\n` as `\r\n`.
    static func takeOverStandardStreams() -> HostIO {
        #if os(Windows)
        _ = _setmode(0, _O_BINARY)
        _ = _setmode(1, _O_BINARY)
        let protocolFD = _dup(1)
        _ = _setmode(protocolFD, _O_BINARY)
        _ = _dup2(2, 1)
        #else
        let protocolFD = dup(1)
        _ = dup2(2, 1)
        #endif
        let out = FileHandle(fileDescriptor: protocolFD, closeOnDealloc: false)
        return HostIO(input: FileHandle.standardInput, output: out)
    }

    init(input: FileHandle, output: FileHandle) {
        self.input = input
        self.output = output
    }

    struct Frame {
        var header: Data
        var binary: Data
    }

    /// Reads exactly `count` bytes, or nil at end of stream.
    private func readExactly(_ count: Int) -> Data? {
        if count == 0 { return Data() }
        var data = Data(capacity: count)
        while data.count < count {
            guard let chunk = try? input.read(upToCount: count - data.count), !chunk.isEmpty else { return nil }
            data.append(chunk)
        }
        return data
    }

    func readFrame() -> Frame? {
        guard let head = readExactly(8) else { return nil }
        let headerLength = Int(UInt32(head[head.startIndex]) | UInt32(head[head.startIndex + 1]) << 8
                               | UInt32(head[head.startIndex + 2]) << 16 | UInt32(head[head.startIndex + 3]) << 24)
        let binaryLength = Int(UInt32(head[head.startIndex + 4]) | UInt32(head[head.startIndex + 5]) << 8
                               | UInt32(head[head.startIndex + 6]) << 16 | UInt32(head[head.startIndex + 7]) << 24)
        guard headerLength + binaryLength <= Self.maxFrame else { return nil }
        guard let header = readExactly(headerLength), let binary = readExactly(binaryLength) else { return nil }
        return Frame(header: header, binary: binary)
    }

    func writeFrame(header: Data, binary: Data) {
        var frame = Data(capacity: 8 + header.count + binary.count)
        for value in [UInt32(header.count), UInt32(binary.count)] {
            withUnsafeBytes(of: value.littleEndian) { frame.append(contentsOf: $0) }
        }
        frame.append(header)
        frame.append(binary)
        writeLock.lock()
        defer { writeLock.unlock() }
        try? output.write(contentsOf: frame)
    }
}
