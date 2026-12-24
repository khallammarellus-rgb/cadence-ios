import Foundation

/// Fetches RSS-backed news shelves from inside the widget extension, so a widget set to a shelf
/// the app hasn't polled recently still fills in. HTML-scraped shelves come only from the app.
///
/// Card ids, titles and summaries mirror `NewsFeedStore.rssItem` / `maradminItem`, so cards the
/// widget fetched dedupe against the app's snapshot.
enum WidgetNewsFetcher {
    /// A shelf the widget fetched (or the app published) within this window is not fetched again,
    /// so most reloads build from cache instead of waiting on the network.
    static let minimumRefetchInterval: TimeInterval = 20 * 60

    private static let maxCardsPerShelf = WidgetSnapshotStore.NewsSnapshot.maxCardsPerShelf

    /// Same headers as `NewsFeedStore.fetchData`; some .mil feeds reject unknown clients.
    private static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let accept = "application/rss+xml, application/xml, text/xml, */*"

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration)
    }()

    private static let ledger = FetchLedger()

    /// Fetches the RSS shelves among `shelves` concurrently, and merges each loaded shelf into the
    /// widget-fetched snapshot (`WidgetSnapshotStore.saveWidgetFetchedNews`) before returning.
    /// Returns cards (newest first, at most `maxCardsPerShelf`) keyed by shelf raw value, only for
    /// shelves that loaded and parsed; a shelf another timeline request is already fetching is
    /// awaited rather than fetched twice. Failed or recently fetched shelves are left out so the
    /// caller keeps its cached cards.
    static func fetch(_ shelves: [WidgetNewsCatalog.Shelf], now: Date) async -> [String: [WidgetSnapshotStore.NewsCard]] {
        var rssURLs: [String: URL] = [:]
        for shelf in shelves {
            if let url = shelf.rssURL { rssURLs[shelf.raw] = url }
        }
        return await ledger.fetch(rssURLs, now: now, minimumInterval: minimumRefetchInterval)
    }

    // MARK: - Private

    fileprivate static func fetchShelf(raw: String, url: URL) async -> [WidgetSnapshotStore.NewsCard]? {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty else { return nil }
            let entries = RSSFeedParser.parse(data)
            // An empty parse is usually an error page, not an empty feed; keep the cache.
            guard !entries.isEmpty else { return nil }
            let newestFirst = entries.sorted { $0.publishedAt > $1.publishedAt }
            return newestFirst.prefix(maxCardsPerShelf).map { card(from: $0, shelfRaw: raw) }
        } catch {
            return nil
        }
    }

    private static func card(from entry: RSSFeedEntry, shelfRaw: String) -> WidgetSnapshotStore.NewsCard {
        let id = WidgetNewsCatalog.rssItemID(shelfRaw: shelfRaw, guid: entry.guid)
        let sourceURL = entry.link?.absoluteString

        if shelfRaw == "maradmins" {
            // The SUBJ line usually repeats the title; the remarks say what the message is about.
            let preview = MARADMINParser.remarksPreview(from: entry.summary)
                ?? MARADMINParser.extractPreview(from: entry.summary)
            return WidgetSnapshotStore.NewsCard(
                id: id,
                shelfRaw: shelfRaw,
                // Same descriptive title the News page shows (`MediaItem.maradminCardTitle`).
                title: MARADMINParser.thumbnailTitle(rssTitle: entry.title, summary: entry.summary),
                summary: preview.isEmpty ? entry.title : preview,
                publishedAt: entry.publishedAt,
                hasReliableDate: true,
                sourceURL: sourceURL,
                messageID: MARADMINParser.extractMID(from: entry.title, summary: entry.summary)
            )
        }

        let preview = RSSFeedParser.firstParagraph(from: entry.summary)
        return WidgetSnapshotStore.NewsCard(
            id: id,
            shelfRaw: shelfRaw,
            title: entry.title,
            summary: preview.isEmpty ? nil : preview,
            publishedAt: entry.publishedAt,
            hasReliableDate: true,
            sourceURL: sourceURL,
            messageID: nil
        )
    }
}

