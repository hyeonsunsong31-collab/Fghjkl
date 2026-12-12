import KyoraCore
import Foundation
import UIKit
import ImageIO
import os
#if canImport(ImagePlayground)
import ImagePlayground
#endif

/// A picture for one shot of a photo-based video: a real photograph (with its credit) or an
/// illustration made on the device.
struct ShotPicture {
    var image: CGImage
    var item: MediaItem?
}

/// Gets the pictures for hybrid videos: free photographs from open archives (no account, no
/// key; only licences that allow reuse), or illustrations from Apple's on-device image model.
/// Everything is optional: with no network or no model the video falls back to animation.
enum VideoMediaFetcher {
    private static var session: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 40
        config.httpAdditionalHeaders = ["User-Agent": "JarvisVideo/1.0 (iPad; on-device video maker)"]
        return URLSession(configuration: config)
    }

    static var cache: URL {
        let base: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return JarvisPaths.ensure(base.appendingPathComponent("VideoMedia", isDirectory: true))
    }

    // MARK: Photographs from the open archives

    /// One photograph per shot, searched with the plan's words, in shot order. Shots for
    /// which nothing usable was found are missing from the result.
    static func photographs(for plan: VideoPlan, topic: String, progress: @escaping (Double) -> Void) async -> [Int: ShotPicture] {
        var result: [Int: ShotPicture] = [:]
        var used: Set<String> = []
        let queries: [(MediaProvider, MediaQuery)] = MediaSources.queries(for: plan)
        var byWords: [String: [MediaItem]] = [:]
        // Search each distinct set of words once, best archive first.
        var done: Int = 0
        for (provider, query) in queries {
            if Task.isCancelled { break }
            done += 1
            progress(Double(done) / Double(Swift.max(queries.count, 1)) * 0.5)
            if (byWords[query.text]?.count ?? 0) >= 4 { continue }
            guard let url = MediaSources.searchURL(provider, query) else { continue }
            guard let data = await fetch(url) else { continue }
            let items: [MediaItem] = MediaSources.parse(provider, data, query: query)
            byWords[query.text, default: []] += items
        }
        // A topic search fills the gaps ("northern lights", "whale shark").
        if !topic.isEmpty && byWords.values.allSatisfy({ $0.isEmpty }) {
            let q = MediaQuery(text: topic, kind: .image, count: 10)
            for provider in [MediaProvider.wikimedia, .openverse] {
                guard let url = MediaSources.searchURL(provider, q), let data = await fetch(url) else { continue }
                byWords[topic, default: []] += MediaSources.parse(provider, data, query: q)
            }
        }
        for (index, shot) in plan.shots.enumerated() {
            if Task.isCancelled { break }
            progress(0.5 + 0.5 * Double(index) / Double(Swift.max(plan.shots.count, 1)))
            let words: String = MediaSources.searchWords(setting: shot.setting, timeOfDay: shot.timeOfDay, subjects: shot.actors.map { $0.kind })
            var candidates: [MediaItem] = byWords[words] ?? []
            if candidates.isEmpty { candidates = byWords[topic] ?? [] }
            if candidates.isEmpty { candidates = byWords.values.flatMap { $0 } }
            for item in candidates where !used.contains(item.provider.rawValue + item.id) {
                guard let url = URL(string: item.mediaURL), url.scheme == "https" else { continue }
                guard let image = await downloadImage(url, maxPixels: 2400) else { continue }
                // Too small to fill a frame without looking soft.
                if image.width < 640 || image.height < 360 { continue }
                used.insert(item.provider.rawValue + item.id)
                result[index] = ShotPicture(image: image, item: item)
                break
            }
        }
        Log.tools.info("Video media: \(result.count, privacy: .public) of \(plan.shots.count, privacy: .public) shots got a photograph")
        return result
    }

    private static func fetch(_ url: URL) async -> Data? {
        do {
            let (data, response) = try await session.data(from: url)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            return data
        } catch {
            return nil
        }
    }

    /// Downloads (or reads from the cache) a picture, shrunk to at most `maxPixels` on its long side.
    static func downloadImage(_ url: URL, maxPixels: Int) async -> CGImage? {
        let name: String = String(stableHash(url.absoluteString), radix: 16) + ".img"
        let local: URL = cache.appendingPathComponent(name)
        var data: Data? = try? Data(contentsOf: local)
        if data == nil {
            data = await fetch(url)
            if let d = data, d.count < 40_000_000 { try? d.write(to: local) }
        }
        guard let bytes = data, let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// FNV-1a: the same name for the same address in every launch (Swift's own hash is not).
    static func stableHash(_ text: String) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            h ^= UInt64(byte)
            h = h &* 0x0000_0100_0000_01b3
        }
        return h
    }

    // MARK: Illustrations made on the device

    /// Whether Apple's on-device image model can be used here.
    static var canGenerate: Bool {
        #if canImport(ImagePlayground)
        if #available(iOS 18.4, *) { return true }
        #endif
        return false
    }

    /// One illustration per shot from Image Playground, described from the shot.
    static func illustrations(for plan: VideoPlan, progress: @escaping (Double) -> Void) async -> [Int: ShotPicture] {
        var result: [Int: ShotPicture] = [:]
        #if canImport(ImagePlayground)
        if #available(iOS 18.4, *) {
            let creator: ImageCreator
            do {
                creator = try await ImageCreator()
            } catch {
                Log.tools.error("Video media: Image Playground unavailable: \(error.localizedDescription, privacy: .public)")
                return result
            }
            let styles: [ImagePlaygroundStyle] = [.illustration, .animation, .sketch]
            for (index, shot) in plan.shots.enumerated() {
                if Task.isCancelled { break }
                progress(Double(index) / Double(Swift.max(plan.shots.count, 1)))
                let concepts: [ImagePlaygroundConcept] = [.text(describe(shot))]
                // The first style this device offers.
                for style in styles where result[index] == nil {
                    do {
                        for try await created in creator.images(for: concepts, style: style, limit: 1) {
                            result[index] = ShotPicture(image: created.cgImage, item: nil)
                        }
                    } catch {
                        continue
                    }
                }
            }
        }
        #endif
        return result
    }

    /// A short English description of a shot for the image model.
    static func describe(_ shot: VideoShot) -> String {
        var subjects: [String] = []
        for actor in shot.actors.prefix(3) where !subjects.contains(actor.kind) { subjects.append(actor.kind) }
        let who: String = subjects.isEmpty ? "" : subjects.joined(separator: " and ") + " "
        let place: String = MediaSources.searchWords(setting: shot.setting, timeOfDay: shot.timeOfDay, subjects: [])
        var action: String = ""
        if let a = shot.actors.first?.action, !a.isEmpty, a != "idle" { action = gerund(a) + " " }
        return (who + action + "in a " + place).trimmingCharacters(in: .whitespaces)
    }

    /// "run" → "running", "dance" → "dancing", "fly" → "flying".
    static func gerund(_ verb: String) -> String {
        let doubled: Set<String> = ["run", "swim", "sit", "hop", "dig", "spin", "skip", "jog", "stop", "shop", "get", "hit", "win"]
        if doubled.contains(verb), let last = verb.last { return verb + String(last) + "ing" }
        if verb.hasSuffix("ie") { return String(verb.dropLast(2)) + "ying" }
        if verb.hasSuffix("e") && !verb.hasSuffix("ee") && verb.count > 2 { return String(verb.dropLast()) + "ing" }
        return verb + "ing"
    }
}
