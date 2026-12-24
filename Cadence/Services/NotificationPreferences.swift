import Foundation
import OSLog
import SwiftUI

/// How news and branch-tagged media notifications are elected.
enum NotificationElectionMode: String, CaseIterable, Identifiable {
    /// DOW, VA, and untagged (global) workouts/podcasts only.
    case global
    /// Global + all shelves/media for the active service skin (user can deselect shelves).
    case serviceSkin
    /// Full matrix by branch; skin does not gate.
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .global: "Global"
        case .serviceSkin: "My service"
        case .custom: "Custom"
        }
    }

    var subtitle: String {
        switch self {
        case .global:
            "DOW, VA, and untagged workouts/podcasts. No branch-specific news."
        case .serviceSkin:
            "Everything for your current branch skin (you can turn shelves off). Skin change retargets."
        case .custom:
            "Cherry-pick any service and shelf. Skin does not matter."
        }
    }
}

/// Single source of truth for notification toggles (device AppStorage / UserDefaults).
/// Server-backed: `friendsActivity` → PATCH /v1/me; org mute is per-membership API.
@MainActor
final class NotificationPreferences: ObservableObject {
    static let shared = NotificationPreferences()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Notifications")

    @AppStorage("notificationsMasterEnabled") var masterEnabled = false
    @AppStorage("notificationsBadgesEnabled") var badgesEnabled = true

    @AppStorage("notificationElectionMode") private var electionModeRaw: String = NotificationElectionMode.serviceSkin.rawValue

    var electionMode: NotificationElectionMode {
        get { NotificationElectionMode(rawValue: electionModeRaw) ?? .serviceSkin }
        set {
            electionModeRaw = newValue.rawValue
            objectWillChange.send()
        }
    }

    // MARK: - Global media (untagged catalog)

    @AppStorage("notifyGlobalWorkouts") var globalWorkouts = true
    @AppStorage("notifyGlobalPodcasts") var globalPodcasts = true

    // MARK: - Non-news

    @AppStorage("notifyOrganizations") var organizations = true
    @AppStorage("notifyFriendsActivity") var friendsActivity = true
    @AppStorage("notifyExertion") var exertion = false
    @AppStorage("notifyPersonalRecords") var personalRecords = true
    @AppStorage("notifyWeeklySummary") var weeklySummary = true
    @AppStorage("notifyMonthlySummary") var monthlySummary = true
    @AppStorage("notifyCheckIns") var checkIns = true
    @AppStorage("notifyPlannedWorkouts") var plannedWorkouts = false
    /// Kept for migration; not shown until triggers exist.
    @AppStorage("notifyReminders") var reminders = false

    // Legacy keys (migration)
    @AppStorage("notifyAllNews") private var legacyAllNews = true
    @AppStorage("notifyNewsMARADMINS") private var legacyMARADMINS = true
    @AppStorage("notifyNewsMarineCorps") private var legacyMarineCorps = true
    @AppStorage("notifyNewsNavy") private var legacyNavy = true
    @AppStorage("notifyNewsDOW") private var legacyDOW = true
    @AppStorage("notifyNewsVA") private var legacyVA = true
    @AppStorage("notifyNewWorkouts") private var legacyNewWorkouts = true
    @AppStorage("notifyNewPodcasts") private var legacyNewPodcasts = true
    @AppStorage("notificationPrefsMigratedV2") private var migratedV2 = false

    private let newsShelfDefaultsKey = "notifyNewsShelf."
    private let defaults = UserDefaults.standard

    private init() {
        migrateIfNeeded()
    }

    var isActive: Bool { masterEnabled }

    // MARK: - Per-shelf storage

    /// Canonical shelves users can elect (exclude legacy aliases).
    static var electableNewsRows: [NewsFeedRow] {
        NewsFeedRow.allCases.filter { row in
            switch row {
            case .marineCorps, .navy: return false // legacy aliases
            default: return true
            }
        }
    }

    static var jointNewsRows: [NewsFeedRow] { [.dowDirectives, .dow, .veteransAffairs] }

    static func serviceSpecificRows(for branch: ServiceBranch) -> [NewsFeedRow] {
        NewsFeedRow.rows(for: branch).filter { !jointNewsRows.contains($0) }
    }

    func isNewsShelfEnabled(_ row: NewsFeedRow) -> Bool {
        let key = newsShelfDefaultsKey + row.rawValue
        if defaults.object(forKey: key) == nil {
            return true // default on
        }
        return defaults.bool(forKey: key)
    }

    func setNewsShelfEnabled(_ row: NewsFeedRow, _ enabled: Bool) {
        defaults.set(enabled, forKey: newsShelfDefaultsKey + row.rawValue)
        objectWillChange.send()
    }

    // MARK: - Resolver

    /// Whether a news item from this shelf should produce a local notification.
    func shouldNotifyNews(row: NewsFeedRow, activeBranch: ServiceBranch = ServiceBranchStore.current) -> Bool {
        guard isActive else { return false }
        let canonical = Self.canonicalize(row)

        switch electionMode {
        case .global:
            return Self.jointNewsRows.contains(canonical) && isNewsShelfEnabled(canonical)

        case .serviceSkin:
            if Self.jointNewsRows.contains(canonical) {
                return isNewsShelfEnabled(canonical)
            }
            let activeRows = Self.serviceSpecificRows(for: activeBranch)
            return activeRows.contains(canonical) && isNewsShelfEnabled(canonical)

        case .custom:
            return isNewsShelfEnabled(canonical)
        }
    }

