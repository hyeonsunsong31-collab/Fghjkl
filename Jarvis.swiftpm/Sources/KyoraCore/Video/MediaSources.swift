import Foundation

/// Free public media for the hybrid videos: real photographs and footage from open
/// archives that need no account or API key. Only reuse-friendly licences are kept, and
/// every item carries the credit line the end titles show.
public enum MediaProvider: String, Codable, CaseIterable {
    case nasa, openverse, wikimedia, archive

    public var displayName: String {
        switch self {
        case .nasa: return "NASA Image and Video Library"
        case .openverse: return "Openverse"
        case .wikimedia: return "Wikimedia Commons"
        case .archive: return "Internet Archive"
        }
    }
}

public enum MediaKind: String, Codable {
    case image, video
}

/// A licence in a common form.
public struct MediaLicense: Codable, Equatable {
    /// "cc0", "pdm", "by", "by-sa", "by-nc", "by-nc-sa", "by-nd", "by-nc-nd", "nasa", or "unknown".
    public var code: String
    public var version: String
    public var url: String

    /// Free to use and change with at most a credit (public domain, CC0, CC BY, CC BY-SA, NASA).
    public var reusable: Bool { ["cc0", "pdm", "nasa", "by", "by-sa"].contains(code) }
    /// Allowed for a personal, non-commercial video when the user accepts it.
    public var nonCommercialOnly: Bool { code == "by-nc" || code == "by-nc-sa" }
    /// No changes allowed (cropping and panning count), so never used.
    public var noDerivatives: Bool { code.contains("nd") }
    public var needsCredit: Bool { !["cc0", "pdm"].contains(code) }

    public var shortName: String {
        switch code {
        case "cc0": return "CC0"
        case "pdm": return "Public Domain"
        case "nasa": return "Courtesy NASA"
        case "unknown": return "licence unknown"
        default: return "CC " + code.uppercased() + (version.isEmpty ? "" : " " + version)
        }
    }

    /// Reads the many ways archives write licences ("CC BY-SA 4.0", "cc-by-sa",
    /// "http://creativecommons.org/licenses/by/3.0/", "Public domain", "pdm", "CC0 1.0"…).
    public static func parse(_ raw: String, version: String = "", url: String = "") -> MediaLicense {
        let s: String = (raw + " " + url).lowercased()
        var v: String = version
        if v.isEmpty {
            // A version number like 4.0, 3.0, 2.5, 2.0 or 1.0 anywhere in the text.
            let scalars: [Character] = Array(s)
            var i: Int = 0
            while i + 2 < scalars.count {
                if scalars[i].isNumber && scalars[i + 1] == "." && scalars[i + 2].isNumber {
                    v = String([scalars[i], scalars[i + 1], scalars[i + 2]])
                    break
                }
                i += 1
            }
        }
        var code: String = "unknown"
        if s.contains("publicdomain/zero") || s.contains("cc0") || s.contains("cc-zero") {
            code = "cc0"
            v = v.isEmpty ? "1.0" : v
        } else if s.contains("public domain") || s.contains("publicdomain") || s.contains("pdm") || s.contains("pd-") || s.hasPrefix("pd ")
                    || s.trimmingCharacters(in: .whitespaces) == "pd" {
            code = "pdm"
        } else if s.contains("by-nc-nd") || s.contains("by nc nd") {
            code = "by-nc-nd"
        } else if s.contains("by-nc-sa") || s.contains("by nc sa") {
            code = "by-nc-sa"
        } else if s.contains("by-nd") || s.contains("by nd") {
            code = "by-nd"
        } else if s.contains("by-nc") || s.contains("by nc") {
            code = "by-nc"
        } else if s.contains("by-sa") || s.contains("by sa") {
            code = "by-sa"
        } else if s.contains("cc by") || s.contains("cc-by") || s.contains("licenses/by/") || s.trimmingCharacters(in: .whitespaces) == "by"
                    || s.hasPrefix("by ") || s.contains("attribution") {
            code = "by"
        }
        if code == "pdm" || code == "unknown" { if code == "pdm" { v = "" } }
        var link: String = url
        if link.isEmpty {
            switch code {
            case "cc0": link = "https://creativecommons.org/publicdomain/zero/1.0/"
            case "pdm": link = "https://creativecommons.org/publicdomain/mark/1.0/"
            case "unknown", "nasa": link = ""
            default: link = "https://creativecommons.org/licenses/\(code)/\(v.isEmpty ? "4.0" : v)/"
            }
        }
        return MediaLicense(code: code, version: code == "cc0" || code == "pdm" ? (code == "cc0" ? "1.0" : "") : v, url: link)
    }

    public static let nasa = MediaLicense(code: "nasa", version: "", url: "https://www.nasa.gov/nasa-brand-center/images-and-media/")

