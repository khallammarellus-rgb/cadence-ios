import Foundation

enum MARADMINParser {
    private static let midPattern = #"MARADMIN(?:\s+CANCELLATION)?\s+(\d+/\d+)"#
    private static let headerPattern = #"R \d{6}Z [A-Z]{3} \d{2}"#
    // Compiled once: each message runs these several times.
    private static let midRegex = try? NSRegularExpression(pattern: midPattern, options: .caseInsensitive)
    private static let headerRegex = try? NSRegularExpression(pattern: headerPattern, options: [])
    private static let fieldPrefixes = [
        "MSGID/", "SUBJ/", "REF/", "AUTH/", "GENTEXT/", "RMKS/", "POC/", "CIC/",
        "PRES/", "MAGTF/", "NAVEUR/", "PERSONAL FOR/", "ALCON/", "DTG/"
    ]
    private static let navNoisePatterns = [
        "skip to main content",
        "official website of the united states marine corps",
        "marines.mil",
        "messages display",
        "news messages",
        "search",
        "menu",
        "home",
        "about",
        "community",
        "photos",
        "videos",
        "units",
        "contact",
        "privacy",
        "accessibility",
        "foia",
        "no fear act",
        "breadcrumb",
        "share",
        "print",
        "tags",
        "related",
        "subscribe",
        "social media",
        "cookie",
        "sign up",
        "login",
        "feedback"
    ]

    static func extractMID(from title: String, summary: String) -> String? {
        let combined = "\(summary) \(title)"
        guard let regex = midRegex else {
            return nil
        }
        let range = NSRange(combined.startIndex..<combined.endIndex, in: combined)
        guard let match = regex.firstMatch(in: combined, range: range),
              let capture = Range(match.range(at: 1), in: combined) else {
            return nil
        }
        return String(combined[capture]).uppercased()
    }

    static func displayTitle(rssTitle: String, summary: String) -> String {
        let cleanedRSS = cleanWhitespace(rssTitle)
        if !cleanedRSS.isEmpty, !looksLikeNavigation(cleanedRSS) {
            if let mid = extractMID(from: cleanedRSS, summary: summary) {
                return "MARADMIN \(mid)"
            }
            return cleanedRSS
        }

        if let subject = extractSubject(from: summary) {
            if let mid = extractMID(from: subject, summary: summary) {
                return "MARADMIN \(mid)"
            }
            return subject
        }

        return cleanedRSS.isEmpty ? "MARADMIN" : cleanedRSS
    }

    static func thumbnailTitle(rssTitle: String, summary: String) -> String {
        let cleanedRSS = cleanWhitespace(rssTitle)
        if !cleanedRSS.isEmpty, !looksLikeNavigation(cleanedRSS) {
            return cleanedRSS
        }
        if let subject = extractSubject(from: summary) {
            return subject
        }
        return displayTitle(rssTitle: rssTitle, summary: summary)
    }

    static func extractPreview(from summary: String) -> String {
        if let subject = extractSubject(from: summary) { return subject }
        let plain = RSSFeedParser.plainText(fromHTML: summary)
        return firstMeaningfulLine(from: plain) ?? RSSFeedParser.firstParagraph(from: plain)
    }

