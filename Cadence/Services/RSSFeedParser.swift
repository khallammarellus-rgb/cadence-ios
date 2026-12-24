import Foundation

struct RSSFeedEntry {
    let title: String
    let link: URL?
    let summary: String
    let publishedAt: Date
    let guid: String
    let imageURL: URL?
}

enum RSSFeedParser {
    private static let dateFormats = [
        "EEE, dd MMM yyyy HH:mm:ss zzz",
        "EEE, dd MMM yyyy HH:mm:ss Z",
        "yyyy-MM-dd'T'HH:mm:ssZ"
    ]
    // Built once: a formatter or regex costs more to create than to use, and both are safe to share
    // for parsing across threads (the widget extension parses shelves concurrently).
    private static let dateFormatters: [DateFormatter] = dateFormats.map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }
    private static let mediaThumbnailRegex = try? NSRegularExpression(pattern: #"media:thumbnail[^>]+url="([^"]+)""#)
    private static let urlAttributeRegex = try? NSRegularExpression(pattern: #"url="([^"]+)""#)
    private static let srcAttributeRegex = try? NSRegularExpression(pattern: #"src="([^"]+)""#)

    static func parse(_ data: Data) -> [RSSFeedEntry] {
        guard let xml = String(data: data, encoding: .utf8) else { return [] }
        var items: [RSSFeedEntry] = []
        let chunks = xml.components(separatedBy: "<item>")
        for chunk in chunks.dropFirst() {
            guard let end = chunk.range(of: "</item>") else { continue }
            let block = String(chunk[..<end.lowerBound])
            guard let title = tagValue("title", in: block), !title.isEmpty else { continue }

            let link = tagValue("link", in: block).flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let guid = tagValue("guid", in: block) ?? link?.absoluteString ?? title
            let rawDescription = tagValue("description", in: block) ?? ""
            let summary = plainText(fromHTML: rawDescription)
            let pubDate = tagValue("pubDate", in: block).flatMap(parseDate) ?? .now
            let imageURL = mediaThumbnailURL(in: block) ?? enclosureURL(in: block) ?? firstImageURL(in: rawDescription)

            items.append(RSSFeedEntry(
                title: decodeEntities(title),
                link: link,
                summary: summary,
                publishedAt: pubDate,
                guid: guid,
                imageURL: imageURL
            ))
        }
        return items
    }

    private static func tagValue(_ tag: String, in block: String) -> String? {
        let open = "<\(tag)"
        let close = "</\(tag)>"
        guard let start = block.range(of: open),
              let tagEnd = block[start.lowerBound...].range(of: ">") else { return nil }
        let contentStart = tagEnd.upperBound
        guard let end = block[contentStart...].range(of: close) else { return nil }
        let raw = String(block[contentStart..<end.lowerBound])
        return raw
            .replacingOccurrences(of: "<![CDATA[", with: "")
            .replacingOccurrences(of: "]]>", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func mediaThumbnailURL(in block: String) -> URL? {
        guard let range = firstMatch(of: mediaThumbnailRegex, in: block) else {
            return nil
        }
        let fragment = String(block[range])
        guard let urlMatch = firstMatch(of: urlAttributeRegex, in: fragment) else { return nil }
        let matched = String(fragment[urlMatch])
        let urlString = matched
            .replacingOccurrences(of: "url=\"", with: "")
            .replacingOccurrences(of: "\"", with: "")
        return URL(string: urlString)
    }

    private static func enclosureURL(in block: String) -> URL? {
        guard let tag = block.range(of: "<enclosure") else { return nil }
        let fragment = block[tag.lowerBound...]
        guard let end = fragment.range(of: ">") else { return nil }
        let attrs = String(fragment[..<end.upperBound])
        guard let urlMatch = firstMatch(of: urlAttributeRegex, in: attrs) else { return nil }
        let matched = String(attrs[urlMatch])
        let urlString = matched
            .replacingOccurrences(of: "url=\"", with: "")
            .replacingOccurrences(of: "\"", with: "")
        return URL(string: urlString)
    }

    private static func firstImageURL(in html: String) -> URL? {
        guard let match = firstMatch(of: srcAttributeRegex, in: html) else { return nil }
        let fragment = String(html[match])
        let urlString = fragment
            .replacingOccurrences(of: "src=\"", with: "")
            .replacingOccurrences(of: "\"", with: "")
        return URL(string: urlString)
    }

    /// Same result as `text.range(of: pattern, options: .regularExpression)`, with a compiled regex.
    private static func firstMatch(of regex: NSRegularExpression?, in text: String) -> Range<String.Index>? {
        guard let regex,
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return Range(match.range, in: text)
    }

    static func plainText(fromHTML html: String) -> String {
        var text = html
        let tags = ["script", "style"]
        for tag in tags {
            while let start = text.range(of: "<\(tag)", options: .caseInsensitive),
                  let end = text[start.lowerBound...].range(of: "</\(tag)>", options: .caseInsensitive) {
                text.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        text = text.replacingOccurrences(of: "<br>", with: "\n", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<br/>", with: "\n", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<br />", with: "\n", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<p>", with: "\n", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "</p>", with: "\n", options: .caseInsensitive)
        text = text.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        text = decodeEntities(text)
        text = text.replacingOccurrences(of: "\u{00a0}", with: " ")
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    static func firstParagraph(from text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return paragraphs.first ?? text
    }

    private static func parseDate(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        for formatter in dateFormatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return nil
    }

    private static func decodeEntities(_ string: String) -> String {
        string
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }
}