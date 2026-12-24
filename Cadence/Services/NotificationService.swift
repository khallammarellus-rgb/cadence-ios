import Foundation
import SwiftData
import UIKit
@preconcurrency import UserNotifications

enum NotificationKind: String {
    case maradmin
    case news
    case reminder
    case workoutPlan
    case runSuggestion
    case weeklySummary
    case monthlySummary
    case newWorkout
    case newPodcast
    case checkIn
    case friendsActivity
    case friendRequest
    case orgActivity

    var categoryIdentifier: String { "cadence.\(rawValue)" }

    /// Deep-link destination for notification taps.
    var deepLinkName: Notification.Name? {
        switch self {
        case .friendsActivity, .friendRequest:
            return .notificationOpenFriends
        case .orgActivity:
            return .notificationOpenOrganization
        case .weeklySummary, .monthlySummary, .checkIn:
            return .notificationOpenRecords
        case .news, .maradmin:
            return .notificationOpenNews
        default:
            return nil
        }
    }

    static func fromCategory(_ identifier: String) -> NotificationKind? {
        guard identifier.hasPrefix("cadence.") else { return nil }
        let raw = String(identifier.dropFirst("cadence.".count))
        return NotificationKind(rawValue: raw)
    }

    static func fromRemoteKind(_ kind: String) -> NotificationKind {
        switch kind {
        case "friend_request": return .friendRequest
        case "friend_run_completed": return .friendsActivity
        default:
            if kind.hasPrefix("org") { return .orgActivity }
            return .friendsActivity
        }
    }
}

extension Notification.Name {
    static let notificationOpenFriends = Notification.Name("com.cadence.notification.openFriends")
    static let notificationOpenOrganization = Notification.Name("com.cadence.notification.openOrganization")
    static let notificationOpenRecords = Notification.Name("com.cadence.notification.openRecords")
    static let notificationOpenNews = Notification.Name("com.cadence.notification.openNews")
    static let notificationInboxDidChange = Notification.Name("com.cadence.notification.inboxDidChange")
}

@MainActor
final class NotificationService: NSObject, ObservableObject {
    static let shared = NotificationService()

    @Published private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    @Published private(set) var badgeCount = 0

    private let center = UNUserNotificationCenter.current()
    private let preferences = NotificationPreferences.shared
    private let lastCheckInKey = "lastCheckInNotificationDate"
    private let seenNewsItemKeyPrefix = "seenNewsItem."
    /// News older than this is never announced, only recorded as seen.
    private let newsAlertMaxAge: TimeInterval = 48 * 60 * 60
    /// Above this many new items on one shelf in one pass, send a single roll-up banner.
    private let newsAlertBatchLimit = 3
    private var didRegisterCategories = false
    /// `cadence://` link a tap opens through `DeepLinkRouter` (parked, so it survives a cold launch).
    private static let deepLinkUserInfoKey = "cadenceDeepLink"
    /// A tap is delivered while the app still reports `.background`, and News drops links it sees
    /// in the background — so a tapped link waits here until the app is active.
    private var linkAwaitingActive: URL?

    private override init() {
        super.init()
        center.delegate = self
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        badgeCount = UserDefaults.standard.integer(forKey: "notificationBadgeCount")
        registerCategoriesIfNeeded()
    }

    func refreshAuthorizationStatus() async {
        let settings = await center.notificationSettings()
        authorizationStatus = settings.authorizationStatus
    }

    @discardableResult
    func requestAuthorization() async -> Bool {
        do {
            let granted = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refreshAuthorizationStatus()
            if granted {
                preferences.masterEnabled = true
                await rescheduleRecurringNotifications()
                PushRegistration.shared.registerIfAppropriate()
            }
            return granted
        } catch {
            return false
        }
    }

    /// Master path: permission → local schedules → remote token registration.
    func handleMasterToggle(enabled: Bool) async {
        if enabled {
            let granted = await requestAuthorization()
            if !granted {
                preferences.masterEnabled = false
            }
        } else {
            await clearDeliveredAndPending()
            await updateBadgeCount(0)
        }
    }

