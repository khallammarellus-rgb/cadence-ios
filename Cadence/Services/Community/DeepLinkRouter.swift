import Foundation
import SwiftUI

extension Notification.Name {
    static let pendingOrgJoinCode = Notification.Name("com.cadence.pendingOrgJoinCode")
    static let deepLinkOpenNews = Notification.Name("com.cadence.deeplink.openNews")
    static let deepLinkOpenRecords = Notification.Name("com.cadence.deeplink.openRecords")
    static let deepLinkOpenOrganization = Notification.Name("com.cadence.deeplink.openOrganization")
}

/// Parses `cadence://` deep links (primary) and legacy `semperrun://` invites during transition.
@MainActor
final class DeepLinkRouter: ObservableObject {
    static let shared = DeepLinkRouter()

    enum PendingAction: Equatable {
        case friendInvite(code: String)
        case orgJoin(code: String)
    }

    /// Pager page a widget link asked for (`cadence://news`, `records`, `organization`).
    enum TabDestination: Equatable {
        case news
        case records
        case organization
    }

    /// News card a widget link asked for (`cadence://news/item?id=&shelf=&url=`).
    struct PendingNewsItem: Equatable {
        /// `MediaItem.id.uuidString` (any case).
        let id: String
        /// `NewsFeedRow` raw value, when the link carried one.
        let shelfRaw: String?
        /// Source article (http/https only), opened in Safari if the item never loads.
        let url: URL?
        let requestedAt: Date
    }

    @Published private(set) var pending: PendingAction?
    @Published var lastMessage: String?
    @Published var isProcessing = false

    /// Widget destinations are parked here as well as posted, because a cold launch handles the
    /// URL while the launch screen is up — before RootPagerView / NewsView exist to hear a post.
    @Published private(set) var pendingTab: TabDestination?
    @Published private(set) var pendingNewsItem: PendingNewsItem?

    /// A workout someone shared (`cadence://workout/<payload>`), waiting on the import sheet.
    struct PendingSharedWorkout: Identifiable, Equatable {
        let id = UUID()
        let spec: WorkoutSpec
    }

    /// Parked like widget destinations: a cold launch reads the link before the pager (which shows the sheet) exists.
    @Published private(set) var pendingSharedWorkout: PendingSharedWorkout?
    private var pendingTabRequestedAt = Date.distantPast

    /// A destination the UI hasn't picked up by then (sign-in, onboarding) is dropped so it can
    /// never pop open later.
    private static let pendingLifetime: TimeInterval = 60

    private init() {}

    /// Handle an incoming URL. Legacy Cognito auth callbacks are ignored (auth is native SIWA).
    @discardableResult
    func handle(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme == "https" || scheme == "http" {
            let host = (url.host ?? "").lowercased()
            if host.contains("icloud.com"), url.path.contains("share") {
                Task {
                    do {
                        try await CloudKitShareService.shared.acceptShareURL(url)
                        await FriendsRepository.shared.refreshFriendsAndRequests()
                        await FriendsRepository.shared.refreshLeaderboard(scope: "week")
                        lastMessage = "Share accepted."
                    } catch {
                        lastMessage = error.localizedDescription
                    }
                }
                return true
            }
        }
        guard scheme == "cadence" || scheme == "semperrun" else { return false }

        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" }

        // cadence://auth/callback — legacy Cognito Hosted UI callback (archived); ignore if seen
        if host == "auth" {
            return false
        }

        // cadence://friend/{code}
        if host == "friend", let code = parts.first ?? queryItem(url, "code") {
            pending = .friendInvite(code: code.lowercased())
            return true
        }

        // cadence://join/{code} — org invite
        if host == "join", let code = parts.first ?? queryItem(url, "code") {
            pending = .orgJoin(code: code.uppercased())
            return true
        }
        // Widget / brief deep links (cadence://news/item?id=… opens one card); cadence://workout/<payload> (shared)
        switch host {
        case "news":
            openNews(url, subpath: parts)
            return true
        case WorkoutShare.host: return openSharedWorkout(parts.first)
        case "records":
            openTab(.records)
            return true
        case "organization", "org":
            openTab(.organization)
            return true
        default:
            break
        }

        // Path-style: cadence:///friend/code or cadence:///news
        if parts.count >= 1 {
            switch parts[0].lowercased() {
            case "friend" where parts.count >= 2:
                pending = .friendInvite(code: parts[1].lowercased())
                return true
            case "join" where parts.count >= 2:
                pending = .orgJoin(code: parts[1].uppercased())
                return true
            case "news":
                openNews(url, subpath: Array(parts.dropFirst()))
                return true
            case "records":
                openTab(.records)
                return true
            case "organization", "org":
                openTab(.organization)
                return true
            default:
                break
            }
        }

        return false
    }

