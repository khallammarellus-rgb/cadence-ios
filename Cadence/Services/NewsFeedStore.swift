import BackgroundTasks
import CryptoKit
import Foundation

@MainActor
final class NewsFeedStore: ObservableObject {
    static let shared = NewsFeedStore()

    @Published private(set) var items: [MediaItem] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastRefreshed: Date?
    @Published private(set) var loadError: String?

    private let marineNewsURL = URL(string: "https://www.marines.mil/DesktopModules/ArticleCS/RSS.ashx?max=10&ContentType=1&Site=481")!
    private let maradminFeedURL = URL(string: "https://www.marines.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=6&Site=481&max=10&category=14336")!
    private let marinePressReleasesURL = URL(string: "https://www.marines.mil/DesktopModules/ArticleCS/RSS.ashx?max=10&ContentType=2&Site=481")!
    
    /// NAVADMIN year page — auto year with fallback if scrape is empty.
    private var navadminsURL: URL {
        let year = Calendar.current.component(.year, from: .now)
        return URL(string: "https://www.mynavyhr.navy.mil/References/Messages/NAVADMIN-\(year)/")!
    }
    private var navadminsFallbackURL: URL {
        let year = Calendar.current.component(.year, from: .now) - 1
        return URL(string: "https://www.mynavyhr.navy.mil/References/Messages/NAVADMIN-\(year)/")!
    }
    /// Official navy.mil news (not filtered DVIDS — keyword filter often returns 0–1 items).
    private let navyNewsURL = URL(string: "https://www.navy.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1067&max=25")!
    private let navyStatementsURL = URL(string: "https://www.navy.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=537&Site=1067&max=10")!

    private let armyAlaractsURL = URL(string: "https://armypubs.army.mil/ProductMaps/PubForm/ALARACT.aspx")!
    private let armyReleasesURL = URL(string: "https://www.army.mil/news/newsreleases")!
    private let armyNewsURL = URL(string: "https://www.army.mil/news")!
    private let armyQualityOfLifeURL = URL(string: "https://www.armyresilience.army.mil/Newsroom/Articles/")!

    private let airForcePolicyURL = URL(string: "https://www.af.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1&isdashboardselected=0&max=20&Category=23594")!
    private let airForceNewsURL = URL(string: "https://www.af.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1&isdashboardselected=0&max=20&Category=744")!
    /// Prefer RSS category for real stories (HTML category page is mostly nav links).
    private let airForceTopStoriesURL = URL(string: "https://www.af.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1&isdashboardselected=0&max=20&Category=755")!

    private let spaceForcePolicyURL = URL(string: "https://www.spaceforce.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1060&isdashboardselected=0&max=20&Category=23960")!
    private let spaceForceNewsURL = URL(string: "https://www.spaceforce.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1060&isdashboardselected=0&max=20&Category=23812")!
    private let spaceForceFieldNewsURL = URL(string: "https://www.spaceforce.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1060&isdashboardselected=0&max=20&Category=23814")!

    private let coastGuardAlcoastURL = URL(string: "https://www.dcms.uscg.mil/General-Messages/ALCOAST/")!
    private let coastGuardMaritimeCommonsURL = URL(string: "https://www.news.uscg.mil/maritime-commons/")!
    private let coastGuardPressReleasesURL = URL(string: "https://www.news.uscg.mil/Press-Releases/")!

    /// WHS Directives Division recent issuances — HTML table, no RSS.
    private let dowDirectivesURL = URL(string: "https://www.esd.whs.mil/DD/Recent-Publications/")!
    private let dowFeedURL = URL(string: "https://www.war.gov/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=945&max=25")!
    private let veteransAffairsFeedURL = URL(string: "https://news.va.gov/feed/")!

