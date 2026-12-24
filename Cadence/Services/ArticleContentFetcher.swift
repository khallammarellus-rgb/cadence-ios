import Foundation

enum ArticleContentFetcher {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()
    private static let preBlockRegex = try? NSRegularExpression(
        pattern: "<pre[^>]*>(.*?)</pre>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    private static let paragraphRegex = try? NSRegularExpression(
        pattern: "<p[^>]*>(.*?)</p>",
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )

    static func fetchFullText(from url: URL) async -> String? {
        do {
            var request = URLRequest(url: url)
            request.setValue(
                "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
                forHTTPHeaderField: "User-Agent"
            )
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let html = String(data: data, encoding: .utf8) else { return nil }
            return extractArticleBody(from: html)
        } catch {
            return nil
        }
    }

    private static func extractArticleBody(from html: String) -> String? {
        if let maradmin = extractMARADMINBody(from: html) { return maradmin }
        if let preformatted = extractPreBlocks(from: html) { return preformatted }
        if let article = extractTaggedBlock(from: html, tag: "article") { return article }
        if let bodyText = extractByClass("body-text", in: html) { return bodyText }
        if let bodyText = extractByClass("article-body", in: html) { return bodyText }
        if let bodyText = extractByClass("article-content", in: html) { return bodyText }
        return extractParagraphs(from: html)
    }

    private static func extractMARADMINBody(from html: String) -> String? {
        if let preformatted = extractPreBlocks(from: html) {
            let body = MARADMINParser.extractMessageBody(from: preformatted, rssTitle: "")
            if body.count > 80 { return body }
        }

        let plain = RSSFeedParser.plainText(fromHTML: html)
        let body = MARADMINParser.extractMessageBody(from: plain, rssTitle: "")
        return body.count > 40 ? body : nil
    }

    private static func extractPreBlocks(from html: String) -> String? {
        guard let regex = preBlockRegex else {
            return nil
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, range: range)
        let blocks = matches.compactMap { match -> String? in
            guard let r = Range(match.range(at: 1), in: html) else { return nil }
            let text = RSSFeedParser.plainText(fromHTML: String(html[r]))
            return text.isEmpty ? nil : text
        }
        guard !blocks.isEmpty else { return nil }
        return blocks.joined(separator: "\n\n")
    }

    private static func extractTaggedBlock(from html: String, tag: String) -> String? {
        let open = "<\(tag)"
        let close = "</\(tag)>"
        guard let start = html.range(of: open, options: .caseInsensitive),
              let tagEnd = html[start.lowerBound...].range(of: ">"),
              let end = html[tagEnd.upperBound...].range(of: close, options: .caseInsensitive) else { return nil }
        let fragment = String(html[tagEnd.upperBound..<end.lowerBound])
        let text = RSSFeedParser.plainText(fromHTML: fragment)
        return text.isEmpty ? nil : text
    }

    private static func extractByClass(_ className: String, in html: String) -> String? {
        let pattern = "class=\"[^\"]*\(className)[^\"]*\""
        guard let classRange = html.range(of: pattern, options: .regularExpression) else { return nil }
        let startSearch = html[classRange.lowerBound...]
        guard let divStart = startSearch.range(of: "<div", options: .caseInsensitive),
              let divEnd = startSearch[divStart.lowerBound...].range(of: ">") else { return nil }
        let remainder = String(startSearch[divEnd.upperBound...])
        let text = extractBalancedDivContent(remainder)
        let plain = RSSFeedParser.plainText(fromHTML: text)
        return plain.isEmpty ? nil : plain
    }

    private static func extractBalancedDivContent(_ html: String) -> String {
        var depth = 1
        var index = html.startIndex
        var output = ""
        while index < html.endIndex, depth > 0 {
            if let nextDiv = html[index...].range(of: "<div", options: .caseInsensitive) {
                if let closeDiv = html[index..<nextDiv.lowerBound].range(of: "</div>", options: .caseInsensitive) {
                    output += html[index..<closeDiv.upperBound]
                    index = closeDiv.upperBound
                    depth -= 1
                    continue
                }
            }
            if let close = html[index...].range(of: "</div>", options: .caseInsensitive) {
                output += html[index..<close.lowerBound]
                depth -= 1
                index = close.upperBound
            } else {
                output += html[index...]
                break
            }
        }
        return output
    }

    private static func extractParagraphs(from html: String) -> String? {
        guard let regex = paragraphRegex else {
            return nil
        }
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, range: range)
        let paragraphs = matches.compactMap { match -> String? in
            guard let r = Range(match.range(at: 1), in: html) else { return nil }
            let text = RSSFeedParser.plainText(fromHTML: String(html[r]))
            guard !text.isEmpty, !text.lowercased().contains("skip to main") else { return nil }
            return text
        }
        guard !paragraphs.isEmpty else { return nil }
        return paragraphs.joined(separator: "\n\n")
    }
}