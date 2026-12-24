import CryptoKit
import Foundation

/// News shelf metadata shared by the app and the widget extension.
/// Raw values are `NewsFeedRow` raw values (app-only enum); legacy aliases are omitted.
/// RSS URLs mirror `NewsFeedStore` — keep both in sync when a feed moves.
///
/// Compiled into **both** targets. Plain Foundation only (no AppIntent / AppEnum types).
enum WidgetNewsCatalog {
    struct Shelf: Equatable {
        /// `NewsFeedRow` raw value.
        let raw: String
        /// Full title, matching `NewsFeedRow.title`.
        let title: String
        /// Compact label for the small widget header.
        let shortTitle: String
        /// `ServiceBranch` raw value; nil for joint shelves (DOW, VA, Directives).
        let branchRaw: String?
        /// Set for RSS-backed shelves the widget can fetch itself; nil for HTML-scraped shelves,
        /// which only the app can parse.
        let rssURL: URL?
        /// SF Symbol, matching `NewsFeedStore.thumbnailSymbol(for:)`.
        let symbol: String

        var hasReliableDates: Bool { rssURL != nil }
    }

    static let shelves: [Shelf] = [
        // Marine Corps
        Shelf(raw: "maradmins", title: "MARADMINS", shortTitle: "MARADMINS", branchRaw: "marineCorps",
              rssURL: URL(string: "https://www.marines.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=6&Site=481&max=10&category=14336"),
              symbol: "doc.text.fill"),
        Shelf(raw: "marineCorpsNews", title: "Marine Corps: News", shortTitle: "USMC News", branchRaw: "marineCorps",
              rssURL: URL(string: "https://www.marines.mil/DesktopModules/ArticleCS/RSS.ashx?max=10&ContentType=1&Site=481"),
              symbol: "newspaper.fill"),
        Shelf(raw: "marinePressReleases", title: "Marine Corps: Press Releases", shortTitle: "USMC Releases", branchRaw: "marineCorps",
              rssURL: URL(string: "https://www.marines.mil/DesktopModules/ArticleCS/RSS.ashx?max=10&ContentType=2&Site=481"),
              symbol: "doc.plaintext.fill"),
        // Navy
        Shelf(raw: "navadmins", title: "NAVADMINS", shortTitle: "NAVADMINS", branchRaw: "navy",
              rssURL: nil, symbol: "doc.text.fill"),
        Shelf(raw: "navyNews", title: "Navy: News", shortTitle: "Navy News", branchRaw: "navy",
              rssURL: URL(string: "https://www.navy.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1067&max=25"),
              symbol: "newspaper.fill"),
        Shelf(raw: "navyStatements", title: "Navy: Statements", shortTitle: "Navy Statements", branchRaw: "navy",
              rssURL: URL(string: "https://www.navy.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=537&Site=1067&max=10"),
              symbol: "doc.plaintext.fill"),
        // Army
        Shelf(raw: "armyAlaracts", title: "Army: ALARACTS", shortTitle: "ALARACTS", branchRaw: "army",
              rssURL: nil, symbol: "doc.text.fill"),
        Shelf(raw: "armyReleases", title: "Army: Releases", shortTitle: "Army Releases", branchRaw: "army",
              rssURL: nil, symbol: "doc.text.fill"),
        Shelf(raw: "armyNews", title: "Army: News", shortTitle: "Army News", branchRaw: "army",
              rssURL: nil, symbol: "newspaper.fill"),
        Shelf(raw: "armyQualityOfLife", title: "Army: Quality of Life", shortTitle: "Army QoL", branchRaw: "army",
              rssURL: nil, symbol: "heart.text.square.fill"),
        // Air Force
        Shelf(raw: "airForcePolicy", title: "Air Force: Policy Updates", shortTitle: "AF Policy", branchRaw: "airForce",
              rssURL: URL(string: "https://www.af.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1&isdashboardselected=0&max=20&Category=23594"),
              symbol: "doc.text.fill"),
        Shelf(raw: "airForceNews", title: "Air Force: News", shortTitle: "AF News", branchRaw: "airForce",
              rssURL: URL(string: "https://www.af.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1&isdashboardselected=0&max=20&Category=744"),
              symbol: "newspaper.fill"),
        Shelf(raw: "airForceTopStories", title: "Air Force: Top Stories", shortTitle: "AF Top Stories", branchRaw: "airForce",
              rssURL: URL(string: "https://www.af.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1&isdashboardselected=0&max=20&Category=755"),
              symbol: "doc.plaintext.fill"),
        // Space Force
        Shelf(raw: "spaceForcePolicy", title: "Space Force: Policy Updates", shortTitle: "SF Policy", branchRaw: "spaceForce",
              rssURL: URL(string: "https://www.spaceforce.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1060&isdashboardselected=0&max=20&Category=23960"),
              symbol: "doc.text.fill"),
        Shelf(raw: "spaceForceNews", title: "Space Force: News", shortTitle: "SF News", branchRaw: "spaceForce",
              rssURL: URL(string: "https://www.spaceforce.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1060&isdashboardselected=0&max=20&Category=23812"),
              symbol: "newspaper.fill"),
        Shelf(raw: "spaceForceFieldNews", title: "Space Force: Field News", shortTitle: "SF Field News", branchRaw: "spaceForce",
              rssURL: URL(string: "https://www.spaceforce.mil/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=1060&isdashboardselected=0&max=20&Category=23814"),
              symbol: "doc.plaintext.fill"),
        // Coast Guard
        Shelf(raw: "coastGuardAlcoast", title: "Coast Guard: ALCOAST", shortTitle: "ALCOAST", branchRaw: "coastGuard",
              rssURL: nil, symbol: "doc.text.fill"),
        Shelf(raw: "coastGuardMaritimeCommons", title: "Coast Guard: Maritime Commons", shortTitle: "Maritime Commons", branchRaw: "coastGuard",
              rssURL: nil, symbol: "newspaper.fill"),
        Shelf(raw: "coastGuardPressReleases", title: "Coast Guard: Press Releases", shortTitle: "USCG Releases", branchRaw: "coastGuard",
              rssURL: nil, symbol: "doc.plaintext.fill"),
        // Joint
        Shelf(raw: "dowDirectives", title: "Directives Updates", shortTitle: "Directives", branchRaw: nil,
              rssURL: nil, symbol: "doc.text.fill"),
        Shelf(raw: "dow", title: "News: DOW", shortTitle: "DOW News", branchRaw: nil,
              rssURL: URL(string: "https://www.war.gov/DesktopModules/ArticleCS/RSS.ashx?ContentType=1&Site=945&max=25"),
              symbol: "building.columns.fill"),
        Shelf(raw: "veteransAffairs", title: "Veterans Affairs", shortTitle: "VA", branchRaw: nil,
              rssURL: URL(string: "https://news.va.gov/feed/"),
              symbol: "star.circle.fill"),
    ]