    /// After system auth is known authorized, ensure remote registration runs.
    func ensureRemoteRegistrationIfAuthorized() {
        guard authorizationStatus == .authorized
            || authorizationStatus == .provisional
            || authorizationStatus == .ephemeral
        else { return }
        PushRegistration.shared.registerIfAppropriate()
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    /// Delete Account: drop pending + delivered locals and zero the badge.
    func clearAllForAccountWipe() async {
        await clearDeliveredAndPending()
        await updateBadgeCount(0)
    }

    func logPendingRecapRequests() async {
        #if DEBUG
        let pending = await center.pendingNotificationRequests()
        let recaps = pending.filter {
            $0.identifier == "weekly-summary" || $0.identifier == "monthly-summary"
        }
        if recaps.isEmpty {
            print("NotificationService: no pending weekly/monthly recaps")
        } else {
            for request in recaps {
                print("NotificationService: pending \(request.identifier) trigger=\(String(describing: request.trigger))")
            }
        }
        #endif
    }

    /// DEBUG-only: fire a weekly-recap-category banner in 10s so Notification Summary can be checked without waiting until Sunday.
    func scheduleDebugWeeklyRecapTest() async {
        let content = UNMutableNotificationContent()
        content.title = "Weekly Run Summary"
        content.body = "Test recap — same category as the Sunday weekly summary."
        content.sound = .default
        content.categoryIdentifier = NotificationKind.weeklySummary.categoryIdentifier
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 10, repeats: false)
        let request = UNNotificationRequest(
            identifier: "weekly-summary-debug-test",
            content: content,
            trigger: trigger
        )
        try? await center.add(request)
        #if DEBUG
        print("NotificationService: debug weekly recap scheduled in 10s")
        #endif
    }

    func rescheduleRecurringNotifications() async {
        guard preferences.isActive else { return }
        center.removePendingNotificationRequests(withIdentifiers: [
            "weekly-summary",
            "monthly-summary"
        ])

        if preferences.weeklySummary {
            await scheduleWeeklySummary()
        }
        if preferences.monthlySummary {
            await scheduleMonthlySummary()
        }
    }

    /// Schedule summaries using real run stats when available.
    func rescheduleRecurringNotifications(sessions: [RunSession]) async {
        guard preferences.isActive else { return }
        center.removePendingNotificationRequests(withIdentifiers: [
            "weekly-summary",
            "monthly-summary"
        ])

        if preferences.weeklySummary {
            await scheduleWeeklySummary(body: weeklySummaryBody(sessions: sessions))
        }
        if preferences.monthlySummary {
            await scheduleMonthlySummary(body: monthlySummaryBody(sessions: sessions))
        }
    }

    func evaluateCheckIn(sessions: [RunSession]) async {
        guard preferences.isActive, preferences.checkIns else { return }
        guard let recommendation = CheckInEvaluator.recommendation(from: sessions) else { return }

        if let last = UserDefaults.standard.object(forKey: lastCheckInKey) as? Date,
           Calendar.current.dateComponents([.day], from: last, to: .now).day ?? 0 < 3 {
            return
        }

        let miles = String(format: "%.1f", recommendation.lastWeekMiles)
        let body = "It's been \(recommendation.daysSinceLastRun) days since your last run. Last week: \(miles) mi across \(recommendation.lastWeekRuns) runs."
        await deliver(
            kind: .checkIn,
            title: "Gentle Check-In",
            body: body,
            identifier: "check-in-\(Calendar.current.startOfDay(for: .now).timeIntervalSince1970)"
        )
        UserDefaults.standard.set(Date(), forKey: lastCheckInKey)
    }

    /// `items` are unseen per `NewsSeenLedger`. Old items (re-dated scrapes, ID changes) are skipped,
    /// and a shelf with a burst of new items gets one roll-up banner instead of one each.
    func notifyNewNewsItems(_ items: [MediaItem]) async {
        guard preferences.isActive else { return }
        let branch = ServiceBranchStore.current
        let cutoff = Date().addingTimeInterval(-newsAlertMaxAge)
        var pendingByRow: [NewsFeedRow: [MediaItem]] = [:]
        for item in items where item.type == .news && item.publishedAt >= cutoff {
            guard let row = item.newsRow,
                  preferences.shouldNotifyNews(row: row, activeBranch: branch) else { continue }

            let key = seenNewsItemKeyPrefix + item.id.uuidString
            guard !UserDefaults.standard.bool(forKey: key) else { continue }
            UserDefaults.standard.set(true, forKey: key)
            pendingByRow[row, default: []].append(item)
        }

        for (row, rowItems) in pendingByRow {
            let kind: NotificationKind = (row == .maradmins || row == .navadmins || row == .coastGuardAlcoast)
                ? .maradmin : .news
            if rowItems.count > newsAlertBatchLimit {
                let newest = rowItems.max { $0.publishedAt < $1.publishedAt } ?? rowItems[0]
                await deliver(
                    kind: kind,
                    title: row.title,
                    body: "\(rowItems.count) new · Latest: \(newest.title)",
                    identifier: "news-batch-\(row.rawValue)-\(Int(Date().timeIntervalSince1970))",
                    deepLink: WidgetDeepLink.news
                )
                continue
            }
            for item in rowItems {
                await deliver(
                    kind: kind,
                    title: row.title,
                    body: item.title,
                    identifier: "news-\(item.id.uuidString)",
                    deepLink: WidgetDeepLink.newsItem(
                        id: item.id.uuidString,
                        shelfRaw: row.rawValue,
                        sourceURL: item.sourceURL?.absoluteString
                    )
                )
            }
        }
    }

