import Foundation
import OSLog
import SwiftData

/// Local-only wipe used by **Delete Account**, not Sign Out.
///
/// Sign Out keeps SwiftData so a returning Apple ID can restore.
/// Delete Account must match product copy: profile, run maps, goals, workouts,
/// and local org shells leave this device; CloudKit community records are
/// best-effort via `AuthSessionManager.deleteAccount()`.
enum LocalAccountWipe {
    private static let log = Logger(subsystem: "com.cadence.app", category: "Account")

    @MainActor
    static func wipeLocalCadenceData(modelContext: ModelContext) {
        var counts: [String: Int] = [:]

        func deleteAll<T: PersistentModel>(_ type: T.Type, label: String) {
            let rows = (try? modelContext.fetch(FetchDescriptor<T>())) ?? []
            counts[label] = rows.count
            for row in rows {
                modelContext.delete(row)
            }
        }

        // Org graph first (no cascade on these models).
        deleteAll(OrganizationActivityEvent.self, label: "orgActivity")
        deleteAll(OrganizationChallenge.self, label: "orgChallenges")
        deleteAll(OrganizationBulletin.self, label: "orgBulletins")
        deleteAll(OrganizationMembership.self, label: "orgMemberships")
        deleteAll(Organization.self, label: "orgs")

        deleteAll(RunSession.self, label: "runs")
        deleteAll(FitnessTestLog.self, label: "fitnessLogs")
        deleteAll(UserGoal.self, label: "goals")
        deleteAll(SavedWorkout.self, label: "savedWorkouts")
        deleteAll(PlannedRoute.self, label: "plannedRoutes")
        deleteAll(UserProfile.self, label: "profiles")

        do {
            try modelContext.save()
        } catch {
            Self.log.error("save failed — \(String(describing: error), privacy: .public)")
        }

        let defaults = UserDefaults.standard
        defaults.set(false, forKey: LocalProfileRestorer.completedOnboardingKey)
        defaults.removeObject(forKey: "lastCommunityUsername")
        defaults.removeObject(forKey: "lastCommunityDisplayName")
        defaults.removeObject(forKey: "lastAppleEmail")
        defaults.removeObject(forKey: "community.friendInviteCode")
        defaults.removeObject(forKey: "community.acceptedFriends.v1")
        defaults.removeObject(forKey: "community.orgInviteCodes")
        defaults.removeObject(forKey: CloudKitShareService.joinedFriendCodesKey)
        StravaService.shared.disconnectForAccountWipe()
        CloudKitShareService.clearLocalOrgActivityState()
        OrgHeatAlertService.clearLocalState()
        DemoModeSeeder.resetSeedFlag()
        // Home Screen widget must not keep showing the previous account's runs, units or news.
        WidgetSnapshotStore.clearAll()

        #if DEBUG
        let summary = counts.keys.sorted().map { "\($0)=\(counts[$0] ?? 0)" }.joined(separator: ", ")
        print("LocalAccountWipe: deleted \(summary)")
        #endif
    }
}