/// When each shelf was last fetched by the widget extension. Persisted in the extension's own
/// defaults so the throttle survives the short-lived extension process (a "next card" tap often
/// launches a fresh one). An attempt is recorded only once its fetch finishes, so a process killed
/// mid-fetch leaves no claim behind. The actor runs each shelf's fetch once at a time: concurrent
/// timeline requests join it, and its result is merged into the snapshot here, serialized.
private actor FetchLedger {
    private static let defaultsKey = "cadence.widget.v2.fetchLedger"
    private static let entryLifetime: TimeInterval = 24 * 60 * 60
    /// A failed fetch (offline, error page) is retried after this, not the full interval.
    private static let failureRetryInterval: TimeInterval = 3 * 60

    /// Fetches running in this process; a concurrent timeline request for the same shelf awaits it.
    private var inFlight: [String: Task<[WidgetSnapshotStore.NewsCard]?, Never>] = [:]

    func fetch(_ urls: [String: URL], now: Date, minimumInterval: TimeInterval) async -> [String: [WidgetSnapshotStore.NewsCard]] {
        let lastAttempt = (UserDefaults.standard.dictionary(forKey: Self.defaultsKey) as? [String: Date]) ?? [:]
        var tasks: [String: Task<[WidgetSnapshotStore.NewsCard]?, Never>] = [:]
        for (raw, url) in urls {
            if let running = inFlight[raw] {
                tasks[raw] = running
                continue
            }
            if let last = lastAttempt[raw] {
                let elapsed = now.timeIntervalSince(last)
                // A clock set backwards shouldn't block fetches until it catches up.
                if elapsed >= 0, elapsed < minimumInterval { continue }
            }
            let task = Task<[WidgetSnapshotStore.NewsCard]?, Never> {
                let cards = await WidgetNewsFetcher.fetchShelf(raw: raw, url: url)
                self.finish(raw, cards: cards, now: now, minimumInterval: minimumInterval)
                return cards
            }
            inFlight[raw] = task
            tasks[raw] = task
        }
        var results: [String: [WidgetSnapshotStore.NewsCard]] = [:]
        for (raw, task) in tasks {
            if let cards = await task.value { results[raw] = cards }
        }
        return results
    }

    /// Records the attempt and merges the shelf into the widget-fetched snapshot, serialized on the actor.
    private func finish(
        _ raw: String,
        cards: [WidgetSnapshotStore.NewsCard]?,
        now: Date,
        minimumInterval: TimeInterval
    ) {
        inFlight[raw] = nil
        let defaults = UserDefaults.standard
        var lastAttempt = (defaults.dictionary(forKey: Self.defaultsKey) as? [String: Date]) ?? [:]
        // A failure is backdated so the shelf comes due again after `failureRetryInterval`.
        lastAttempt[raw] = cards != nil ? now : now.addingTimeInterval(Self.failureRetryInterval - minimumInterval)
        lastAttempt = lastAttempt.filter { now.timeIntervalSince($0.value) < Self.entryLifetime }
        defaults.set(lastAttempt, forKey: Self.defaultsKey)

        guard let cards else { return }
        // Shelves no widget has asked for lately are pruned.
        let requested = WidgetSnapshotStore.requestedShelfRaws(now: now)
        var merged = (WidgetSnapshotStore.loadWidgetFetchedNews()?.cards ?? [])
            .filter { $0.shelfRaw != raw && requested.contains($0.shelfRaw) }
        merged.append(contentsOf: cards)
        merged.sort { $0.publishedAt > $1.publishedAt }
        WidgetSnapshotStore.saveWidgetFetchedNews(WidgetSnapshotStore.NewsSnapshot(updatedAt: now, cards: merged))
    }
}