    /// Soft 5-minute throttle for full refresh when UI asks often.
    private let softRefreshInterval: TimeInterval = 300
    /// HTML scrapes are heavier — cache per-URL for 45 minutes (was 6h; too sticky while scrapers iterate).
    private let htmlScrapeInterval: TimeInterval = 45 * 60
    private var htmlScrapeCache: [String: (items: [MediaItem], fetchedAt: Date)] = [:]
    /// Shelves the last full refresh covered, widget-only ones included.
    private var lastFullRefreshRows: Set<NewsFeedRow> = []
    /// A full refresh (branch switch, pull-to-refresh) asked for while a pass was running.
    private var fullRefreshQueued = false
    /// A `rows == nil` pass (including its widget-only second pass) is running.
    private var fullPassInFlight = false

    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 25
        return URLSession(configuration: config)
    }()

    private init() {}

    func refreshIfNeeded() async {
        // The in-flight full pass already covers this; don't queue a duplicate full refresh.
        if fullPassInFlight { return }
        // A shelf a widget was set to since the last full refresh skips the throttle: the widget
        // can't load HTML shelves itself and tells the user to open Cadence for them.
        if let lastRefreshed, Date().timeIntervalSince(lastRefreshed) < softRefreshInterval, !items.isEmpty,
           WidgetSnapshotPublisher.requestedWidgetRows().isSubset(of: lastFullRefreshRows) {
            return
        }
        await refresh()
    }

    /// - Parameter rows: Limit the pass to these shelves (background refresh). `nil` polls the UI
    ///   shelves for the current skin plus any extra rows elected for notifications (Custom mode),
    ///   then, in a second pass, any shelves only a Home Screen widget shows.
    func refresh(rows: Set<NewsFeedRow>? = nil) async {
        guard !isLoading else {
            if let rows {
                // Background/alert pass: don't drop it while a (possibly suspended, slow) widget-only
                // or full pass holds isLoading. poll() merges atomically on the main actor and
                // NewsSeenLedger dedupes alerts, so an overlapping poll is safe.
                await poll(rows, isFullRefresh: false)
            } else {
                // The widget-only second pass can run for a while; don't drop a branch switch or
                // pull-to-refresh that lands during it.
                fullRefreshQueued = true
            }
            return
        }
        isLoading = true
        fullPassInFlight = (rows == nil)
        loadError = nil

        let branch = ServiceBranchStore.current
        let appRows = NotificationPreferences.shared.newsRowsToPoll(activeBranch: branch)
        await poll(rows ?? appRows, isFullRefresh: rows == nil)
        guard rows == nil else {
            finishLoading()
            return
        }

        // Widget-only shelves (often slow HTML scrapes) run after the News tab's shelves are in and
        // without holding up the caller. `isLoading` stays set until they finish.
        let widgetOnlyRows = WidgetSnapshotPublisher.requestedWidgetRows().subtracting(appRows)
        lastFullRefreshRows = appRows.union(widgetOnlyRows)
        guard !widgetOnlyRows.isEmpty else {
            finishLoading()
            return
        }
        Task {
            await self.poll(widgetOnlyRows, isFullRefresh: false)
            self.finishLoading()
        }
    }

    private func finishLoading() {
        isLoading = false
        fullPassInFlight = false
        guard fullRefreshQueued else { return }
        fullRefreshQueued = false
        Task { await self.refresh() }
    }

    /// One fetch-and-merge pass. Shelves outside `pollRows` keep their items.
    private func poll(_ pollRows: Set<NewsFeedRow>, isFullRefresh: Bool) async {
        var collected: [MediaItem] = []
        var errors: [String] = []

        await withTaskGroup(of: Result<[MediaItem], Error>.self) { group in
            for row in pollRows {
                group.addTask { await self.fetchResult(for: row) }
            }

            for await result in group {
                switch result {
                case .success(let rowItems):
                    collected.append(contentsOf: rowItems)
                case .failure(let error):
                    errors.append(error.localizedDescription)
                }
            }
        }

        // Dedupe by id if the same item appears twice.
        var seen = Set<UUID>()
        collected = collected.filter { seen.insert($0.id).inserted }
        collected.sort { $0.publishedAt > $1.publishedAt }

        if !collected.isEmpty {
            // Persistent baseline: survives cold launches and background runs. A shelf's first-ever
            // fetch only seeds it (no first-open spam).
            let newlyAdded = NewsSeenLedger.recordAndReturnUnseen(collected)
            // Keep prior items for shelves we did not poll this pass so News tab does not flicker empty
            // for a branch we briefly stopped fetching.
            let polledRows = pollRows
            let retained = items.filter { item in
                guard let row = item.newsRow else { return false }
                return !polledRows.contains(row)
            }
            var merged = retained + collected
            var mergeSeen = Set<UUID>()
            merged = merged.filter { mergeSeen.insert($0.id).inserted }
            merged.sort { $0.publishedAt > $1.publishedAt }
            items = merged
            // A partial (background or widget-only) pass must not satisfy `refreshIfNeeded`'s
            // throttle, or the News tab could open missing the shelves that pass skipped.
            if isFullRefresh {
                lastRefreshed = .now
            }
            loadError = nil
            // Home Screen widget cache (offline keeps last write).
            WidgetSnapshotPublisher.publishNews(items: merged)
            if !newlyAdded.isEmpty {
                // Awaited (not fire-and-forget) so a background refresh posts before it returns.
                await NotificationService.shared.notifyNewNewsItems(newlyAdded)
            }
        } else if items.isEmpty {
            loadError = errors.first ?? "Unable to load news feeds."
        }
    }

    /// Fetch a single shelf — used for skin UI rows and Custom notification polls.
    private func fetchResult(for row: NewsFeedRow) async -> Result<[MediaItem], Error> {
        switch row {
        case .maradmins:
            return await fetchMARADMINsResult()
        case .marineCorps, .marineCorpsNews:
            return await fetchRSSFeedResult(row: .marineCorpsNews, url: marineNewsURL)
        case .marinePressReleases:
            return await fetchRSSFeedResult(row: .marinePressReleases, url: marinePressReleasesURL)
        case .navadmins:
            return await fetchNAVADMINSResult()
        case .navy, .navyNews:
            return await fetchRSSFeedResult(row: .navyNews, url: navyNewsURL)
        case .navyStatements:
            return await fetchRSSFeedResult(row: .navyStatements, url: navyStatementsURL)
        case .armyAlaracts:
            return await fetchHTMLFeedResult(row: .armyAlaracts, url: armyAlaractsURL)
        case .armyReleases:
            return await fetchHTMLFeedResult(row: .armyReleases, url: armyReleasesURL)
        case .armyNews:
            return await fetchHTMLFeedResult(row: .armyNews, url: armyNewsURL)
        case .armyQualityOfLife:
            return await fetchHTMLFeedResult(row: .armyQualityOfLife, url: armyQualityOfLifeURL)
        case .airForcePolicy:
            return await fetchRSSFeedResult(row: .airForcePolicy, url: airForcePolicyURL)
        case .airForceNews:
            return await fetchRSSFeedResult(row: .airForceNews, url: airForceNewsURL)
        case .airForceTopStories:
            return await fetchRSSFeedResult(row: .airForceTopStories, url: airForceTopStoriesURL)
        case .spaceForcePolicy:
            return await fetchRSSFeedResult(row: .spaceForcePolicy, url: spaceForcePolicyURL)
        case .spaceForceNews:
            return await fetchRSSFeedResult(row: .spaceForceNews, url: spaceForceNewsURL)
        case .spaceForceFieldNews:
            return await fetchRSSFeedResult(row: .spaceForceFieldNews, url: spaceForceFieldNewsURL)
        case .coastGuardAlcoast:
            return await fetchHTMLFeedResult(row: .coastGuardAlcoast, url: coastGuardAlcoastURL)
        case .coastGuardMaritimeCommons:
            return await fetchHTMLFeedResult(row: .coastGuardMaritimeCommons, url: coastGuardMaritimeCommonsURL)
        case .coastGuardPressReleases:
            return await fetchHTMLFeedResult(row: .coastGuardPressReleases, url: coastGuardPressReleasesURL)
        case .dowDirectives:
            return await fetchHTMLFeedResult(row: .dowDirectives, url: dowDirectivesURL)
        case .dow:
            return await fetchRSSFeedResult(row: .dow, url: dowFeedURL)
        case .veteransAffairs:
            return await fetchRSSFeedResult(row: .veteransAffairs, url: veteransAffairsFeedURL)
        }
    }

    func items(for row: NewsFeedRow) -> [MediaItem] {
        items.filter { $0.newsRow == row }.sorted { $0.publishedAt > $1.publishedAt }
    }

    // MARK: - MARADMINs (official marines.mil RSS)

    private func fetchMARADMINsResult() async -> Result<[MediaItem], Error> {
        do {
            let data = try await fetchData(from: maradminFeedURL)
            let mapped = await parsedOffMain { RSSFeedParser.parse(data).map { self.maradminItem(from: $0) } }
            return .success(mapped)
        } catch {
            return .failure(error)
        }
    }

    private nonisolated func maradminItem(from entry: RSSFeedEntry) -> MediaItem {
        let mid = MARADMINParser.extractMID(from: entry.title, summary: entry.summary) ?? ""
        let displayTitle = MARADMINParser.displayTitle(rssTitle: entry.title, summary: entry.summary)
        let thumbnailTitle = MARADMINParser.thumbnailTitle(rssTitle: entry.title, summary: entry.summary)
        let preview = MARADMINParser.extractPreview(from: entry.summary)
        let messageBody = MARADMINParser.extractMessageBody(from: entry.summary, rssTitle: entry.title)
        let daysOld = Calendar.current.dateComponents([.day], from: entry.publishedAt, to: .now).day ?? 99

        return MediaItem(
            id: stableUUID(from: "maradmin:\(entry.guid)"),
            title: displayTitle,
            summary: preview.isEmpty ? entry.title : preview,
            body: messageBody.isEmpty ? preview : messageBody,
            type: .news,
            categories: [.activeDuty, .currentEvents],
            audience: [.marine],
            isMature: false,
            publishedAt: entry.publishedAt,
            durationSeconds: nil,
            seriesName: mid.isEmpty ? nil : mid,
            sourceURL: entry.link,
            thumbnailURL: nil,
            thumbnailSymbol: "doc.text.fill",
            thumbnailTint: "gold",
            newsRow: .maradmins,
            coachingRow: nil,
            podcastRow: nil,
            coachingTags: [],
            podcastTags: [],
            runLength: nil,
            isPopular: daysOld <= 3,
            isNew: daysOld <= 2,
            isBeginnerFriendly: false,
            maradminContentID: nil,
            maradminThumbnailTitle: thumbnailTitle,
            trainingPlanDays: nil,
            coachedDistanceMeters: nil,
            coachedDurationSeconds: nil,
            coachedRunMode: nil,
            serviceBranches: [.marineCorps]
        )
    }

    // MARK: - HTML feed crawler & parsing (for non-RSS feeds)

    /// NAVADMIN year page (auto year, fall back to previous year if empty).
    /// Only PDF message links under `/Portals/55/Messages/NAVADMIN/…` — never year-index / ALNAV menu.
    private func fetchNAVADMINSResult() async -> Result<[MediaItem], Error> {
        let primary = await fetchHTMLFeedResult(row: .navadmins, url: navadminsURL)
        if case .success(let items) = primary, !items.isEmpty { return primary }
        return await fetchHTMLFeedResult(row: .navadmins, url: navadminsFallbackURL)
    }

    private func fetchHTMLFeedResult(row: NewsFeedRow, url: URL) async -> Result<[MediaItem], Error> {
        let cacheKey = "\(row.rawValue)|\(url.absoluteString)"
        if let cached = htmlScrapeCache[cacheKey],
           Date().timeIntervalSince(cached.fetchedAt) < htmlScrapeInterval {
            return .success(cached.items)
        }
        do {
            // Prefer RSS/XML if the server happens to return it for this URL.
            let data = try await fetchData(
                from: url,
                accept: "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                referer: url.deletingLastPathComponent().absoluteString
            )
            let parsed: [MediaItem]? = await parsedOffMain {
                if let asXML = self.optionalRSS(from: data, row: row), !asXML.isEmpty {
                    return asXML
                }
                guard let html = String(data: data, encoding: .utf8)
                        ?? String(data: data, encoding: .isoLatin1) else {
                    return nil
                }
                return Array(self.parseHTMLFeed(html, url: url, row: row).prefix(25))
            }
            guard let parsedItems = parsed else {
                return .failure(NewsFeedError.badResponse)
            }
            htmlScrapeCache[cacheKey] = (parsedItems, .now)
            return .success(parsedItems)
        } catch {
            // Soft-fail with stale cache if present.
            if let cached = htmlScrapeCache[cacheKey] {
                return .success(cached.items)
            }
            return .failure(error)
        }
    }

    private nonisolated func optionalRSS(from data: Data, row: NewsFeedRow) -> [MediaItem]? {
        guard let probe = String(data: data.prefix(400), encoding: .utf8)?.lowercased(),
              probe.contains("<rss") || probe.contains("<feed") || probe.contains("<item>") else {
            return nil
        }
        let entries = RSSFeedParser.parse(data)
        guard !entries.isEmpty else { return nil }
        return entries.map { rssItem(from: $0, row: row) }
    }

    /// Row-specific HTML scrapers — avoid site chrome/menu links.
    private nonisolated func parseHTMLFeed(_ html: String, url: URL, row: NewsFeedRow) -> [MediaItem] {
        let raw: [MediaItem]
        switch row {
        case .coastGuardAlcoast:
            // Prefer govdelivery bulletin links in the ALCOAST body (not left-nav chrome).
            raw = scrapeALCOAST(html, pageURL: url, row: row)
        case .coastGuardPressReleases:
            // e.g. /Press-Releases/Article/4550374/department-of-homeland-security-...
            raw = scrapeArticlePathLinks(
                html, pageURL: url, row: row,
                pathContains: "/press-releases/article/"
            )
        case .coastGuardMaritimeCommons:
            // e.g. /maritime-commons/Article/4551087/in-the-coast-guards-latest-issue-...
            raw = scrapeArticlePathLinks(
                html, pageURL: url, row: row,
                pathContains: "/maritime-commons/article/"
            )
        case .navadmins:
            raw = scrapeNAVADMINS(html, pageURL: url, row: row)
        case .armyAlaracts:
            raw = scrapeALARACTS(html, pageURL: url, row: row)
        case .dowDirectives:
            raw = scrapeWHSDirectives(html, pageURL: url, row: row)
        case .armyQualityOfLife:
            // armyresilience Newsroom/Articles listing
            raw = scrapeLinks(
                html, pageURL: url, row: row,
                hrefPredicate: { href in
                    let h = href.lowercased()
                    if h.hasSuffix("/newsroom/") || h.hasSuffix("/articles/") || h.hasSuffix("/newsroom/articles/") {
                        return false
                    }
                    return h.contains("/article/") || h.contains("/articles/")
                        || h.contains("newsroom") && h.contains("article")
                }
            )
        case .armyNews, .armyReleases:
            raw = scrapeLinks(
                html, pageURL: url, row: row,
                hrefPredicate: { href in
                    let h = href.lowercased()
                    if h.contains("#") && (h.split(separator: "#").first?.count ?? 0) < 10 { return false }
                    return h.contains("/article/") || h.contains("/articles/")
                        || (h.contains("/news/") && !h.hasSuffix("/news") && !h.hasSuffix("/news/"))
                }
            )
        case .airForceTopStories:
            // Prefer RSS path (Category 755) via fetchRSS; HTML fallback if ever used.
            raw = scrapeLinks(
                html, pageURL: url, row: row,
                hrefPredicate: { href in
                    let h = href.lowercased()
                    if h.contains("/category/") || h.hasSuffix("/news/") || h.hasSuffix("/newsroom/") { return false }
                    if h.contains("features") && !h.contains("/article") { return false }
                    return h.contains("/article/") || h.contains("/article-display/")
                }
            )
        default:
            raw = scrapeLinks(
                html, pageURL: url, row: row,
                hrefPredicate: { href in
                    let h = href.lowercased()
                    return h.contains("/article/") || h.contains("/navadmin") || h.contains("/messages/")
                }
            )
        }
        // Chronological: newest first (page date when found, else scrape order as proxy).
        return raw.sorted { $0.publishedAt > $1.publishedAt }
    }

    /// USCG press / maritime: only `/…/Article/{numericId}/slug` style links in the listing body.
    private nonisolated func scrapeArticlePathLinks(
        _ html: String,
        pageURL: URL,
        row: NewsFeedRow,
        pathContains: String
    ) -> [MediaItem] {
        var fromAnchors = scrapeLinks(
            html, pageURL: pageURL, row: row,
            hrefPredicate: { href in
                let h = href.lowercased()
                return h.contains(pathContains)
                    && h.range(of: #"/article/\d+"#, options: .regularExpression) != nil
            }
        )
        // Raw href harvest — catches broken nesting / script-escaped URLs DNN sometimes emits.
        if fromAnchors.count < 5 {
            let escaped = NSRegularExpression.escapedPattern(for: pathContains)
            let simplePattern = "(?i)((?:https?://[^\"'<\\s]+)?" + escaped + "\\d+/[a-z0-9][a-z0-9\\-/]*)"
            if let re = try? NSRegularExpression(pattern: simplePattern, options: []) {
                let ns = html as NSString
                var seen = Set(fromAnchors.compactMap { $0.sourceURL?.absoluteString.lowercased() })
                let matches = re.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
                var order = fromAnchors.count
                for m in matches {
                    guard m.numberOfRanges >= 2 else { continue }
                    let href = ns.substring(with: m.range(at: 1))
                        .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    guard let abs = URL(string: href, relativeTo: pageURL)?.absoluteURL else { continue }
                    let key = abs.absoluteString.lowercased()
                    guard !seen.contains(key) else { continue }
                    seen.insert(key)
                    let slug = abs.pathComponents.last ?? ""
                    var title = slug
                        .replacingOccurrences(of: "-", with: " ")
                        .replacingOccurrences(of: "_", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if title.count < 8 {
                        title = fallbackTitle(from: abs, row: row)
                    } else {
                        title = title.capitalized
                    }
                    let loc = m.range.location
                    let ctxStart = max(0, loc - 200)
                    let ctxLen = min(ns.length - ctxStart, 500)
                    let context = ns.substring(with: NSRange(location: ctxStart, length: ctxLen))
                    if let nearby = nearbyAnchorTitle(in: context), nearby.count >= 12 {
                        title = nearby
                    }
                    let articleDate = Date.now.addingTimeInterval(TimeInterval(-order))
                    fromAnchors.append(
                        makeHTMLItem(row: row, url: abs, title: title, publishedAt: articleDate)
                    )
                    order += 1
                    if fromAnchors.count >= 25 { break }
                }
            }
        }
        return fromAnchors
    }

    private nonisolated func nearbyAnchorTitle(in context: String) -> String? {
        guard let re = NewsParsing.nearbyAnchorTitle else { return nil }
        let ns = context as NSString
        let matches = re.matches(in: context, options: [], range: NSRange(location: 0, length: ns.length))
        for m in matches.reversed() {
            guard m.numberOfRanges >= 2 else { continue }
            let t = RSSFeedParser.plainText(fromHTML: ns.substring(with: m.range(at: 1)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = t.lowercased()
            if ["read more", "press releases", "maritime commons", "home", "menu"].contains(lower) { continue }
            if t.count >= 12 { return t }
        }
        return nil
    }

    /// NAVADMINS: only message PDFs like `/Portals/55/Messages/NAVADMIN/NAV2026/NAV26165.pdf`.
    /// Formats title as `NAVADMIN 165/26 — Subject`. Rejects ALNAV/NAVADMIN year menu links.
    private nonisolated func scrapeNAVADMINS(_ html: String, pageURL: URL, row: NewsFeedRow) -> [MediaItem] {
        var result: [MediaItem] = []
        var seen = Set<String>()
        var order = 0

        // Match PDF hrefs (quoted anchors and bare URLs). Filename NAVYYNNN.pdf → NNN/YY.
        guard let re = NewsParsing.navadminPDF else { return [] }
        let ns = html as NSString
        let matches = re.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))

        for m in matches {
            guard m.numberOfRanges >= 4 else { continue }
            var href = ns.substring(with: m.range(at: 1))
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            // Strip query for identity; keep full URL for open.
            if href.hasPrefix("//") { href = "https:" + href }
            guard let abs = URL(string: href, relativeTo: pageURL)?.absoluteURL else { continue }

            // Dedupe on path without query (`?ver=`)
            var comps = URLComponents(url: abs, resolvingAgainstBaseURL: false)
            comps?.query = nil
            let key = (comps?.url ?? abs).absoluteString.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let yearStr = ns.substring(with: m.range(at: 2))
            let fileName = ns.substring(with: m.range(at: 3)).uppercased() // NAV26165.PDF
            let nomenclature = navadminNomenclature(fileName: fileName, yearHint: yearStr)

            // Subject from anchor text or nearby plain text
            let loc = m.range.location
            let ctxStart = max(0, loc - 250)
            let ctxEnd = min(ns.length, loc + m.range.length + 350)
            let context = ns.substring(with: NSRange(location: ctxStart, length: ctxEnd - ctxStart))

            var subject = extractNAVADMINSubject(from: context, href: href)
            if subject.isEmpty {
                subject = fallbackTitle(from: abs, row: row)
            }
            // Avoid year-index labels as subject
            if isYearIndexTitle(subject) { continue }

            let title: String
            if let nomenclature, !subject.uppercased().contains("NAVADMIN") {
                title = "\(nomenclature) — \(subject)"
            } else if let nomenclature, subject.count < 12 {
                title = nomenclature
            } else if subject.uppercased().hasPrefix("NAVADMIN") {
                title = subject
            } else if let nomenclature {
                title = "\(nomenclature) — \(subject)"
            } else {
                title = subject
            }

            // Date: MM/DD/YYYY near the link, or order proxy
            var published = Date.now.addingTimeInterval(TimeInterval(-order))
            if let d = parseNAVADMINNearbyDate(in: context) {
                published = d
            }

            result.append(makeHTMLItem(row: row, url: abs, title: title, publishedAt: published))
            order += 1
            if result.count >= 25 { break }
        }

        // Secondary: table cells sometimes link subject without full /Portals path in first pass
        // (already covered by bare URL scan). If empty, try looser NAV*.pdf under Messages/NAVADMIN.
        if result.isEmpty {
            if let looseRe = NewsParsing.navadminPDFLoose {
                let looseMatches = looseRe.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
                for m in looseMatches {
                    guard m.numberOfRanges >= 2 else { continue }
                    let href = ns.substring(with: m.range(at: 1))
                    guard let abs = URL(string: href, relativeTo: pageURL)?.absoluteURL else { continue }
                    var comps = URLComponents(url: abs, resolvingAgainstBaseURL: false)
                    comps?.query = nil
                    let key = (comps?.url ?? abs).absoluteString.lowercased()
                    guard !seen.contains(key) else { continue }
                    // Still reject year folders without a PDF file name
                    guard abs.path.lowercased().contains(".pdf") else { continue }
                    seen.insert(key)
                    let file = abs.lastPathComponent
                    let nom = navadminNomenclature(fileName: file, yearHint: nil)
                    let subject = file
                        .replacingOccurrences(of: ".pdf", with: "", options: .caseInsensitive)
                        .replacingOccurrences(of: "_", with: " ")
                    let title = nom.map { "\($0) — \(subject)" } ?? subject
                    result.append(makeHTMLItem(
                        row: row, url: abs, title: title,
                        publishedAt: Date.now.addingTimeInterval(TimeInterval(-order))
                    ))
                    order += 1
                    if result.count >= 25 { break }
                }
            }
        }

        return result
    }

    /// `NAV26165.pdf` + year `2026` → `NAVADMIN 165/26`
    private nonisolated func navadminNomenclature(fileName: String, yearHint: String?) -> String? {
        let base = fileName
            .replacingOccurrences(of: ".pdf", with: "", options: .caseInsensitive)
            .uppercased()
        // NAV26165 or NAVADMIN26165
        guard let re = NewsParsing.navadminFileName,
              let m = re.firstMatch(in: base, options: [], range: NSRange(location: 0, length: (base as NSString).length)),
              m.numberOfRanges >= 3 else {
            // Alternate: bare number in path NAV26165 already handled; try /(\d{3})\/(\d{2})/
            return nil
        }
        let ns = base as NSString
        let yy = ns.substring(with: m.range(at: 1))
        var num = ns.substring(with: m.range(at: 2))
        // NAV26165 → yy=26 num=165; if 4-digit num keep as-is
        if num.count == 4, num.hasPrefix("0") {
            num = String(num.drop(while: { $0 == "0" }))
        }
        // Strip leading zeros on message number
        if let n = Int(num) { num = String(n) }
        _ = yearHint
        return "NAVADMIN \(num)/\(yy)"
    }

    private nonisolated func extractNAVADMINSubject(from context: String, href: String) -> String {
        // Prefer text inside the same <a> as this PDF (match on unique file name).
        let fileKey = (URL(string: href)?.lastPathComponent ?? href)
            .components(separatedBy: "?").first ?? href
        let escapedFile = NSRegularExpression.escapedPattern(for: fileKey)
        if let re = try? NSRegularExpression(
            pattern: "href=[\"'][^\"']*\(escapedFile)[^\"']*[\"'][^>]*>(.*?)</a>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) {
            let ns = context as NSString
            if let m = re.firstMatch(in: context, options: [], range: NSRange(location: 0, length: ns.length)),
               m.numberOfRanges >= 2 {
                let t = RSSFeedParser.plainText(fromHTML: ns.substring(with: m.range(at: 1)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                if t.count >= 8, !isYearIndexTitle(t) { return t }
            }
        }
        // Nearby long plain text (subject column next to message number)
        if let re = NewsParsing.navadminSubjectText {
            let ns = context as NSString
            let matches = re.matches(in: context, options: [], range: NSRange(location: 0, length: ns.length))
            for m in matches.reversed() {
                guard m.numberOfRanges >= 2 else { continue }
                let t = RSSFeedParser.plainText(fromHTML: ns.substring(with: m.range(at: 1)))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                if isYearIndexTitle(t) { continue }
                if t.range(of: #"^\d{1,3}/\d{2}$"#, options: .regularExpression) != nil { continue }
                if t.count >= 12 { return t }
            }
        }
        return ""
    }

    private nonisolated func isYearIndexTitle(_ title: String) -> Bool {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        // "ALNAV 2025", "NAVADMIN 2026", "Messages", etc.
        if t.range(of: #"^(ALNAV|NAVADMIN|NAVADMINS?)\s*20\d{2}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        let lower = t.lowercased()
        let reject = [
            "alnav 2024", "alnav 2025", "alnav 2026", "alnav 2027",
            "navadmin 2024", "navadmin 2025", "navadmin 2026", "navadmin 2027",
            "messages", "references", "home", "skip to main content"
        ]
        return reject.contains(lower)
    }

    private nonisolated func parseNAVADMINNearbyDate(in context: String) -> Date? {
        // Page often shows **07/13/2026** next to message number
        if let re = NewsParsing.slashDate,
           let m = re.firstMatch(in: context, options: [], range: NSRange(location: 0, length: (context as NSString).length)),
           m.numberOfRanges >= 4 {
            let ns = context as NSString
            let mm = Int(ns.substring(with: m.range(at: 1))) ?? 1
            let dd = Int(ns.substring(with: m.range(at: 2))) ?? 1
            let yyyy = ns.substring(with: m.range(at: 3))
            return parseHTMLDate(String(format: "%@-%02d-%02d", yyyy, mm, dd))
        }
        return nil
    }

    /// Army Publishing Directorate ALARACT grid — no RSS. Rows: NUMBER, STATUS, DATE, TITLE → Details.aspx?PUB_ID=.
    private nonisolated func scrapeALARACTS(_ html: String, pageURL: URL, row: NewsFeedRow) -> [MediaItem] {
        var result: [MediaItem] = []
        var seen = Set<String>()
        guard let rowRe = NewsParsing.tableRow else { return [] }
        let ns = html as NSString
        let rows = rowRe.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        for match in rows {
            let rowHTML = ns.substring(with: match.range)
            let cells = htmlTableCells(in: rowHTML)
            guard cells.count >= 4 else { continue }
            let number = cells[0]
            guard number.uppercased().contains("ALARACT") else { continue }
            let dateStr = cells[2]
            let subject = cells[3]
            guard let href = firstHREF(in: rowHTML, containing: "Details.aspx"),
                  let abs = URL(string: href, relativeTo: pageURL)?.absoluteURL else { continue }
            let key = abs.absoluteString.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let title: String
            if subject.uppercased().contains("ALARACT") {
                title = subject
            } else if subject.count >= 8 {
                title = "\(number) — \(subject)"
            } else {
                title = number
            }
            let published = parseHTMLDate(dateStr)
            result.append(makeHTMLItem(row: row, url: abs, title: title, publishedAt: published))
            if result.count >= 25 { break }
        }
        return result
    }

    /// WHS Directives Division recent issuances table — no RSS. Date | Issuance | Title, PDF when linked.
    private nonisolated func scrapeWHSDirectives(_ html: String, pageURL: URL, row: NewsFeedRow) -> [MediaItem] {
        var result: [MediaItem] = []
        var seen = Set<String>()
        guard let issuanceRe = NewsParsing.whsIssuance,
              let rowRe = NewsParsing.tableRow else { return [] }

        let ns = html as NSString
        let rows = rowRe.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        for match in rows {
            let rowHTML = ns.substring(with: match.range)
            let cells = htmlTableCells(in: rowHTML)
            let joined = cells.joined(separator: " | ")
            guard let issMatch = issuanceRe.firstMatch(
                in: joined,
                options: [],
                range: NSRange(location: 0, length: (joined as NSString).length)
            ), issMatch.numberOfRanges >= 2 else { continue }
            let issuance = (joined as NSString).substring(with: issMatch.range(at: 1))
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !seen.contains(issuance.lowercased()) else { continue }
            seen.insert(issuance.lowercased())

            var dateStr = ""
            var title = ""
            if cells.count >= 3 {
                dateStr = cells[0]
                let rest = cells.dropFirst().filter { !$0.localizedCaseInsensitiveContains(issuance) || $0.count > issuance.count + 8 }
                title = rest.last ?? ""
                if title.localizedCaseInsensitiveContains(issuance), cells.count >= 3 {
                    title = cells[2]
                }
            } else {
                title = joined
            }
            title = title
                .replacingOccurrences(of: #"^["“]|["”]$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if title.count < 8 { title = issuance }
            let display = title.uppercased().contains(issuance.uppercased()) ? title : "\(issuance) — \(title)"

            var itemURL = pageURL
            if let href = firstHREF(in: rowHTML, containing: ".pdf")
                ?? firstHREF(in: rowHTML, containing: "/Portals/")
                ?? firstHREF(in: rowHTML, containing: "issuance"),
               let abs = URL(string: href, relativeTo: pageURL)?.absoluteURL {
                itemURL = abs
            }
            let published = dateStr.isEmpty ? Date.now.addingTimeInterval(TimeInterval(-result.count)) : parseHTMLDate(dateStr)
            result.append(makeHTMLItem(row: row, url: itemURL, title: display, publishedAt: published))
            if result.count >= 25 { break }
        }
        if result.isEmpty {
            result = scrapeWHSDirectivesLoose(html, pageURL: pageURL, row: row)
        }
        return result
    }

    /// Fallback when the WHS listing is not a `<table>` — date + issuance + quoted title in page text.
    private nonisolated func scrapeWHSDirectivesLoose(_ html: String, pageURL: URL, row: NewsFeedRow) -> [MediaItem] {
        guard let re = NewsParsing.whsLooseRow else { return [] }
        let ns = html as NSString
        var seen = Set<String>()
        var result: [MediaItem] = []
        let matches = re.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        for m in matches {
            guard m.numberOfRanges >= 4 else { continue }
            let dateStr = ns.substring(with: m.range(at: 1))
            let issuance = ns.substring(with: m.range(at: 2))
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            let title = ns.substring(with: m.range(at: 3)).trimmingCharacters(in: .whitespacesAndNewlines)
            let key = issuance.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let display = "\(issuance) — \(title)"
            result.append(makeHTMLItem(row: row, url: pageURL, title: display, publishedAt: parseHTMLDate(dateStr)))
            if result.count >= 25 { break }
        }
        return result
    }

    private nonisolated func htmlTableCells(in rowHTML: String) -> [String] {
        guard let re = NewsParsing.tableCell else { return [] }
        let ns = rowHTML as NSString
        return re.matches(in: rowHTML, options: [], range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges >= 2 else { return nil }
            let text = RSSFeedParser.plainText(fromHTML: ns.substring(with: m.range(at: 1)))
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }
    }

    private nonisolated func firstHREF(in html: String, containing needle: String) -> String? {
        guard let re = NewsParsing.href else { return nil }
        let ns = html as NSString
        let matches = re.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
        for m in matches {
            guard m.numberOfRanges >= 2 else { continue }
            let href = ns.substring(with: m.range(at: 1))
            if href.localizedCaseInsensitiveContains(needle), !href.lowercased().hasPrefix("javascript:") {
                return href.replacingOccurrences(of: "&amp;", with: "&")
            }
        }
        return nil
    }

    /// ALCOAST: govdelivery bulletin URLs + descriptive ALCOAST titles from surrounding text.
    private nonisolated func scrapeALCOAST(_ html: String, pageURL: URL, row: NewsFeedRow) -> [MediaItem] {
        var items = scrapeLinks(
            html, pageURL: pageURL, row: row,
            hrefPredicate: { href in
                let h = href.lowercased()
                return h.contains("content.govdelivery.com") && h.contains("/bulletins/")
            },
            titleEnricher: { href, anchor, context in
                self.enrichALCOASTTitle(href: href, anchor: anchor, context: context)
            }
        )
        // Second pass: bare URLs not wrapped cleanly in <a>
        if let re = NewsParsing.alcoastBulletinURL {
            let ns = html as NSString
            var seen = Set(items.compactMap { $0.sourceURL?.absoluteString.lowercased() })
            let matches = re.matches(in: html, options: [], range: NSRange(location: 0, length: ns.length))
            var order = items.count
            for m in matches {
                let full = ns.substring(with: m.range)
                let key = full.lowercased()
                guard !seen.contains(key) else { continue }
                seen.insert(key)
                guard let abs = URL(string: full) else { continue }
                let searchStart = max(0, m.range.location - 350)
                let searchEnd = min(ns.length, m.range.location + m.range.length + 400)
                let context = ns.substring(with: NSRange(location: searchStart, length: searchEnd - searchStart))
                var title = enrichALCOASTTitle(href: full, anchor: "", context: context)
                if title.count < 12 {
                    title = enrichALCOASTTitle(href: full, anchor: "", context: context)
                }
                var articleDate = Date.now.addingTimeInterval(TimeInterval(-order))
                if let d = parseALCOASTDate(from: title) { articleDate = d }
                items.append(makeHTMLItem(row: row, url: abs, title: title, publishedAt: articleDate))
                order += 1
                if items.count >= 25 { break }
            }
        }
        return items
    }

    private nonisolated func makeHTMLItem(row: NewsFeedRow, url: URL, title: String, publishedAt: Date) -> MediaItem {
        let daysOld = Calendar.current.dateComponents([.day], from: publishedAt, to: .now).day ?? 99
        return MediaItem(
            id: stableUUID(from: "\(row.rawValue):\(url.absoluteString)"),
            title: title,
            summary: title,
            body: title,
            type: .news,
            categories: categories(for: row),
            audience: audience(for: row),
            isMature: false,
            publishedAt: publishedAt,
            durationSeconds: nil,
            seriesName: nil,
            sourceURL: url,
            thumbnailURL: nil,
            thumbnailSymbol: thumbnailSymbol(for: row),
            thumbnailTint: row.serviceBranches.contains(.marineCorps) ? "gold" : "scarlet",
            newsRow: row,
            coachingRow: nil,
            podcastRow: nil,
            coachingTags: [],
            podcastTags: [],
            runLength: nil,
            isPopular: daysOld <= 3,
            isNew: daysOld <= 1,
            isBeginnerFriendly: false,
            maradminContentID: nil,
            maradminThumbnailTitle: nil,
            trainingPlanDays: nil,
            coachedDistanceMeters: nil,
            coachedDurationSeconds: nil,
            coachedRunMode: nil,
            serviceBranches: row.serviceBranches
        )
    }

    private nonisolated func scrapeLinks(
        _ html: String,
        pageURL: URL,
        row: NewsFeedRow,
        hrefPredicate: (String) -> Bool,
        titleEnricher: ((String, String, String) -> String)? = nil
    ) -> [MediaItem] {
        var result: [MediaItem] = []
        guard let linkRegex = NewsParsing.anchor else { return [] }
        let dateRegex = NewsParsing.pageDate

        let nsHtml = html as NSString
        let matches = linkRegex.matches(in: html, options: [], range: NSRange(location: 0, length: nsHtml.length))
        var seen = Set<String>()
        var order = 0

        for match in matches {
            guard match.numberOfRanges >= 3 else { continue }
            let href = nsHtml.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let anchorBody = nsHtml.substring(with: match.range(at: 2))
            guard hrefPredicate(href) else { continue }

            guard let absoluteURL = URL(string: href, relativeTo: pageURL)?.absoluteURL else { continue }
            let key = absoluteURL.absoluteString.lowercased()
            // Drop pure section landings (no article id / bulletin id).
            if key.hasSuffix("/press-releases/") || key.hasSuffix("/maritime-commons/")
                || key.hasSuffix("/alcoast/") || key.hasSuffix("/general-messages/") {
                continue
            }
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let tagRange = match.range(at: 0)
            let fullTag = nsHtml.substring(with: tagRange)
            var title = linkTitleAttribute(fullTag) ?? RSSFeedParser.plainText(fromHTML: anchorBody)
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)

            let searchStart = max(0, tagRange.location - 400)
            let searchEnd = min(nsHtml.length, tagRange.location + tagRange.length + 500)
            let context = nsHtml.substring(with: NSRange(location: searchStart, length: searchEnd - searchStart))

            if let enricher = titleEnricher {
                title = enricher(href, title, context)
            }
            title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            // Reject menu chrome / year-index shelves (ALNAV 2025, NAVADMIN 2026, …)
            let rejectTitles = ["home", "menu", "skip", "login", "search", "newsroom", "features", "press releases", "maritime commons", "alcoast", "general messages", "more", "read more"]
            if rejectTitles.contains(title.lowercased()) { continue }
            if isYearIndexTitle(title) { continue }
            if key.contains("alnav-20") || key.range(of: #"navadmin-20\d{2}/?$"#, options: .regularExpression) != nil {
                continue
            }
            guard title.count >= 8 || key.contains("govdelivery") || key.contains("/article/") else { continue }
            if title.count < 8 {
                title = fallbackTitle(from: absoluteURL, row: row)
            }

            var articleDate = Date.now.addingTimeInterval(TimeInterval(-order)) // stable order if no date
            if let dateRegex,
               let dateMatch = dateRegex.firstMatch(in: context, options: [], range: NSRange(location: 0, length: (context as NSString).length)) {
                let dateStr = (context as NSString).substring(with: dateMatch.range)
                articleDate = parseHTMLDate(dateStr)
            } else if let fromTitle = parseALCOASTDate(from: title) {
                articleDate = fromTitle
            }

            let daysOld = Calendar.current.dateComponents([.day], from: articleDate, to: .now).day ?? 99
            result.append(
                MediaItem(
                    id: stableUUID(from: "\(row.rawValue):\(absoluteURL.absoluteString)"),
                    title: title,
                    summary: title,
                    body: title,
                    type: .news,
                    categories: categories(for: row),
                    audience: audience(for: row),
                    isMature: false,
                    publishedAt: articleDate,
                    durationSeconds: nil,
                    seriesName: nil,
                    sourceURL: absoluteURL,
                    thumbnailURL: nil,
                    thumbnailSymbol: thumbnailSymbol(for: row),
                    thumbnailTint: row.serviceBranches.contains(.marineCorps) ? "gold" : "scarlet",
                    newsRow: row,
                    coachingRow: nil,
                    podcastRow: nil,
                    coachingTags: [],
                    podcastTags: [],
                    runLength: nil,
                    isPopular: daysOld <= 3,
                    isNew: daysOld <= 1,
                    isBeginnerFriendly: false,
                    maradminContentID: nil,
                    maradminThumbnailTitle: nil,
                    trainingPlanDays: nil,
                    coachedDistanceMeters: nil,
                    coachedDurationSeconds: nil,
                    coachedRunMode: nil,
                    serviceBranches: row.serviceBranches
                )
            )
            order += 1
            if result.count >= 25 { break }
        }
        return result
    }

    private nonisolated func linkTitleAttribute(_ fullTag: String) -> String? {
        let ns = fullTag as NSString
        guard let re = NewsParsing.titleAttribute,
              let m = re.firstMatch(in: fullTag, options: [], range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 2 else { return nil }
        return ns.substring(with: m.range(at: 1))
    }

    /// Prefer descriptive ALCOAST line from context (govdelivery anchors are often short/empty).
    private nonisolated func enrichALCOASTTitle(href: String, anchor: String, context: String) -> String {
        let cleanedAnchor = RSSFeedParser.plainText(fromHTML: anchor)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if cleanedAnchor.count >= 20, cleanedAnchor.uppercased().contains("ALCOAST") {
            return cleanedAnchor
        }
        // e.g. ALCOAST 223/26 - JUL 2026 ANNOUNCING THE 2025 JOHN J. JASKOT …
        if let re = NewsParsing.alcoastLine {
            let ns = context as NSString
            let matches = re.matches(in: context, options: [], range: NSRange(location: 0, length: ns.length))
            if let m = matches.first {
                var title = ns.substring(with: m.range)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                title = RSSFeedParser.plainText(fromHTML: title)
                    .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                if title.count >= 16 { return title }
            }
        }
        // title="…" near the link
        if let re = NewsParsing.alcoastTitleAttribute {
            let ns = context as NSString
            if let m = re.firstMatch(in: context, options: [], range: NSRange(location: 0, length: ns.length)),
               m.numberOfRanges >= 2 {
                return ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if cleanedAnchor.count >= 12 { return cleanedAnchor }
        if let id = href.split(separator: "/").last, !id.isEmpty {
            return "ALCOAST bulletin \(id)"
        }
        return cleanedAnchor.isEmpty ? "ALCOAST message" : cleanedAnchor
    }

    private nonisolated func parseALCOASTDate(from title: String) -> Date? {
        // "JUL 2026" or "JULY 2026"
        let re = NewsParsing.monthYear
        let ns = title as NSString
        guard let m = re?.firstMatch(in: title, options: [], range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges >= 3 else { return nil }
        let mon = ns.substring(with: m.range(at: 1))
        let year = ns.substring(with: m.range(at: 2))
        return parseHTMLDate("\(mon) 1, \(year)")
    }

    private nonisolated func fallbackTitle(from url: URL, row: NewsFeedRow) -> String {
        let last = url.lastPathComponent
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
        if last.count >= 8 { return last.capitalized }
        return row.title
    }

    private nonisolated func parseHTMLDate(_ string: String) -> Date {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        for formatter in NewsParsing.htmlDateFormatters {
            if let date = formatter.date(from: trimmed) { return date }
        }
        return .now
    }

    // MARK: - RSS feeds (DOW)

    private func fetchRSSFeedResult(row: NewsFeedRow, url: URL) async -> Result<[MediaItem], Error> {
        do {
            let data = try await fetchData(from: url)
            let mapped = await parsedOffMain { RSSFeedParser.parse(data).map { self.rssItem(from: $0, row: row) } }
            return .success(mapped)
        } catch {
            return .failure(error)
        }
    }

    private nonisolated func rssItem(from entry: RSSFeedEntry, row: NewsFeedRow) -> MediaItem {
        let preview = RSSFeedParser.firstParagraph(from: entry.summary)
        let daysOld = Calendar.current.dateComponents([.day], from: entry.publishedAt, to: .now).day ?? 99

        return MediaItem(
            id: stableUUID(from: "\(row.rawValue):\(entry.guid)"),
            title: entry.title,
            summary: preview,
            body: preview,
            type: .news,
            categories: categories(for: row),
            audience: audience(for: row),
            isMature: false,
            publishedAt: entry.publishedAt,
            durationSeconds: nil,
            seriesName: nil,
            sourceURL: entry.link,
            thumbnailURL: entry.imageURL,
            thumbnailSymbol: thumbnailSymbol(for: row),
            thumbnailTint: row.serviceBranches.contains(.marineCorps) ? "gold" : "scarlet",
            newsRow: row,
            coachingRow: nil,
            podcastRow: nil,
            coachingTags: [],
            podcastTags: [],
            runLength: nil,
            isPopular: daysOld <= 3,
            isNew: daysOld <= 1,
            isBeginnerFriendly: false,
            maradminContentID: nil,
            maradminThumbnailTitle: nil,
            trainingPlanDays: nil,
            coachedDistanceMeters: nil,
            coachedDurationSeconds: nil,
            coachedRunMode: nil,
            serviceBranches: row.serviceBranches
        )
    }

    /// Feeds and pages are parsed off the main actor: a 50-item feed takes ~20 ms, a page scrape more,
    /// and the News tab's shelves load at launch. Parsing helpers are `nonisolated` for this.
    private nonisolated func parsedOffMain<T: Sendable>(_ parse: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: .userInitiated, operation: parse).value
    }

    private func fetchData(
        from url: URL,
        accept: String = "application/rss+xml, application/xml, text/xml, */*",
        referer: String? = nil
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let referer, !referer.isEmpty {
            request.setValue(referer, forHTTPHeaderField: "Referer")
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw NewsFeedError.badResponse
        }
        guard (200...299).contains(http.statusCode), !data.isEmpty else {
            throw NewsFeedError.httpStatus(http.statusCode)
        }
        return data
    }

    private nonisolated func categories(for row: NewsFeedRow) -> [ContentCategory] {
        switch row {
        case .maradmins, .navadmins, .coastGuardAlcoast,
             .marineCorps, .marineCorpsNews, .marinePressReleases,
             .navyStatements, .armyAlaracts, .armyReleases, .armyNews,
             .airForcePolicy, .spaceForcePolicy, .dowDirectives:
            [.activeDuty, .currentEvents]
        case .navy, .navyNews, .airForceNews, .airForceTopStories,
             .spaceForceNews, .spaceForceFieldNews,
             .coastGuardMaritimeCommons, .coastGuardPressReleases:
            [.currentEvents]
        case .armyQualityOfLife:
            [.fitness, .currentEvents]
        case .dow:
            [.political, .currentEvents]
        case .veteransAffairs:
            [.veteranBenefits, .currentEvents]
        }
    }

    private nonisolated func audience(for row: NewsFeedRow) -> [UserType] {
        switch row {
        case .maradmins, .marineCorps, .marineCorpsNews, .marinePressReleases: [.marine]
        default: []
        }
    }

    private nonisolated func thumbnailSymbol(for row: NewsFeedRow) -> String {
        switch row {
        case .maradmins, .navadmins, .armyAlaracts, .armyReleases, .airForcePolicy, .spaceForcePolicy, .coastGuardAlcoast, .dowDirectives:
            "doc.text.fill"
        case .marineCorpsNews, .marineCorps, .navyNews, .navy, .armyNews, .airForceNews, .spaceForceNews,
             .coastGuardMaritimeCommons:
            "newspaper.fill"
        case .marinePressReleases, .navyStatements, .spaceForceFieldNews, .airForceTopStories,
             .coastGuardPressReleases:
            "doc.plaintext.fill"
        case .armyQualityOfLife:
            "heart.text.square.fill"
        case .dow:
            "building.columns.fill"
        case .veteransAffairs:
            "star.circle.fill"
        }
    }

    private nonisolated func stableUUID(from string: String) -> UUID {
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        var bytes = Array(digest)
        bytes[6] = (bytes[6] & 0x0F) | 0x30
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}

/// Regexes and date formatters the News scrapers share, built once: each costs more to create than to
/// use, and matching or parsing doesn't mutate them, so parses on different threads can share them.
private enum NewsParsing {
    static let nearbyAnchorTitle = try? NSRegularExpression(pattern: #">\s*([^<>]{12,160})\s*<"#)
    static let navadminPDF = try? NSRegularExpression(pattern: #"(?i)((?:https?://[^"'<\s]+)?/Portals/\d+/Messages/NAVADMIN/NAV(\d{4})/(NAV\d+\.pdf)[^"'<\s]*)"#)
    static let navadminPDFLoose = try? NSRegularExpression(pattern: #"(?i)((?:https?://[^"'<\s]+)?[^"'<\s]*Messages/NAVADMIN/[^"'<\s]+\.pdf[^"'<\s]*)"#)
    static let navadminFileName = try? NSRegularExpression(pattern: #"^NAV(?:ADMIN)?(\d{2})(\d{3,4})$"#)
    static let navadminSubjectText = try? NSRegularExpression(pattern: #">\s*([A-Z][^<>]{15,160})\s*<"#)
    static let slashDate = try? NSRegularExpression(pattern: #"\b(\d{1,2})/(\d{1,2})/(20\d{2})\b"#)
    static let tableRow = try? NSRegularExpression(pattern: #"<tr[^>]*>[\s\S]*?</tr>"#, options: [.caseInsensitive])
    static let whsIssuance = try? NSRegularExpression(pattern: #"(?i)\b((?:DoW[DIM]|DoD[DIM]|DTM|AI)\s*[\d.]+(?:\s*,?\s*(?:CH|Change|Volume|Vol\.?)\s*\d+)?)"#)
    static let whsLooseRow = try? NSRegularExpression(pattern: #"(?i)(\d{1,2}/\d{1,2}/20\d{2})\s+((?:DoW[DIM]|DoD[DIM]|DTM|AI)\s*[\d.]+(?:\s*,?\s*(?:CH|Change|Volume|Vol\.?)\s*\d+)?)\s+["“]?([^"”<\n]{8,160})["”]?"#)
    static let tableCell = try? NSRegularExpression(pattern: #"<t[hd][^>]*>([\s\S]*?)</t[hd]>"#, options: [.caseInsensitive])
    static let href = try? NSRegularExpression(pattern: #"href=["']([^"']+)["']"#, options: [.caseInsensitive])
    static let alcoastBulletinURL = try? NSRegularExpression(
        pattern: #"https?://content\.govdelivery\.com/accounts/USDHSCG/bulletins/([a-zA-Z0-9]+)"#,
        options: .caseInsensitive
    )
    static let anchor = try? NSRegularExpression(
        pattern: #"<a\s+[^>]*href=["']([^"']+)["'][^>]*>(.*?)</a>"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators]
    )
    static let pageDate = try? NSRegularExpression(
        pattern: #"\b(?:January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{1,2},\s+\d{4}\b|\b\d{1,2}\s+(?:January|February|March|April|May|June|July|August|September|October|November|December|Jan|Feb|Mar|Apr|Jun|Jul|Aug|Sep|Oct|Nov|Dec)\s+\d{4}\b|\b\d{4}-\d{2}-\d{2}\b"#,
        options: .caseInsensitive
    )
    static let titleAttribute = try? NSRegularExpression(pattern: #"title=["']([^"']+)["']"#, options: .caseInsensitive)
    static let alcoastLine = try? NSRegularExpression(
        pattern: #"ALCOAST\s+\d+\s*/\s*\d+\s*[-–—:]?\s*[^\n<]{8,200}"#,
        options: .caseInsensitive
    )
    static let alcoastTitleAttribute = try? NSRegularExpression(
        pattern: #"title=["'](ALCOAST[^"']{10,200})["']"#,
        options: .caseInsensitive
    )
    static let monthYear = try? NSRegularExpression(
        pattern: #"\b(JAN|FEB|MAR|APR|MAY|JUN|JUL|AUG|SEP|OCT|NOV|DEC)[A-Z]*\s+(\d{4})\b"#,
        options: .caseInsensitive
    )
    static let htmlDateFormatters: [DateFormatter] = [
        "MMMM d, yyyy",
        "MMM d, yyyy",
        "d MMMM yyyy",
        "d MMM yyyy",
        "yyyy-MM-dd",
        "MM/dd/yyyy",
        "M/d/yyyy"
    ].map { format in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter
    }
}

enum NewsFeedError: LocalizedError {
    case badResponse
    case httpStatus(Int)

    var errorDescription: String? {
        switch self {
        case .badResponse: "Unexpected server response."
        case .httpStatus(let code): "Server returned status \(code)."
        }
    }
}

/// Per-shelf record of news item ids already fetched, kept in UserDefaults so "new" means
/// new since any earlier fetch — not just since this process launched.
enum NewsSeenLedger {
    private static let keyPrefix = "newsSeenIDs."
    /// Feeds return ≤25 items per shelf; headroom keeps items that drop off and reappear marked seen.
    private static let maxIDsPerShelf = 200

    /// Records every item as seen and returns the ones not seen before. Shelves with no stored
    /// baseline are seeded silently; shelves that returned nothing are left untouched.
    static func recordAndReturnUnseen(_ items: [MediaItem], defaults: UserDefaults = .standard) -> [MediaItem] {
        var byRow: [NewsFeedRow: [MediaItem]] = [:]
        for item in items {
            guard let row = item.newsRow else { continue }
            byRow[row, default: []].append(item)
        }

        var unseen: [MediaItem] = []
        for (row, rowItems) in byRow {
            let key = keyPrefix + row.rawValue
            let stored = defaults.stringArray(forKey: key)
            let seen = Set(stored ?? [])
            let fresh = rowItems.filter { !seen.contains($0.id.uuidString) }
            guard !fresh.isEmpty else { continue }
            if stored != nil {
                unseen.append(contentsOf: fresh)
            }
            let updated = fresh.map(\.id.uuidString) + (stored ?? [])
            defaults.set(Array(updated.prefix(maxIDsPerShelf)), forKey: key)
        }
        return unseen
    }
}

/// Background App Refresh for news alerts. iOS chooses when this runs (typically a few times a day
/// for an app used daily). It never runs after a force-quit, in Low Power Mode, or with Background
/// App Refresh off — the foreground refresh + `NewsSeenLedger` still catch new items on next open.
enum NewsBackgroundRefresh {
    /// Must match `BGTaskSchedulerPermittedIdentifiers` in Info.plist.
    static let taskIdentifier = "com.semperrun.app.news-refresh"
    private static let minimumInterval: TimeInterval = 30 * 60

    /// Queue the next window. Re-submitting replaces any pending request for the same identifier.
    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: minimumInterval)
        do {
            try BGTaskScheduler.shared.submit(request)
            #if DEBUG
            print("NewsBackgroundRefresh: scheduled \(taskIdentifier) (earliest in \(Int(minimumInterval / 60)) min)")
            #endif
        } catch {
            // Simulator and Background App Refresh off both land here.
            #if DEBUG
            print("NewsBackgroundRefresh: submit failed — \(error.localizedDescription)")
            #endif
        }
    }

    /// Poll only notification-elected shelves plus the widget's shelves (branch policy shelves and
    /// any a Home Screen widget is set to show) — keeps the run well inside the ~30s background budget.
    @MainActor
    static func run() async {
        // Chain the next window first so an expired run still leaves one queued.
        schedule()
        let branch = ServiceBranchStore.current
        let preferences = NotificationPreferences.shared
        var rows = Set(WidgetSnapshotPublisher.policyRows(for: branch))
        rows.formUnion(WidgetSnapshotPublisher.requestedWidgetRows())
        for row in preferences.newsRowsToPoll(activeBranch: branch)
        where preferences.shouldNotifyNews(row: row, activeBranch: branch) {
            rows.insert(row)
        }
        #if DEBUG
        print("NewsBackgroundRefresh: polling \(rows.count) shelves")
        #endif
        await NewsFeedStore.shared.refresh(rows: rows)
    }
}
