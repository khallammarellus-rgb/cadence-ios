import Foundation
import OSLog
import SwiftData

/// Rebuilds a local `UserProfile` after reinstall when an auth session still exists
/// **and** Cadence has prior account evidence (CloudKit profile and/or completed-onboarding defaults).
///
/// New Apple IDs with no Cadence history must **not** get a fake shell (random/default name + demographics)
/// that skips the questionnaire — callers should send them through `OnboardingFlowView`.
@MainActor
enum LocalProfileRestorer {
    private static let log = Logger(subsystem: "com.cadence.app", category: "ProfileRestore")

    /// UserDefaults key set when onboarding completes successfully.
    static let completedOnboardingKey = "cadence.didCompleteOnboarding"

    /// Returns `true` only if a profile row exists after the call (existing or newly saved).
    /// Returns `false` without inserting when this is a **new** Apple account → force onboarding.
    static func restoreIfNeeded(modelContext: ModelContext) async -> Bool {
        do {
            let existing = try modelContext.fetch(FetchDescriptor<UserProfile>())
            if !existing.isEmpty { return true }
        } catch {
            Self.log.error("fetch failed — \(String(describing: error), privacy: .public)")
        }

        guard AuthSessionManager.shared.isAuthenticated else { return false }
        guard let appleUserId = AuthSessionManager.shared.currentUserSub(), !appleUserId.isEmpty else {
            return false
        }

        let defaults = UserDefaults.standard
        let email = AuthSessionManager.shared.session?.email
            ?? defaults.string(forKey: "lastAppleEmail")

        await CommunityBackendProvider.prepare()
        let cloudProfile = await CloudKitCommunityBackend.shared.fetchProfile(appleUserId: appleUserId)

        var username = (cloudProfile?.username
            ?? defaults.string(forKey: "lastCommunityUsername")
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var displayName = (cloudProfile?.displayName
            ?? defaults.string(forKey: "lastCommunityDisplayName")
            ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let didCompleteOnboarding = defaults.bool(forKey: completedOnboardingKey)
        let hasPriorCadenceAccount = cloudProfile != nil
            || didCompleteOnboarding
            || !username.isEmpty

        // New Apple Sign-In with no Cadence history → do not invent a profile.
        // (Apple may still provide a given name like "Drew" — that must not become a fake account.)
        guard hasPriorCadenceAccount else {
            Self.log.notice("no prior Cadence account for this Apple ID — require onboarding")
            return false
        }

        var userType: UserType = .civilian
        if let raw = cloudProfile?.userTypeRaw, let type = UserType(rawValue: raw) {
            userType = type
        }

        var serviceBranch = ServiceBranch.marineCorps
        if let raw = cloudProfile?.serviceBranchRaw, let branch = ServiceBranch(rawValue: raw) {
            serviceBranch = branch
        }

        if username.isEmpty {
            // Returning user with display name only — derive a safe handle; never random.
            let base = displayName
                .lowercased()
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: "_")
                .filter { $0.isLetter || $0.isNumber || $0 == "_" }
            username = base.isEmpty ? "runner" : String(base.prefix(32))
        }
        if displayName.isEmpty {
            displayName = username
        }

        let year = Calendar.current.component(.year, from: .now) - 25
        let profile = UserProfile(
            name: displayName,
            username: username,
            birthYear: year,
            heightCm: 175,
            weightKg: 77,
            gender: .male,
            userType: userType,
            serviceBranch: serviceBranch,
            interestedInRecruiter: nil,
            estimatedFastestMileSeconds: nil,
            estimatedMaxDistanceMeters: nil,
            estimatedMaxDistancePaceSecondsPerMile: nil,
            profileImageData: nil,
            discoverableToNonFriends: cloudProfile?.discoverable ?? true,
            preferICloudSync: CommunityPreferences.preferICloudSync,
            linkedSignInProvider: .apple,
            remoteUserID: nil,
            cognitoSub: appleUserId,
            avatarURL: nil,
            lastSyncedAt: cloudProfile != nil ? .now : nil,
            notifyFriendsActivity: NotificationPreferences.shared.friendsActivity,
            phoneNumber: nil,
            emailForLogin: email,
            isAccountValidated: true,
            hasCompletedOrganizerTutorial: false
        )
        modelContext.insert(profile)
        do {
            try modelContext.save()
        } catch {
            Self.log.error("save failed — \(String(describing: error), privacy: .public)")
            modelContext.rollback()
            return false
        }

        defaults.set(username, forKey: "lastCommunityUsername")
        defaults.set(displayName, forKey: "lastCommunityDisplayName")
        ServiceBranchStore.apply(serviceBranch, to: profile)

        do {
            let check = try modelContext.fetch(FetchDescriptor<UserProfile>())
            return !check.isEmpty
        } catch {
            Self.log.error("post-save fetch failed — \(String(describing: error), privacy: .public)")
            return false
        }
    }
}
