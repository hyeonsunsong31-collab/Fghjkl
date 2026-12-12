import Foundation

/// The readable text inside office documents and e-books, on device and without converters:
/// they are ZIP archives of XML. Word (.docx), Excel (.xlsx), PowerPoint (.pptx),
/// OpenDocument (.odt/.ods/.odp) and EPUB.
public enum DocumentText {
    public static let supported: Set<String> = ["docx", "xlsx", "pptx", "odt", "ods", "odp", "epub"]

    /// The text of the document, or nil when it is not one of the supported kinds (or broken).
    public static func extract(_ bytes: [UInt8], ext rawExt: String, limit: Int = 60_000) -> String? {
        let ext = rawExt.lowercased()
        guard supported.contains(ext), let zip = try? ZipArchive(bytes: bytes) else { return nil }
        func file(_ path: String) -> String? {
            guard let entry = zip.files.first(where: { $0.path == path }), let data = try? zip.data(for: entry) else { return nil }
            return String(decoding: data, as: UTF8.self)
        }
        var text: String?
        switch ext {
        case "docx":
            if let xml = file("word/document.xml") {
                text = stripXML(xml, breaks: ["</w:p>", "<w:br/>", "<w:br />", "<w:cr/>"], tabs: ["<w:tab/>", "<w:tab />"])
            }
        case "pptx":
            let slides = zip.files.map(\.path).filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }
                .sorted { number(in: $0) < number(in: $1) }
            var out: [String] = []
            for (i, path) in slides.enumerated() {
                guard let xml = file(path) else { continue }
                let body = stripXML(xml, breaks: ["</a:p>"], tabs: [])
                if !body.isEmpty { out.append("Slide \(i + 1):\n" + body) }
            }
            text = out.joined(separator: "\n\n")
        case "xlsx":
            text = spreadsheet(zip, file: file)
        case "odt", "ods", "odp":
            if let xml = file("content.xml") {
                text = stripXML(xml, breaks: ["</text:p>", "</text:h>", "<text:line-break/>", "</table:table-row>"],
                                tabs: ["<text:tab/>", "</table:table-cell>"])
            }
        case "epub":
            let pages = zip.files.map(\.path).filter { $0.hasSuffix(".xhtml") || $0.hasSuffix(".html") || $0.hasSuffix(".htm") }.sorted()
            text = pages.compactMap { file($0) }.map { HTMLText.text($0) }.joined(separator: "\n\n")
        default:
            break
        }
        guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t.count > limit ? String(t.prefix(limit)) + "\n…" : t
    }

    /// Excel: rows of cells (shared strings resolved), sheet by sheet.
    private static func spreadsheet(_ zip: ZipArchive, file: (String) -> String?) -> String? {
        var shared: [String] = []
        if let xml = file("xl/sharedStrings.xml") {
            for item in elements("si", in: xml) {
                let parts = elements("t", in: item).map(decodeEntities)
                shared.append(parts.joined())
            }
        }
        let sheets = zip.files.map(\.path).filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { number(in: $0) < number(in: $1) }
        var out: [String] = []
        for (i, path) in sheets.enumerated() {
            guard let xml = file(path) else { continue }
            var rows: [String] = []
            for row in elements("row", in: xml).prefix(500) {
                var cells: [String] = []
                var scan = row[...]
                while let open = scan.range(of: "<c") {
                    let afterOpen = scan[open.upperBound...]
                    guard let tagEnd = afterOpen.firstIndex(of: ">") else { break }
                    let attributes = String(afterOpen[..<tagEnd])
                    if attributes.hasSuffix("/") {                 // empty cell
                        scan = afterOpen[afterOpen.index(after: tagEnd)...]
                        continue
                    }
                    let content = afterOpen[afterOpen.index(after: tagEnd)...]
                    guard let close = content.range(of: "</c>") else { break }
                    let inner = String(content[..<close.lowerBound])
                    let type = attribute("t", in: attributes)
                    let value = elements("v", in: inner).first.map(decodeEntities)
                    let inline = elements("t", in: inner).map(decodeEntities).joined()
                    if type == "s", let v = value, let index = Int(v), index >= 0, index < shared.count {
                        cells.append(shared[index])
                    } else if type == "inlineStr" {
                        cells.append(inline)
                    } else if let v = value {
                        cells.append(v)
                    }
                    scan = content[close.upperBound...]
                }
                if !cells.isEmpty { rows.append(cells.joined(separator: ", ")) }
            }
            if !rows.isEmpty { out.append("Sheet \(i + 1):\n" + rows.joined(separator: "\n")) }
        }
        return out.isEmpty ? nil : out.joined(separator: "\n\n")
    }

    // MARK: XML helpers

    /// Turn markup into text: paragraph ends become new lines, tabs become tabs, tags vanish.
    public static func stripXML(_ xml: String, breaks: [String], tabs: [String]) -> String {
        var s = xml
        for b in breaks { s = s.replacingOccurrences(of: b, with: b + "\n") }
        for t in tabs { s = s.replacingOccurrences(of: t, with: "\t") }
        var out = ""
        out.reserveCapacity(s.count / 2)
        var inTag = false
        for ch in s {
            if ch == "<" { inTag = true; continue }
            if ch == ">" { inTag = false; continue }
            if !inTag { out.append(ch) }
        }
        let lines = decodeEntities(out).components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var cleaned: [String] = []
        for line in lines where !(line.isEmpty && (cleaned.last?.isEmpty ?? true)) { cleaned.append(line) }
        return cleaned.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The inner text of every `<name …>…</name>` element (not nested ones of the same name).
    public static func elements(_ name: String, in xml: String) -> [String] {
        var out: [String] = []
        var scan = xml[...]
        while let open = scan.range(of: "<" + name) {
            let after = scan[open.upperBound...]
            // Must be exactly this element (not <name2 …>).
            guard let next = after.first, next == ">" || next == " " || next == "/" else { scan = after; continue }
            guard let tagEnd = after.firstIndex(of: ">") else { break }
            if after[..<tagEnd].hasSuffix("/") {          // <name/>
                out.append("")
                scan = after[after.index(after: tagEnd)...]
                continue
            }
            let body = after[after.index(after: tagEnd)...]
            guard let close = body.range(of: "</" + name + ">") else { break }
            out.append(String(body[..<close.lowerBound]))
            scan = body[close.upperBound...]
        }
        return out
    }

    public static func attribute(_ name: String, in attributes: String) -> String? {
        guard let r = attributes.range(of: " " + name + "=\"") else { return nil }
        let rest = attributes[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    public static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        var out = s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&apos;", with: "'")
        // Numeric references.
        while let r = out.range(of: "&#") {
            guard let semi = out[r.upperBound...].firstIndex(of: ";") else { break }
            let code = out[r.upperBound..<semi]
            let value: UInt32? = code.hasPrefix("x") || code.hasPrefix("X") ? UInt32(code.dropFirst(), radix: 16) : UInt32(code)
            let replacement = value.flatMap { Unicode.Scalar($0) }.map { String(Character($0)) } ?? ""
            out.replaceSubrange(r.lowerBound...semi, with: replacement)
        }
        return out.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func number(in path: String) -> Int {
        Int(path.filter { $0.isNumber }) ?? 0
    }
}