    public init(code: String, version: String, url: String) {
        self.code = code
        self.version = version
        self.url = url
    }
}

/// One photograph or clip found in an archive.
public struct MediaItem: Codable, Equatable {
    public var provider: MediaProvider
    public var kind: MediaKind
    public var id: String
    public var title: String
    public var creator: String
    public var license: MediaLicense
    /// The page to credit and to open.
    public var pageURL: String
    /// The file to download (a large rendition for images, an MP4 for clips).
    public var mediaURL: String
    public var thumbnailURL: String
    public var width: Int
    public var height: Int

    /// "“Title” by Creator (CC BY 4.0), Wikimedia Commons"
    public var credit: String {
        var parts: [String] = []
        let name: String = title.isEmpty ? "Untitled" : title
        if creator.isEmpty || creator.lowercased() == "unknown" {
            parts.append("\u{201C}\(name)\u{201D}")
        } else {
            parts.append("\u{201C}\(name)\u{201D} by \(creator)")
        }
        parts.append("(\(license.shortName))")
        return parts.joined(separator: " ") + ", " + provider.displayName
    }

    public init(provider: MediaProvider, kind: MediaKind, id: String, title: String, creator: String, license: MediaLicense, pageURL: String, mediaURL: String, thumbnailURL: String, width: Int, height: Int) {
        self.provider = provider
        self.kind = kind
        self.id = id
        self.title = title
        self.creator = creator
        self.license = license
        self.pageURL = pageURL
        self.mediaURL = mediaURL
        self.thumbnailURL = thumbnailURL
        self.width = width
        self.height = height
    }
}

/// What to look for: words for the archives and how many results.
public struct MediaQuery: Equatable {
    public var text: String
    public var kind: MediaKind
    public var count: Int = 12
    /// Accept non-commercial licences (a personal video the user keeps).
    public var allowNonCommercial: Bool = false

    public init(text: String, kind: MediaKind, count: Int = 12, allowNonCommercial: Bool = false) {
        self.text = text
        self.kind = kind
        self.count = count
        self.allowNonCommercial = allowNonCommercial
    }
}