    func seedMediaCatalogIfNeeded(_ items: [MediaItem]) {
        guard !UserDefaults.standard.bool(forKey: "notificationMediaSeeded") else { return }
        for item in items {
            switch item.type {
            case .guidedRun, .trainingPlan:
                UserDefaults.standard.set(true, forKey: "seenworkout.\(item.id.uuidString)")
            case .podcast:
                UserDefaults.standard.set(true, forKey: "seenpodcast.\(item.id.uuidString)")
            default:
                break
            }
        }
        UserDefaults.standard.set(true, forKey: "notificationMediaSeeded")
    }

    func notifyNewMedia(items: [MediaItem]) async {
        guard preferences.isActive else { return }
        let branch = ServiceBranchStore.current
        for item in items {
            guard preferences.shouldNotifyMedia(item, activeBranch: branch) else { continue }
            switch item.type {
            case .guidedRun, .trainingPlan:
                await deliverIfNew(item, kind: .newWorkout, title: "New Workout", prefix: "workout")
            case .podcast:
                await deliverIfNew(item, kind: .newPodcast, title: "New Podcast", prefix: "podcast")
            default:
                continue
            }
        }
    }

    func clearBadge() async {
        await updateBadgeCount(0)
    }

    /// Icon badge = community Inbox unread only (HIG: one meaning, clear when handled).
    /// Local news/media banners do **not** bump the app icon badge.
    func syncBadge(withUnreadRemote count: Int) async {
        guard preferences.badgesEnabled, preferences.isActive else {
            await updateBadgeCount(0)
            return
        }
        await updateBadgeCount(max(0, count))
    }

    /// Clear Notification Center delivered items (e.g. when opening Inbox).
    func clearDeliveredNotifications() {
        center.removeAllDeliveredNotifications()
    }

    private func deliverIfNew(_ item: MediaItem, kind: NotificationKind, title: String, prefix: String) async {
        let key = "seen\(prefix).\(item.id.uuidString)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        await deliver(kind: kind, title: title, body: item.title, identifier: "\(prefix)-\(item.id.uuidString)")
    }

