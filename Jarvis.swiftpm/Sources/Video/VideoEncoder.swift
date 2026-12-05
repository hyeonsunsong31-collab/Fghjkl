import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import os

enum VideoEncoderError: Error, LocalizedError {
    case setup(String)
    case write(String)

    var errorDescription: String? {
        switch self {
        case .setup(let what): return "The video writer could not be set up (\(what))."
        case .write(let what): return "Writing the video failed (\(what))."
        }
    }
}

/// Writes frames and a stereo soundtrack into an MP4 file: H.264 picture, AAC sound, on the
/// device's own hardware encoder, with no network.
final class VideoEncoder {
    let url: URL
    let width: Int
    let height: Int
    let fps: Int
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let adaptor: AVAssetWriterInputPixelBufferAdaptor
    private var audioInput: AVAssetWriterInput?
    private var audio: AudioBuffer?
    private var audioFramesWritten: Int = 0
    private var audioFormat: CMAudioFormatDescription?

    init(url: URL, width: Int, height: Int, fps: Int, audio: AudioBuffer?) throws {
        self.url = url
        self.width = width
        self.height = height
        self.fps = fps
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true
        // About 0.12 bits a pixel: 3.3 Mbit/s for 720p at 30 frames a second.
        let bitrate: Int = Swift.max(Int(Double(width * height * fps) * 0.12), 800_000)
        let compression: [String: Any] = [
            AVVideoAverageBitRateKey: bitrate,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
            AVVideoMaxKeyFrameIntervalKey: fps * 2,
            AVVideoExpectedSourceFrameRateKey: fps,
        ]
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: compression,
        ]
        videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        videoInput.expectsMediaDataInRealTime = false
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: Int(kCVPixelFormatType_32BGRA),
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
        ]
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: attributes)
        guard writer.canAdd(videoInput) else { throw VideoEncoderError.setup("video track") }
        writer.add(videoInput)
        if let a = audio, a.frames > 0 {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: a.sampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 160_000,
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            input.expectsMediaDataInRealTime = false
            if writer.canAdd(input) {
                writer.add(input)
                audioInput = input
                self.audio = a
            }
        }
        guard writer.startWriting() else {
            throw VideoEncoderError.setup(writer.error?.localizedDescription ?? "start")
        }
        writer.startSession(atSourceTime: .zero)
    }

    /// An empty frame to draw into (from the writer's pool when it has one).
    func makePixelBuffer() -> CVPixelBuffer? {
        if let pool = adaptor.pixelBufferPool {
            var buffer: CVPixelBuffer?
            let status: CVReturn = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buffer)
            if status == kCVReturnSuccess, let b = buffer { return b }
        }
        var buffer: CVPixelBuffer?
        let attributes: [String: Any] = [
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
        ]
        let status: CVReturn = CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA, attributes as CFDictionary, &buffer)
        return status == kCVReturnSuccess ? buffer : nil
    }

    /// Appends frame number `index`; the sound is kept half a second ahead of the picture so
    /// the writer can interleave them.
    func append(_ buffer: CVPixelBuffer, index: Int) async throws {
        let seconds: Double = Double(index) / Double(fps)
        try await appendAudio(until: seconds + 0.5)
        try await waitUntilReady(videoInput)
        let time = CMTime(value: CMTimeValue(index), timescale: CMTimeScale(fps))
        if !adaptor.append(buffer, withPresentationTime: time) {
            throw VideoEncoderError.write(writer.error?.localizedDescription ?? "frame \(index)")
        }
    }

    /// Closes the file. Returns its address once every byte is written.
    func finish() async throws -> URL {
        try await appendAudio(until: Double.greatestFiniteMagnitude)
        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        let w: AVAssetWriter = writer
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            w.finishWriting { done.resume() }
        }
        guard writer.status == .completed else {
            throw VideoEncoderError.write(writer.error?.localizedDescription ?? "finish")
        }
        return url
    }

    func cancel() {
        writer.cancelWriting()
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: Sound

    private func waitUntilReady(_ input: AVAssetWriterInput) async throws {
        var waited: Int = 0
        while !input.isReadyForMoreMediaData {
            if writer.status == .failed || writer.status == .cancelled {
                throw VideoEncoderError.write(writer.error?.localizedDescription ?? "writer stopped")
            }
            if Task.isCancelled { throw CancellationError() }
            try await Task.sleep(nanoseconds: 2_000_000)
            waited += 1
            if waited > 15_000 { throw VideoEncoderError.write("the encoder stopped accepting data") }
        }
    }

    private func appendAudio(until seconds: Double) async throws {
        guard let input = audioInput, let a = audio else { return }
        let target: Int = seconds >= Double(a.frames) / Double(a.sampleRate) ? a.frames : Int(seconds * Double(a.sampleRate))
        while audioFramesWritten < target {
            let count: Int = Swift.min(4096, target - audioFramesWritten)
            guard let sample = makeAudioSample(a, start: audioFramesWritten, count: count) else {
                throw VideoEncoderError.write("audio buffer")
            }
            try await waitUntilReady(input)
            if !input.append(sample) {
                throw VideoEncoderError.write(writer.error?.localizedDescription ?? "audio")
            }
            audioFramesWritten += count
        }
    }

    /// Interleaved 32-bit float stereo samples as a sample buffer the AAC encoder accepts.
    private func makeAudioSample(_ a: AudioBuffer, start: Int, count: Int) -> CMSampleBuffer? {
        if audioFormat == nil {
            var asbd = AudioStreamBasicDescription()
            asbd.mSampleRate = Float64(a.sampleRate)
            asbd.mFormatID = kAudioFormatLinearPCM
            asbd.mFormatFlags = AudioFormatFlags(kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked)
            asbd.mBytesPerPacket = 8
            asbd.mFramesPerPacket = 1
            asbd.mBytesPerFrame = 8
            asbd.mChannelsPerFrame = 2
            asbd.mBitsPerChannel = 32
            var format: CMAudioFormatDescription?
            let status: OSStatus = CMAudioFormatDescriptionCreate(allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                                                                  magicCookieSize: 0, magicCookie: nil, extensions: nil,
                                                                  formatDescriptionOut: &format)
            guard status == noErr else { return nil }
            audioFormat = format
        }
        guard let format = audioFormat else { return nil }
        var samples = [Float](repeating: 0, count: count * 2)
        a.left.withUnsafeBufferPointer { (l: UnsafeBufferPointer<Float>) in
            a.right.withUnsafeBufferPointer { (r: UnsafeBufferPointer<Float>) in
                samples.withUnsafeMutableBufferPointer { (out: inout UnsafeMutableBufferPointer<Float>) in
                    var i: Int = 0
                    while i < count {
                        let k: Int = start + i
                        out[i * 2] = k < l.count ? l[k] : 0
                        out[i * 2 + 1] = k < r.count ? r[k] : 0
                        i += 1
                    }
                }
            }
        }
        let byteCount: Int = count * 8
        var block: CMBlockBuffer?
        var status: OSStatus = CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
                                                                  blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0,
                                                                  dataLength: byteCount, flags: 0, blockBufferOut: &block)
        guard status == kCMBlockBufferNoErr, let blockBuffer = block else { return nil }
        status = samples.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> OSStatus in
            guard let base = raw.baseAddress else { return -1 }
            return CMBlockBufferReplaceDataBytes(with: base, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteCount)
        }
        guard status == kCMBlockBufferNoErr else { return nil }
        var sample: CMSampleBuffer?
        let time = CMTime(value: CMTimeValue(start), timescale: CMTimeScale(a.sampleRate))
        status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: kCFAllocatorDefault, dataBuffer: blockBuffer,
                                                                      formatDescription: format, sampleCount: count,
                                                                      presentationTimeStamp: time, packetDescriptions: nil,
                                                                      sampleBufferOut: &sample)
        guard status == noErr else { return nil }
        return sample
    }
}
