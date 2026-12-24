import SwiftData
import SwiftUI

/// Profile › Delete Account Forever, in two steps.
///
/// 1. Delete, or sign out and keep the backup.
/// 2. Confirm that everything goes, the history backup included.
///
/// iCloud goes first. If any of it fails, nothing on this iPhone is wiped until the user retries or
/// chooses to finish anyway, because a retry needs the local org list and invite codes.
private struct AccountDeletionFlow: ViewModifier {
    @Binding var isPresented: Bool
    let onFinished: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var showFinalConfirm = false
    @State private var showCloudFailure = false
    @State private var isDeleting = false

    func body(content: Content) -> some View {
        content
            .disabled(isDeleting)
            .overlay { if isDeleting { progress } }
            .interactiveDismissDisabled(isDeleting)
            // An alert, not a confirmationDialog: that shows as a popover here, which drops Cancel.
            .alert("Delete account or sign out?", isPresented: $isPresented) {
                Button("Sign Out and Keep Backup") { signOutKeepingBackup() }
                Button("Delete Account", role: .destructive) { showFinalConfirm = true }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Signing out keeps your runs on this iPhone and your backup in iCloud. Deleting your account removes both.")
            }
            .alert("Delete everything forever?", isPresented: $showFinalConfirm) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Everything", role: .destructive) { deleteEverything() }
            } message: {
                Text("Your profile, runs, maps, exertion data, organizations you own and iCloud backup will be deleted and can never be restored.")
            }
            .alert("Couldn’t delete everything from iCloud", isPresented: $showCloudFailure) {
                Button("Try Again") { deleteEverything() }
                Button("Finish Anyway", role: .destructive) { finish() }
                Button("Cancel", role: .cancel) { CadenceBackupService.shared.resumeWrites() }
            } message: {
                Text("Some Cadence data may still be in your iCloud, including your backup. Finishing deletes what’s on this iPhone and signs you out.")
            }
    }

    private var progress: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            ProgressView("Deleting…")
        }
    }

    private func signOutKeepingBackup() {
        CadenceHaptics.mediumTap()
        let context = modelContext
        // Sign Out leaves the runs on this iPhone, so a save that fails here runs again later.
        Task { await CadenceBackupService.shared.writeBackup(context: context) }
        AuthSessionManager.shared.signOut()
        onFinished()
    }

    private func deleteEverything() {
        CadenceHaptics.delete()
        isDeleting = true
        let context = modelContext
        Task {
            let deleted = await Self.deleteCloudData(context: context)
            isDeleting = false
            if deleted {
                finish()
            } else {
                showCloudFailure = true
            }
        }
    }

    /// True when iCloud confirmed the profile, summaries, community zone, public records and backup are gone.
    /// Posts in other organizers' zones are best-effort and don't count.
    private static func deleteCloudData(context: ModelContext) async -> Bool {
        // Backgrounding the app mid-delete must not write the backup again.
        CadenceBackupService.shared.pauseWrites()
        // Org activity first: it sits in organizers' zones, which the community delete leaves,
        // and the org list is read from SwiftData before the local wipe.
        await deleteOrgActivity(context: context)
        let communityDeleted = await AuthSessionManager.shared.deleteCloudAccountData()
        // Last, so a cancel after an earlier failure is less likely to have cost the user their history.
        let backupDeleted = await CadenceBackupService.shared.deleteBackup()
        return communityDeleted && backupDeleted
    }

    /// Remove the runs this account posted to its organizations, and members' runs from orgs it
    /// organizes (best-effort).
    private static func deleteOrgActivity(context: ModelContext) async {
        #if !CADENCE_DELTA
        // First, so a sync already running can't re-post runs after they're deleted.
        CloudKitShareService.shared.suspendOrgActivityPublishing()
        let orgIDs = OrganizationRepository.shared.myOrganizationIDs(in: context)
        await OrgHeatAlertService.shared.deleteForAccountWipe(orgIds: orgIDs)
        // Not gated on "Sync community data with iCloud": turning that off doesn't withdraw posts.
        // With no iCloud account or no network these calls skip each org they can't reach.
        // What this device posted (orgs since left too; failures are queued for
        // `retryOrgActivityWithdrawals`), then anything else of ours in current orgs, by creator.
        await CloudKitShareService.shared.withdrawPublishedOrgActivity()
        guard !orgIDs.isEmpty else { return }
        await CloudKitShareService.shared.deleteMyOrgActivity(orgIds: orgIDs, purgeOwnedOrgs: true)
        // Workouts sent to units come down too; a unit this account owns loses its board.
        await OrgWorkoutBoardService.shared.removeMyPosts(orgIds: orgIDs)
        #endif
    }

    /// Wipe this iPhone and return to Sign In.
    private func finish() {
        let context = modelContext
        // Before the wipe: signed in with no profile would start a profile restore.
        AuthSessionManager.shared.signOut()
        LocalAccountWipe.wipeLocalCadenceData(modelContext: context)
        CadenceBackupService.shared.forgetThisDevice()
        CadenceBackupService.shared.resumeWrites()
        UserDefaults.standard.set(true, forKey: AuthSessionManager.accountDeletedNoticeKey)
        Task { await NotificationService.shared.clearAllForAccountWipe() }
        onFinished()
    }
}

extension View {
    /// The two-step Delete Account flow; `onFinished` runs after sign-out or deletion.
    func accountDeletionFlow(isPresented: Binding<Bool>, onFinished: @escaping () -> Void) -> some View {
        modifier(AccountDeletionFlow(isPresented: isPresented, onFinished: onFinished))
    }
}

/// On the sign-in screen after Delete Account. Only the user can end Cadence's Sign in with Apple
/// access (revoking it from the app needs a server), so this points to Apple's steps.
struct AccountDeletedNotice: View {
    private static let appleSteps = URL(string: "https://support.apple.com/102571")!

    var body: some View {
        VStack(spacing: 6) {
            Text("Account deleted")
                .font(.headline)
                .foregroundStyle(OnboardingTheme.spaceWhite)
            Link("Remove Cadence from your Apple Account", destination: Self.appleSteps)
                .font(.subheadline)
                .underline()
                .foregroundStyle(OnboardingTheme.sand)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }
}