/// Search addresses and result readers for each archive.
public enum MediaSources {
    public static func encode(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    public static func searchURL(_ provider: MediaProvider, _ query: MediaQuery) -> URL? {
        let q: String = encode(query.text)
        let n: Int = Swift.min(Swift.max(query.count, 1), 50)
        let s: String
        switch provider {
        case .nasa:
            s = "https://images-api.nasa.gov/search?q=\(q)&media_type=\(query.kind == .video ? "video" : "image")&page_size=\(n)"
        case .openverse:
            // Anonymous requests are allowed (rate limited); filter to licences that allow reuse.
            let licences: String = query.allowNonCommercial ? "cc0,pdm,by,by-sa,by-nc,by-nc-sa" : "cc0,pdm,by,by-sa"
            s = "https://api.openverse.org/v1/\(query.kind == .video ? "audio" : "images")/?q=\(q)&license=\(licences)&page_size=\(n)&mature=false"
        case .wikimedia:
            let filter: String = query.kind == .video ? encode(" filetype:video") : encode(" filetype:bitmap")
            s = "https://commons.wikimedia.org/w/api.php?action=query&format=json&origin=*&generator=search&gsrnamespace=6&gsrsearch=\(q)\(filter)"
                + "&gsrlimit=\(n)&prop=imageinfo&iiprop=url%7Csize%7Cmime%7Cextmetadata&iiurlwidth=1920"
        case .archive:
            let kind: String = query.kind == .video ? "movies" : "image"
            let full: String = "(\(query.text)) AND mediatype:(\(kind)) AND (licenseurl:*creativecommons* OR licenseurl:*publicdomain*)"
            s = "https://archive.org/advancedsearch.php?q=\(encode(full))&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=creator&fl%5B%5D=licenseurl"
                + "&rows=\(n)&output=json"
        }
        return URL(string: s)
    }

    /// Internet Archive items list their files separately.
    public static func archiveFilesURL(identifier: String) -> URL? {
        URL(string: "https://archive.org/metadata/\(encode(identifier))")
    }

    // MARK: Readers

    public static func json(_ data: Data) -> Any? { try? JSONSerialization.jsonObject(with: data) }

    public static func string(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let a = v as? [Any], let s = a.first as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    /// Plain text from the bits of HTML archives put in credits.
    public static func plain(_ html: String) -> String {
        var out: String = ""
        var inTag: Bool = false
        for ch in html {
            if ch == "<" { inTag = true; continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        let entities: [(String, String)] = [("&amp;", "&"), ("&quot;", "\""), ("&#39;", "'"), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " ")]
        for (k, v) in entities { out = out.replacingOccurrences(of: k, with: v) }
        let words: [Substring] = out.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" })
        return words.joined(separator: " ")
    }

    /// Items from a search answer, keeping only usable licences.
    public static func parse(_ provider: MediaProvider, _ data: Data, query: MediaQuery) -> [MediaItem] {
        var items: [MediaItem]
        switch provider {
        case .nasa: items = parseNASA(data, kind: query.kind)
        case .openverse: items = parseOpenverse(data)
        case .wikimedia: items = parseWikimedia(data, kind: query.kind)
        case .archive: items = parseArchive(data, kind: query.kind)
        }
        return items.filter { item in
            if item.license.noDerivatives { return false }
            if item.license.reusable { return true }
            return query.allowNonCommercial && item.license.nonCommercialOnly
        }
    }

    public static func parseNASA(_ data: Data, kind: MediaKind) -> [MediaItem] {
        guard let root = json(data) as? [String: Any], let collection = root["collection"] as? [String: Any],
              let rows = collection["items"] as? [[String: Any]] else { return [] }
        var out: [MediaItem] = []
        for row in rows {
            guard let meta = (row["data"] as? [[String: Any]])?.first else { continue }
            let id: String = string(meta["nasa_id"])
            if id.isEmpty { continue }
            let mediaType: String = string(meta["media_type"])
            if kind == .image && mediaType != "image" { continue }
            if kind == .video && mediaType != "video" { continue }
            var thumb: String = ""
            if let links = row["links"] as? [[String: Any]] {
                thumb = links.first(where: { string($0["rel"]) == "preview" }).map { string($0["href"]) } ?? string(links.first?["href"])
            }
            let center: String = string(meta["center"])
            let photographer: String = string(meta["photographer"])
            let creator: String = !photographer.isEmpty ? photographer : (center.isEmpty ? "NASA" : "NASA/\(center)")
            let base: String = "https://images-assets.nasa.gov/\(kind == .video ? "video" : "image")/\(encode(id))/\(encode(id))"
            let media: String = kind == .video ? base + "~orig.mp4" : base + "~large.jpg"
            out.append(MediaItem(provider: .nasa, kind: kind, id: id, title: string(meta["title"]), creator: creator, license: .nasa,
                                 pageURL: "https://images.nasa.gov/details/\(encode(id))", mediaURL: media, thumbnailURL: thumb, width: 0, height: 0))
        }
        return out
    }

    public static func parseOpenverse(_ data: Data) -> [MediaItem] {
        guard let root = json(data) as? [String: Any], let rows = root["results"] as? [[String: Any]] else { return [] }
        var out: [MediaItem] = []
        for row in rows {
            let id: String = string(row["id"])
            let url: String = string(row["url"])
            if id.isEmpty || url.isEmpty { continue }
            let license = MediaLicense.parse(string(row["license"]), version: string(row["license_version"]), url: string(row["license_url"]))
            out.append(MediaItem(provider: .openverse, kind: .image, id: id, title: string(row["title"]), creator: string(row["creator"]),
                                 license: license, pageURL: string(row["foreign_landing_url"]), mediaURL: url, thumbnailURL: string(row["thumbnail"]),
                                 width: (row["width"] as? Int) ?? 0, height: (row["height"] as? Int) ?? 0))
        }
        return out
    }

    public static func parseWikimedia(_ data: Data, kind: MediaKind) -> [MediaItem] {
        guard let root = json(data) as? [String: Any], let query = root["query"] as? [String: Any],
              let pages = query["pages"] as? [String: Any] else { return [] }
        var rows: [(Int, MediaItem)] = []
        for (_, value) in pages {
            guard let page = value as? [String: Any], let info = (page["imageinfo"] as? [[String: Any]])?.first else { continue }
            let mime: String = string(info["mime"])
            if kind == .image && !mime.hasPrefix("image/") { continue }
            if kind == .video && !mime.hasPrefix("video/") { continue }
            let meta: [String: Any] = (info["extmetadata"] as? [String: Any]) ?? [:]
            func field(_ name: String) -> String { string((meta[name] as? [String: Any])?["value"]) }
            let license = MediaLicense.parse(field("LicenseShortName"), url: field("LicenseUrl"))
            var title: String = plain(field("ObjectName"))
            if title.isEmpty {
                title = string(page["title"]).replacingOccurrences(of: "File:", with: "")
                if let dot = title.lastIndex(of: ".") { title = String(title[..<dot]) }
            }
            let thumb: String = string(info["thumburl"])
            let item = MediaItem(provider: .wikimedia, kind: kind, id: string(page["pageid"]), title: title, creator: plain(field("Artist")),
                                 license: license, pageURL: string(info["descriptionurl"]), mediaURL: kind == .image && !thumb.isEmpty ? thumb : string(info["url"]),
                                 thumbnailURL: thumb, width: (info["width"] as? Int) ?? 0, height: (info["height"] as? Int) ?? 0)
            rows.append(((page["index"] as? Int) ?? 999, item))
        }
        // Keep the search ranking.
        return rows.sorted { $0.0 < $1.0 }.map { $0.1 }
    }

    public static func parseArchive(_ data: Data, kind: MediaKind) -> [MediaItem] {
        guard let root = json(data) as? [String: Any], let response = root["response"] as? [String: Any],
              let docs = response["docs"] as? [[String: Any]] else { return [] }
        var out: [MediaItem] = []
        for doc in docs {
            let id: String = string(doc["identifier"])
            if id.isEmpty { continue }
            let licenseURL: String = string(doc["licenseurl"])
            let license = MediaLicense.parse("", url: licenseURL)
            out.append(MediaItem(provider: .archive, kind: kind, id: id, title: string(doc["title"]), creator: string(doc["creator"]), license: license,
                                 pageURL: "https://archive.org/details/\(encode(id))", mediaURL: "", thumbnailURL: "https://archive.org/services/img/\(encode(id))",
                                 width: 0, height: 0))
        }
        return out
    }

    /// The best playable file of an Internet Archive item (an MP4 of moderate size).
    public static func archiveMediaURL(identifier: String, metadata: Data) -> String? {
        guard let root = json(metadata) as? [String: Any], let files = root["files"] as? [[String: Any]] else { return nil }
        var best: (String, Int)? = nil
        for f in files {
            let name: String = string(f["name"])
            let format: String = string(f["format"]).lowercased()
            let size: Int = Int(string(f["size"])) ?? 0
            let mp4: Bool = name.lowercased().hasSuffix(".mp4") || format.contains("h.264") || format.contains("mpeg4")
            if !mp4 { continue }
            // Prefer files between 2 and 200 MB: big enough to look good, small enough to fetch.
            let score: Int = size > 200_000_000 ? size / 1000 : (size < 2_000_000 ? 400_000_000 - size : 0)
            if best == nil || score < best!.1 { best = (name, score) }
        }
        guard let name = best?.0 else { return nil }
        return "https://archive.org/download/\(encode(identifier))/\(encode(name))"
    }

    // MARK: Asking

    /// Search words for the shots of a plan: the place and the main subjects, in plain
    /// English the archives index (space scenes go to NASA first).
    public static func queries(for plan: VideoPlan, kind: MediaKind = .image) -> [(MediaProvider, MediaQuery)] {
        var out: [(MediaProvider, MediaQuery)] = []
        var seen: Set<String> = []
        for shot in plan.shots {
            let words: String = searchWords(setting: shot.setting, timeOfDay: shot.timeOfDay, subjects: shot.actors.map { $0.kind })
            if seen.contains(words) { continue }
            seen.insert(words)
            let space: Bool = ["space", "moon", "mars"].contains(shot.setting) || shot.actors.contains { ["rocket", "planet", "astronaut"].contains($0.kind) }
            let providers: [MediaProvider] = space ? [.nasa, .wikimedia, .openverse] : [.wikimedia, .openverse, .nasa]
            for p in providers where !(p == .nasa && !space) {
                out.append((p, MediaQuery(text: words, kind: kind, count: 10)))
            }
            if kind == .video { out.append((.archive, MediaQuery(text: words, kind: .video, count: 8))) }
        }
        return out
    }

    public static func searchWords(setting: String, timeOfDay: String, subjects: [String]) -> String {
        let places: [String: String] = [
            "space": "nebula galaxy", "moon": "lunar surface", "mars": "mars surface", "underwater": "coral reef underwater", "beach": "sandy beach",
            "ocean": "ocean waves", "lake": "mountain lake", "forest": "forest trees", "mountains": "mountain landscape", "desert": "desert dunes",
            "snow": "snowy landscape", "city": "city skyline", "village": "village houses", "castle": "medieval castle", "dungeon": "castle dungeon",
            "volcano": "volcano eruption", "sky": "clouds sky", "road": "country road", "room": "living room interior", "meadow": "meadow flowers",
        ]
        var words: String = places[setting] ?? setting
        if timeOfDay == "night" && !["space", "underwater", "dungeon", "room"].contains(setting) { words += " night" }
        if timeOfDay == "sunset" { words += " sunset" }
        let real: Set<String> = ["cat", "dog", "bird", "fish", "whale", "dolphin", "shark", "rabbit", "fox", "bear", "penguin", "frog", "butterfly",
                                 "turtle", "horse", "car", "train", "airplane", "helicopter", "rocket", "boat", "submarine", "balloon", "astronaut"]
        if let subject = subjects.first(where: { real.contains($0) }) { words = subject + " " + words }
        return words
    }
}
