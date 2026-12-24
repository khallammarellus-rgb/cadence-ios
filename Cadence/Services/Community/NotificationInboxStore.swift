import Foundation
import OSLog

/// Community notification inbox (server-backed friend/org events).
@MainActor
final class NotificationInboxStore: ObservableObject {
    static let shared = NotificationInboxStore()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Inbox")

    @Published private(set) var items: [RemoteNotification] = []
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?

    private let client = CadenceAPIClient.shared

    private init() {}

    var unreadCount: Int {
        items.filter { isUnread($0) }.count
    }

    /// Unread items whose kinds the user has opted into (drives profile bell badge).
    var optedInUnreadCount: Int {
        items.filter { isUnread($0) && isOptedIn(for: $0) }.count
    }

    func refresh() async {
        guard APIConfiguration.isConfigured, AuthSessionManager.shared.isAuthenticated else {
            items = []
            await NotificationService.shared.syncBadge(withUnreadRemote: 0)
            return
        }
        isLoading = true
        lastError = nil
        defer { isLoading = false }

        do {
            _ = try await AuthSessionManager.shared.validIDToken()
            items = try await client.fetchNotifications()
            await NotificationService.shared.syncBadge(withUnreadRemote: optedInUnreadCount)
            NotificationCenter.default.post(name: .notificationInboxDidChange, object: nil)
        } catch let error as CadenceAPIError where error == .unauthorized {
            lastError = error.localizedDescription
        } catch {
            lastError = error.localizedDescription
            Self.log.error("\(String(describing: error), privacy: .public)")
        }
    }

    /// Called when inbox is opened / dismissed — clears unread and removes profile badge.
    func markAllReadAndClearBadge() async {
        if APIConfiguration.isConfigured {
            await markAllRead()
        } else {
            // Local-only: treat all as read in memory.
            let formatter = ISO8601DateFormatter()
            let now = formatter.string(from: Date())
            items = items.map { item in
                RemoteNotification(
                    id: item.id,
                    kind: item.kind,
                    title: item.title,
                    body: item.body,
                    readAt: item.readAt ?? now,
                    createdAt: item.createdAt
                )
            }
        }
        NotificationService.shared.clearDeliveredNotifications()
        await NotificationService.shared.syncBadge(withUnreadRemote: 0)
        NotificationCenter.default.post(name: .notificationInboxDidChange, object: nil)
    }

    private func isUnread(_ item: RemoteNotification) -> Bool {
        item.readAt == nil || item.readAt?.isEmpty == true
    }

    private func isOptedIn(for item: RemoteNotification) -> Bool {
        let prefs = NotificationPreferences.shared
        // Badge only when user has notifications/badges enabled and the category is on.
        guard prefs.badgesEnabled else { return false }
        return isKindEnabled(item.kind, prefs: prefs)
    }

    private func isKindEnabled(_ kind: String, prefs: NotificationPreferences) -> Bool {
        let mapped = NotificationKind.fromRemoteKind(kind)
        switch mapped {
        case .friendsActivity, .friendRequest:
            return prefs.friendsActivity
        case .orgActivity:
            return prefs.organizations
        case .weeklySummary:
            return prefs.weeklySummary
        case .monthlySummary:
            return prefs.monthlySummary
        case .checkIn:
            return prefs.checkIns
        case .newWorkout:
            return prefs.globalWorkouts
        case .newPodcast:
            return prefs.globalPodcasts
        case .maradmin, .news:
            return prefs.masterEnabled
        default:
            return prefs.masterEnabled
        }
    }

    func markRead(_ item: RemoteNotification) async {
        guard item.readAt == nil || item.readAt?.isEmpty == true else { return }
        do {
            try await client.markNotificationRead(id: item.id)
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                items[idx] = RemoteNotification(
                    id: item.id,
                    kind: item.kind,
                    title: item.title,
                    body: item.body,
                    readAt: ISO8601DateFormatter().string(from: Date()),
                    createdAt: item.createdAt
                )
            }
            await NotificationService.shared.syncBadge(withUnreadRemote: unreadCount)
            NotificationCenter.default.post(name: .notificationInboxDidChange, object: nil)
        } catch {
            Self.log.error("mark read failed — \(error.localizedDescription, privacy: .public)")
        }
    }

    func markAllRead() async {
        do {
            try await client.markAllNotificationsRead()
            let formatter = ISO8601DateFormatter()
            let now = formatter.string(from: Date())
            items = items.map { item in
                RemoteNotification(
                    id: item.id,
                    kind: item.kind,
                    title: item.title,
                    body: item.body,
                    readAt: item.readAt ?? now,
                    createdAt: item.createdAt
                )
            }
            await NotificationService.shared.syncBadge(withUnreadRemote: 0)
            NotificationCenter.default.post(name: .notificationInboxDidChange, object: nil)
        } catch {
            Self.log.error("mark all failed — \(error.localizedDescription, privacy: .public)")
        }
    }

    func open(_ item: RemoteNotification) async {
        await markRead(item)
        let kind = NotificationKind.fromRemoteKind(item.kind)
        if let name = kind.deepLinkName {
            NotificationCenter.default.post(name: name, object: nil, userInfo: ["kind": item.kind])
        }
    }
}