    /// Consume pending friend invite when authenticated + onboarded.
    func processPendingIfPossible() async {
        guard let pending else { return }
        guard AuthSessionManager.shared.isAuthenticated else {
            lastMessage = "Sign in to accept this invite."
            return
        }

        switch pending {
        case .friendInvite(let code):
            isProcessing = true
            defer { isProcessing = false }
            #if CADENCE_DELTA
            lastMessage = "Cadence Delta does not accept live invites."
            return
            #else
            if APIConfiguration.isConfigured {
                do {
                    try await CadenceAPIClient.shared.joinFriendInvite(code: code)
                    await FriendsRepository.shared.refreshFriendsAndRequests()
                    await FriendsRepository.shared.refreshLeaderboard(scope: "week")
                    lastMessage = "You're now friends!"
                    self.pending = nil
                } catch {
                    lastMessage = error.localizedDescription
                }
                return
            }
            do {
                try await CloudKitShareService.shared.acceptFriendInvite(
                    code: code,
                    username: UserDefaults.standard.string(forKey: "lastCommunityUsername"),
                    displayName: UserDefaults.standard.string(forKey: "lastCommunityDisplayName")
                )
                await FriendsRepository.shared.refreshFriendsAndRequests()
                await FriendsRepository.shared.refreshLeaderboard(scope: "week")
                lastMessage = "You're now friends!"
                self.pending = nil
            } catch {
                lastMessage = error.localizedDescription
            }
            #endif

        case .orgJoin(let code):
            isProcessing = true
            defer { isProcessing = false }
            // Join is applied when a ModelContext is available via NotificationCenter.
            NotificationCenter.default.post(
                name: .pendingOrgJoinCode,
                object: nil,
                userInfo: ["code": code]
            )
            lastMessage = "Opening organization invite…"
            self.pending = nil
        }
    }

    func clearMessage() {
        lastMessage = nil
    }

    // MARK: - Shared workouts

    func clearPendingSharedWorkout() {
        pendingSharedWorkout = nil
    }

    private func openSharedWorkout(_ payload: String?) -> Bool {
        guard let payload, let spec = WorkoutShare.spec(fromPayload: payload) else {
            lastMessage = "This workout link couldn't be opened."
            return true
        }
        pendingSharedWorkout = PendingSharedWorkout(spec: spec)
        return true
    }

    // MARK: - Widget destinations

    /// The tab a widget link asked for, if still fresh. Always clears it.
    func consumePendingTab() -> TabDestination? {
        guard let tab = pendingTab else { return nil }
        pendingTab = nil
        return Date().timeIntervalSince(pendingTabRequestedAt) < Self.pendingLifetime ? tab : nil
    }

    /// True once a pending news item is too old to open (the News tab never mounted in time).
    func isExpired(_ item: PendingNewsItem) -> Bool {
        Date().timeIntervalSince(item.requestedAt) >= Self.pendingLifetime
    }

    /// Clears `item` once handled — only if a newer link hasn't replaced it meanwhile.
    func clearPendingNewsItem(_ item: PendingNewsItem) {
        if pendingNewsItem == item {
            pendingNewsItem = nil
        }
    }

    /// `news` alone opens the tab; `news/item?id=<uuid>&shelf=<raw>&url=<source>` also opens the card.
    private func openNews(_ url: URL, subpath: [String]) {
        var item: PendingNewsItem?
        if subpath.first?.lowercased() == "item",
           let id = queryItem(url, "id")?.trimmingCharacters(in: .whitespacesAndNewlines),
           !id.isEmpty {
            item = PendingNewsItem(
                id: id,
                shelfRaw: queryItem(url, "shelf"),
                url: webURL(queryItem(url, "url")),
                requestedAt: Date()
            )
        }
        openTab(.news, newsItem: item)
    }

    /// Parks the destination for a cold launch and posts it for a running UI.
    /// Any newer link replaces a card that hasn't opened yet.
    private func openTab(_ tab: TabDestination, newsItem: PendingNewsItem? = nil) {
        pendingNewsItem = newsItem
        pendingTabRequestedAt = Date()
        pendingTab = tab
        switch tab {
        case .news:
            NotificationCenter.default.post(name: .deepLinkOpenNews, object: nil)
        case .records:
            NotificationCenter.default.post(name: .deepLinkOpenRecords, object: nil)
        case .organization:
            NotificationCenter.default.post(name: .deepLinkOpenOrganization, object: nil)
        }
    }

    /// Links can come from anywhere, and SFSafariViewController only accepts http(s).
    private func webURL(_ string: String?) -> URL? {
        guard let string, let url = URL(string: string),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              url.host != nil else { return nil }
        return url
    }

    private func queryItem(_ url: URL, _ name: String) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }
}