    /// Media (workouts / podcasts) eligibility.
    func shouldNotifyMedia(_ item: MediaItem, activeBranch: ServiceBranch = ServiceBranchStore.current) -> Bool {
        guard isActive else { return false }
        switch item.type {
        case .guidedRun, .trainingPlan:
            return shouldNotifyWorkout(item, activeBranch: activeBranch)
        case .podcast:
            return shouldNotifyPodcast(item, activeBranch: activeBranch)
        default:
            return false
        }
    }

    private func shouldNotifyWorkout(_ item: MediaItem, activeBranch: ServiceBranch) -> Bool {
        if item.serviceBranches.isEmpty {
            return globalWorkouts
        }
        switch electionMode {
        case .global:
            return false
        case .serviceSkin:
            return item.serviceBranches.contains(activeBranch) && globalWorkouts
        case .custom:
            // Branch-tagged: notify if user enabled any news shelf for that branch
            // or global workouts is on as a stand-in for “branch media”.
            return item.serviceBranches.contains { branch in
                Self.serviceSpecificRows(for: branch).contains { isNewsShelfEnabled($0) }
            } || globalWorkouts
        }
    }

    private func shouldNotifyPodcast(_ item: MediaItem, activeBranch: ServiceBranch) -> Bool {
        if item.serviceBranches.isEmpty {
            return globalPodcasts
        }
        switch electionMode {
        case .global:
            return false
        case .serviceSkin:
            return item.serviceBranches.contains(activeBranch) && globalPodcasts
        case .custom:
            return item.serviceBranches.contains { branch in
                Self.serviceSpecificRows(for: branch).contains { isNewsShelfEnabled($0) }
            } || globalPodcasts
        }
    }

    /// Feeds the app should poll for notification deltas (may exceed News tab shelves).
    func newsRowsToPoll(activeBranch: ServiceBranch = ServiceBranchStore.current) -> Set<NewsFeedRow> {
        guard isActive else {
            // Still poll UI shelves when master off so News tab works; caller merges.
            return Set(NewsFeedRow.rows(for: activeBranch))
        }

        var rows = Set(NewsFeedRow.rows(for: activeBranch)) // always keep UI current

        switch electionMode {
        case .global:
            for joint in Self.jointNewsRows where isNewsShelfEnabled(joint) {
                rows.insert(joint)
            }
        case .serviceSkin:
            for joint in Self.jointNewsRows where isNewsShelfEnabled(joint) {
                rows.insert(joint)
            }
            for row in Self.serviceSpecificRows(for: activeBranch) where isNewsShelfEnabled(row) {
                rows.insert(row)
            }
        case .custom:
            for row in Self.electableNewsRows where isNewsShelfEnabled(row) {
                rows.insert(row)
            }
        }
        return rows
    }

    private static func canonicalize(_ row: NewsFeedRow) -> NewsFeedRow {
        switch row {
        case .marineCorps: return .marineCorpsNews
        case .navy: return .navyNews
        default: return row
        }
    }

    // MARK: - Migration

    private func migrateIfNeeded() {
        guard !migratedV2 else { return }
        migratedV2 = true

        // Map legacy media toggles
        globalWorkouts = legacyNewWorkouts
        globalPodcasts = legacyNewPodcasts

        if legacyAllNews {
            for row in Self.electableNewsRows {
                setNewsShelfEnabled(row, true)
            }
        } else {
            setNewsShelfEnabled(.maradmins, legacyMARADMINS)
            setNewsShelfEnabled(.marineCorpsNews, legacyMarineCorps)
            setNewsShelfEnabled(.navyNews, legacyNavy)
            setNewsShelfEnabled(.dow, legacyDOW)
            setNewsShelfEnabled(.veteransAffairs, legacyVA)
        }

        electionMode = .serviceSkin
    }

    // MARK: - Profile / server sync helpers

    func enableAll() {
        masterEnabled = true
        electionMode = .serviceSkin
        globalWorkouts = true
        globalPodcasts = true
        for row in Self.electableNewsRows {
            setNewsShelfEnabled(row, true)
        }
        weeklySummary = true
        monthlySummary = true
        checkIns = true
        personalRecords = true
        friendsActivity = true
        organizations = true
    }

    func syncFromLegacyProfile(_ profile: UserProfile) {
        if profile.notifyMARADMIN { setNewsShelfEnabled(.maradmins, true) }
        if profile.notifyNewPodcasts { globalPodcasts = true }
        friendsActivity = profile.notifyFriendsActivity
        switch profile.activitySummaryFrequency {
        case .weekly:
            weeklySummary = true
        case .daily:
            weeklySummary = true
            monthlySummary = true
        case .smart:
            break
        case .off:
            weeklySummary = false
            monthlySummary = false
        }
    }

    func applyToProfile(_ profile: UserProfile) {
        profile.notifyMARADMIN = shouldNotifyNews(row: .maradmins, activeBranch: profile.serviceBranch)
        profile.notifyNewPodcasts = globalPodcasts
        profile.notifyFriendsActivity = friendsActivity
        if weeklySummary && monthlySummary {
            profile.activitySummaryFrequency = .daily
        } else if weeklySummary {
            profile.activitySummaryFrequency = .weekly
        } else if !weeklySummary && !monthlySummary {
            profile.activitySummaryFrequency = .off
        }
    }

    func syncFriendsActivityToServer() async {
        guard AuthSessionManager.shared.isAuthenticated, APIConfiguration.isConfigured else { return }
        do {
            _ = try await CadenceAPIClient.shared.patchProfile(
                PatchProfileRequest(notifyFriendsActivity: friendsActivity)
            )
        } catch {
            Self.log.error("friends activity patch failed — \(error.localizedDescription, privacy: .public)")
        }
    }
}
