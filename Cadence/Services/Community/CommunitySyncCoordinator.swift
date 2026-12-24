import Foundation
import OSLog
import SwiftData

/// Pulls friends, orgs, and notifications after auth; used on launch and resume.
@MainActor
final class CommunitySyncCoordinator: ObservableObject {
    static let shared = CommunitySyncCoordinator()

    private static let log = Logger(subsystem: "com.cadence.app", category: "Community")

    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var lastError: String?
    @Published private(set) var isSyncing = false

    /// Friend summaries are re-saved on the first sync after launch, then at most this often.
    private static let friendSummaryRepublishInterval: TimeInterval = 24 * 60 * 60
    private var lastFriendSummaryRepublishAt: Date?

    private init() {}

    func syncAll(modelContext: ModelContext) async {
        #if CADENCE_DELTA
        return
        #else
        guard AuthSessionManager.shared.isAuthenticated else { return }
        guard !isSyncing else { return }

        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        // CloudKit path (live): ensure private profile exists for multi-device + future shares.
        await CommunityBackendProvider.prepare()
        if CommunityPreferences.preferICloudSync {
            await upsertCloudKitProfileIfPossible(modelContext: modelContext)
        }

        // AWS HTTP path (only when re-enabled via CommunityConfig).
        guard APIConfiguration.isConfigured else {
            await FriendsRepository.shared.refreshFriendsAndRequests()
            await FriendsRepository.shared.refreshLeaderboard(scope: "week")
            let runs = (try? modelContext.fetch(RunSession.summariesNewestFirst)) ?? []
            // The newest 80 runs, re-saved in one batch: once per launch, then daily. New runs publish
            // on save, and Friends re-publishes after an invite.
            let republishFriends = lastFriendSummaryRepublishAt.map {
                Date().timeIntervalSince($0) >= Self.friendSummaryRepublishInterval
            } ?? true
            await RunSummaryUploader.shared.republishCompleted(runs, includeFriendSummaries: republishFriends)
            if republishFriends {
                lastFriendSummaryRepublishAt = .now
            }
            // Members' runs → Organization Activity Log + Unit widget.
            await OrganizationRepository.shared.syncCloudActivity(into: modelContext)
            lastSyncedAt = .now
            return
        }

        do {
            _ = try await AuthSessionManager.shared.validIDToken()
        } catch {
            return
        }

        let defaults = UserDefaults.standard
        try? await FriendsRepository.shared.ensureBootstrapped(
            username: defaults.string(forKey: "lastCommunityUsername"),
            displayName: defaults.string(forKey: "lastCommunityDisplayName"),
            userType: nil
        )

        await FriendsRepository.shared.refreshFriendsAndRequests()
        await FriendsRepository.shared.refreshLeaderboard(scope: "week")
        let runs = (try? modelContext.fetch(RunSession.summariesNewestFirst)) ?? []
        await RunSummaryUploader.shared.republishCompleted(runs)
        await OrganizationRepository.shared.syncAll(into: modelContext)
        await DeepLinkRouter.shared.processPendingIfPossible()

        lastSyncedAt = .now
        if let err = OrganizationRepository.shared.lastError ?? FriendsRepository.shared.lastError {
            lastError = err
        }
        #endif
    }

    /// Resume entry point. Org activity first (Activity Log + Unit widget; it has its own short
    /// throttle), then `syncAll` unless one finished within `minimumInterval`.
    func syncIfStale(modelContext: ModelContext, minimumInterval: TimeInterval = 300) async {
        await OrganizationRepository.shared.syncCloudActivity(into: modelContext)
        if let lastSyncedAt, Date().timeIntervalSince(lastSyncedAt) < minimumInterval {
            return
        }
        await syncAll(modelContext: modelContext)
    }

    private func upsertCloudKitProfileIfPossible(modelContext: ModelContext) async {
        guard let appleId = AuthSessionManager.shared.currentUserSub() else { return }
        let backend = CommunityBackendProvider.current
        guard backend.isAvailable else {
            lastError = CloudKitCommunityBackend.shared.lastAvailabilityMessage
            return
        }

        let defaults = UserDefaults.standard
        let descriptor = FetchDescriptor<UserProfile>()
        let profiles = (try? modelContext.fetch(descriptor)) ?? []
        let me = profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
        let username = (me?.username.isEmpty == false ? me?.username : nil)
            ?? defaults.string(forKey: "lastCommunityUsername")
            ?? "runner"
        let display = (me?.name.isEmpty == false ? me?.name : nil)
            ?? defaults.string(forKey: "lastCommunityDisplayName")
            ?? username

        // Keep local flag in sync with community prefs.
        if let me {
            CommunityPreferences.preferICloudSync = me.preferICloudSync
        }

        do {
            try await backend.upsertProfile(
                appleUserId: appleId,
                username: username,
                displayName: display,
                userType: me?.userType.rawValue ?? UserType.civilian.rawValue,
                serviceBranch: me?.serviceBranch.rawValue,
                discoverable: me?.discoverableToNonFriends ?? true
            )
            me?.lastSyncedAt = .now
            try? modelContext.save()
        } catch {
            lastError = error.localizedDescription
            Self.log.error("CloudKit profile: \(String(describing: error), privacy: .public)")
        }
    }
}