    private func deliver(
        kind: NotificationKind,
        title: String,
        body: String,
        identifier: String,
        deepLink: URL? = nil
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = kind.categoryIdentifier
        if let deepLink {
            content.userInfo[Self.deepLinkUserInfoKey] = deepLink.absoluteString
        }
        // Do not set content.badge — icon badge is owned by Inbox unread sync only.

        // Short delay so the request lands as a pending → delivered notification in Notification
        // Center / Summary even when Cadence is foreground (skin switch / feed refresh).
        // Remote friends/org push still requires a server path (deferred on CloudKit).
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1.5, repeats: false)
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        try? await center.add(request)
    }

    private func scheduleWeeklySummary(body: String = "Your week in review is ready in Personal Records.") async {
        var components = DateComponents()
        components.weekday = 1
        components.hour = 18
        components.minute = 0

        let content = UNMutableNotificationContent()
        content.title = "Weekly Run Summary"
        content.body = body
        content.sound = .default
        content.categoryIdentifier = NotificationKind.weeklySummary.categoryIdentifier

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: "weekly-summary", content: content, trigger: trigger)
        try? await center.add(request)
    }

    private func scheduleMonthlySummary(body: String = "See how your training stacked up this month.") async {
        var components = DateComponents()
        components.day = 1
        components.hour = 9
        components.minute = 0

        let content = UNMutableNotificationContent()
        content.title = "Monthly Run Summary"
        content.body = body
        content.sound = .default
        content.categoryIdentifier = NotificationKind.monthlySummary.categoryIdentifier

        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: "monthly-summary", content: content, trigger: trigger)
        try? await center.add(request)
    }

    private func weeklySummaryBody(sessions: [RunSession]) -> String {
        let cal = Calendar.current
        guard let weekStart = cal.date(byAdding: .day, value: -7, to: .now) else {
            return "Your week in review is ready in Personal Records."
        }
        let recent = sessions.filter { $0.startedAt >= weekStart }
        guard !recent.isEmpty else {
            return "No runs logged this week — open Records when you are ready to get back out."
        }
        let miles = recent.reduce(0.0) { $0 + ($1.distanceMeters / 1609.34) }
        return String(
            format: "Last 7 days: %d run%@ · %.1f mi. Open Personal Records for the full picture.",
            recent.count,
            recent.count == 1 ? "" : "s",
            miles
        )
    }

    private func monthlySummaryBody(sessions: [RunSession]) -> String {
        let cal = Calendar.current
        let month = cal.component(.month, from: .now)
        let year = cal.component(.year, from: .now)
        let recent = sessions.filter {
            cal.component(.month, from: $0.startedAt) == month
                && cal.component(.year, from: $0.startedAt) == year
        }
        guard !recent.isEmpty else {
            return "See how your training stacked up this month in Personal Records."
        }
        let miles = recent.reduce(0.0) { $0 + ($1.distanceMeters / 1609.34) }
        return String(
            format: "This month so far: %d run%@ · %.1f mi.",
            recent.count,
            recent.count == 1 ? "" : "s",
            miles
        )
    }

    private func clearDeliveredAndPending() async {
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    private func updateBadgeCount(_ count: Int) async {
        badgeCount = count
        UserDefaults.standard.set(count, forKey: "notificationBadgeCount")
        try? await center.setBadgeCount(count)
    }

    private func registerCategoriesIfNeeded() {
        guard !didRegisterCategories else { return }
        didRegisterCategories = true
        let kinds: [NotificationKind] = [
            .maradmin, .news, .weeklySummary, .monthlySummary,
            .newWorkout, .newPodcast, .checkIn, .friendsActivity,
            .friendRequest, .orgActivity
        ]
        let categories = Set(kinds.map { UNNotificationCategory(identifier: $0.categoryIdentifier, actions: [], intentIdentifiers: []) })
        center.setNotificationCategories(categories)
    }

    @objc private func appDidBecomeActive() {
        guard let url = linkAwaitingActive else { return }
        linkAwaitingActive = nil
        DeepLinkRouter.shared.handle(url)
    }

    /// The link stored on the notification, or — for news banners sent before links were stored —
    /// one rebuilt from the `news-<item id>` request identifier.
    private func deepLink(for notification: UNNotification) -> URL? {
        let content = notification.request.content
        if let link = content.userInfo[Self.deepLinkUserInfoKey] as? String {
            return URL(string: link)
        }
        let identifier = notification.request.identifier
        guard identifier.hasPrefix("news-"), !identifier.hasPrefix("news-batch-") else { return nil }
        let itemID = String(identifier.dropFirst("news-".count))
        guard UUID(uuidString: itemID) != nil else { return nil }
        let shelfRaw = NewsFeedRow.allCases.first { $0.title == content.title }?.rawValue ?? ""
        return WidgetDeepLink.newsItem(id: itemID, shelfRaw: shelfRaw, sourceURL: nil)
    }

    private func routeNotification(_ notification: UNNotification) {
        if let url = deepLink(for: notification) {
            if UIApplication.shared.applicationState == .active {
                DeepLinkRouter.shared.handle(url)
            } else {
                linkAwaitingActive = url
            }
            return
        }
        let category = notification.request.content.categoryIdentifier
        let kind = NotificationKind.fromCategory(category)
            ?? NotificationKind.fromRemoteKind(notification.request.content.userInfo["kind"] as? String ?? "")
        if let name = kind.deepLinkName {
            NotificationCenter.default.post(name: name, object: nil)
        }
    }
}

// Completion-handler forms on purpose: with the `async` forms, Swift calls UIKit's completion
// handler from a background thread after the body returns, and UIKit aborts on a notification tap
// (UIApplication _performBlockAfterCATransactionCommitSynchronizes main-thread assertion).
extension NotificationService: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .badge])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let notification = response.notification
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                NotificationService.shared.routeNotification(notification)
            }
            completionHandler()
        }
    }
}