    /// Opening of the message's remarks ("GENTEXT/REMARKS/1. Purpose. This MARADMIN ..."), used as
    /// the widget's preview under the subject (which usually matches the title). Nil when there
    /// are no remarks or they are too short to say anything.
    static func remarksPreview(from raw: String, maxLength: Int = 200) -> String? {
        let plain = cleanWhitespace(RSSFeedParser.plainText(fromHTML: raw))
        guard let marker = plain.range(of: #"(?:GENTEXT/REMARKS|RMKS)\s*/"#,
                                       options: [.regularExpression, .caseInsensitive]) else { return nil }
        var text = String(plain[marker.upperBound...])
        // Field terminator, but not the "//" inside a URL.
        if let end = text.range(of: #"(?<!:)//"#, options: .regularExpression) {
            text = String(text[..<end.lowerBound])
        }
        // Drop the paragraph number and a one-word heading ("1. Purpose. ").
        text = text.replacingOccurrences(of: #"^\s*1\s*\.\s*(?:[A-Za-z]+\s*\.\s+)?"#,
                                         with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > maxLength {
            let cut = text.prefix(maxLength)
            let head = cut.lastIndex(of: " ").map { cut[..<$0] } ?? cut
            text = head.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        return text.count >= 40 ? text : nil
    }

    /// Full MARADMIN text starting at the message header (R DTG / MARADMIN) through SUBJ and body.
    static func extractMessageBody(from raw: String, rssTitle: String) -> String {
        let formatted = formatMARADMINBody(
            normalizeMARADMINPlainText(RSSFeedParser.plainText(fromHTML: raw))
        )

        let lines = formatted.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !looksLikeNavigation($0) && !looksLikeURL($0) }

        if let subjIndex = lines.firstIndex(where: { $0.localizedCaseInsensitiveContains("SUBJ/") }) {
            var start = subjIndex
            while start > 0, isMARADMINHeaderLine(lines[start - 1]) {
                start -= 1
            }
            return lines[start...].joined(separator: "\n")
        }

        if let start = lines.firstIndex(where: isMARADMINStartLine) {
            return lines[start...].joined(separator: "\n")
        }

        if let subject = extractSubject(from: raw) {
            return "SUBJ/\(subject)"
        }

        return rssTitle.isEmpty ? extractPreview(from: raw) : "SUBJ/\(rssTitle)"
    }

    private static func extractSubject(from raw: String) -> String? {
        let plain = normalizeMARADMINPlainText(RSSFeedParser.plainText(fromHTML: raw))
        guard let range = plain.range(of: "SUBJ/", options: .caseInsensitive) else { return nil }
        let remainder = plain[range.upperBound...]
        if let end = remainder.range(of: "//") {
            let subject = String(remainder[..<end.lowerBound])
            return cleanWhitespace(subject)
        }

        let subject = remainder
            .split(whereSeparator: { $0 == "\n" || $0 == "/" })
            .first
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        return subject.isEmpty ? nil : cleanWhitespace(subject)
    }

    private static func normalizeMARADMINPlainText(_ text: String) -> String {
        var normalized = text
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)

        if let regex = headerRegex {
            let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            normalized = regex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "\n$0")
        }

        if let regex = midRegex {
            let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            normalized = regex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "\n$0")
        }

        for prefix in fieldPrefixes {
            normalized = normalized.replacingOccurrences(
                of: prefix,
                with: "\n\(prefix)",
                options: .caseInsensitive
            )
        }

        return normalized
    }

    private static func formatMARADMINBody(_ text: String) -> String {
        var output = text
        output = output.replacingOccurrences(of: #"//(?=[A-Z])"#, with: "//\n", options: .regularExpression)
        output = output.replacingOccurrences(of: #"\. {2,}"#, with: ".\n", options: .regularExpression)
        return output
    }

    private static func isMARADMINHeaderLine(_ line: String) -> Bool {
        // Real header lines are short; a long line mentioning "MARADMIN" is the page's
        // collapsed site navigation, which would otherwise be pulled into the message body.
        guard line.count <= 160 else { return false }
        let upper = line.uppercased()
        return upper.hasPrefix("R ") ||
            upper.contains("MARADMIN") ||
            upper.contains("MSGID/")
    }

    private static func isMARADMINStartLine(_ line: String) -> Bool {
        let upper = line.uppercased()
        return isMARADMINHeaderLine(line) ||
            upper.contains("SUBJ/") ||
            upper.hasPrefix("R U S MARINE CORPS")
    }

    private static func firstMeaningfulLine(from plain: String) -> String? {
        plain.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && !looksLikeNavigation($0) && !looksLikeURL($0) }
    }

    private static func looksLikeNavigation(_ text: String) -> Bool {
        let lower = text.lowercased()
        if lower.count > 260 { return false }
        if navNoisePatterns.contains(where: { lower == $0 || lower.hasPrefix($0 + " ") || lower.contains($0) && lower.count < 80 }) {
            return true
        }
        let navKeywordCount = navNoisePatterns.filter { lower.contains($0) }.count
        return navKeywordCount >= 2
    }

    private static func looksLikeURL(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.hasPrefix("http") || lower.contains("www.") || lower.contains(".mil/") && lower.count < 120
    }

    private static func cleanWhitespace(_ text: String) -> String {
        text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}