    static func shelf(_ raw: String) -> Shelf? {
        shelves.first { $0.raw == raw }
    }

    /// The branch's service administrative messages: the first row of its News page
    /// (`NewsFeedRow.rows(for:)`). MARADMINS, NAVADMINS, ALARACTS, AF/SF policy updates, ALCOAST.
    /// Used when a widget is set to "My Service Messages", so it follows the active skin.
    static func policyShelfRaws(forBranchRaw branchRaw: String) -> [String] {
        switch branchRaw {
        case "navy": return ["navadmins"]
        case "army": return ["armyAlaracts"]
        case "airForce": return ["airForcePolicy"]
        case "spaceForce": return ["spaceForcePolicy"]
        case "coastGuard": return ["coastGuardAlcoast"]
        default: return ["maradmins"]
        }
    }

    // MARK: - Item identity

    /// Mirrors `NewsFeedStore.stableUUID(from:)` so widget-fetched and app-fetched cards share ids.
    static func stableItemID(_ key: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(key.utf8))
        var bytes = Array(digest)
        bytes[6] = (bytes[6] & 0x0F) | 0x30
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )).uuidString
    }

    /// Item id for an RSS entry, matching `NewsFeedStore` (`maradminItem` / `rssItem`).
    static func rssItemID(shelfRaw: String, guid: String) -> String {
        shelfRaw == "maradmins"
            ? stableItemID("maradmin:\(guid)")
            : stableItemID("\(shelfRaw):\(guid)")
    }
}

/// Deep links the widget opens. Parsed by `DeepLinkRouter` (host `news`, `records`, `organization`).
enum WidgetDeepLink {
    static let news = URL(string: "cadence://news")!
    static let records = URL(string: "cadence://records")!
    static let organization = URL(string: "cadence://organization")!

    /// `cadence://news/item?id=<card id>&shelf=<raw>&url=<source URL>`.
    /// `url` lets the app open the article even before its feed has loaded on a cold launch.
    static func newsItem(_ card: WidgetSnapshotStore.NewsCard) -> URL {
        newsItem(id: card.id, shelfRaw: card.shelfRaw, sourceURL: card.sourceURL)
    }

    /// Same link from plain fields (news notifications carry it in `userInfo`).
    static func newsItem(id: String, shelfRaw: String, sourceURL: String?) -> URL {
        var components = URLComponents()
        components.scheme = "cadence"
        components.host = "news"
        components.path = "/item"
        var query = [
            URLQueryItem(name: "id", value: id),
            URLQueryItem(name: "shelf", value: shelfRaw)
        ]
        if let source = sourceURL {
            query.append(URLQueryItem(name: "url", value: source))
        }
        components.queryItems = query
        return components.url ?? news
    }
}
