import OSLog
import PhotosUI
import SwiftData
import SwiftUI
import UIKit

struct ProfileSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @ObservedObject private var auth = AuthSessionManager.shared
    @ObservedObject private var notificationPreferences = NotificationPreferences.shared
    @ObservedObject private var notificationService = NotificationService.shared
    @ObservedObject private var inbox = NotificationInboxStore.shared
    @EnvironmentObject private var runSettings: RunSettings

    @Query(sort: \Organization.name) private var organizations: [Organization]
    @Query private var memberships: [OrganizationMembership]

    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showFriends = false
    @State private var showInbox = false
    @State private var showSignOutConfirm = false
    @State private var showDeleteConfirm = false
    @State private var showCreateOrg = false
    @State private var showJoinOrg = false
    @State private var orgStatusMessage: String?
    @ObservedObject private var backup = CadenceBackupService.shared
    @State private var backupMessage: String?
    @State private var showDeleteBackupQuestion = false
    @AppStorage(CommunityPreferences.shareRunsWithOrganizationsKey) private var shareRunsWithOrganizations = true
    @AppStorage(CommunityPreferences.shareHeatAlertsWithOrganizersKey) private var shareHeatAlerts = false

    private var profile: UserProfile? {
        profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
    }

    private var myOrganizations: [Organization] {
        let ids = Set(memberships.map(\.organizationID))
        return organizations.filter { ids.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Form {
                identitySection
                serviceBranchSection
                friendsSection
                organizationsSection
                visibilitySection
                backupSection
                inboxSection
                NotificationPreferencesSection(
                    preferences: notificationPreferences,
                    notificationService: notificationService,
                    profile: profile
                )
                runWidgetSection
                logoutSection
                deleteAccountSection
            }
            // Branch-aware labels (Coast Guard uses CG blue; others white/gray metal).
            .foregroundStyle(CadenceTheme.primaryText)
            .tint(CadenceTheme.borderAccent)
            .scrollContentBackground(.hidden)
            .background(CadenceTheme.backgroundGradient)
            // No "Profile" / "Identity" chrome — user already opened Profile.
            .navigationBarTitleDisplayMode(.inline)
            // Scrolled content must fade under the bar, not show through the Done button.
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(CadenceTheme.primaryText)
                }
            }
            .sheet(isPresented: $showFriends) {
                FriendsSheetView()
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showInbox) {
                NotificationInboxView()
            }
            .task {
                if let profile {
                    notificationPreferences.syncFromLegacyProfile(profile)
                }
                await notificationService.refreshAuthorizationStatus()
                await inbox.refresh()
            }
            .sheet(isPresented: $showCreateOrg) {
                CreateOrganizationSheet(
                    initialBranch: profile?.serviceBranch ?? ServiceBranchStore.current,
                    onCancel: { showCreateOrg = false },
                    onCreated: { org in
                        showCreateOrg = false
                        orgStatusMessage = "Created \(org.name) · code \(org.inviteCode)"
                        NotificationCenter.default.post(name: .forceOrganizationTab, object: nil)
                    },
                    onError: { orgStatusMessage = $0 }
                )
            }
            .sheet(isPresented: $showJoinOrg) {
                JoinOrganizationSheet(
                    onCancel: { showJoinOrg = false },
                    onJoined: { org in
                        showJoinOrg = false
                        orgStatusMessage = "Joined \(org.name)"
                        NotificationCenter.default.post(name: .forceOrganizationTab, object: nil)
                    },
                    onError: { orgStatusMessage = $0 }
                )
            }
            .alert(
                backupMessage ?? "",
                isPresented: Binding(get: { backupMessage != nil }, set: { if !$0 { backupMessage = nil } })
            ) {
                Button("OK", role: .cancel) {}
            }
            .onChange(of: selectedPhoto) { _, item in
                Task { await loadPhoto(from: item) }
            }
            .confirmationDialog("Sign out?", isPresented: $showSignOutConfirm, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) {
                    CadenceHaptics.mediumTap()
                    auth.signOut()
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog("Delete Account Forever?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Delete Account", role: .destructive) {
                    showDeleteBackupQuestion = true
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Removes your Cadence profile, workout maps, and local org shells on this device, and deletes community data Cadence stored in your iCloud (profile card and run summaries — never GPS maps). The app returns to Sign In.")
            }
            .alert("Also delete your backup?", isPresented: $showDeleteBackupQuestion) {
                Button("Keep Backup", role: .cancel) {
                    deleteAccount(alsoDeleteBackup: false)
                }
                Button("Delete Backup", role: .destructive) {
                    deleteAccount(alsoDeleteBackup: true)
                }
            } message: {
                Text("All run and exertion data will be deleted and can never be restored.")
            }
        }
    }

    @ViewBuilder
    private var identitySection: some View {
        if let profile {
            // Untitled section — no "Identity" header (removed by product request).
            Section {
                HStack {
                    Spacer()
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        profileAvatar(for: profile)
                    }
                    Spacer()
                }
                .listRowBackground(Color.clear)

                TextField("Name", text: Bindable(profile).name)
                TextField("Username", text: Bindable(profile).username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()

                Picker("User Type", selection: userTypeBinding(for: profile)) {
                    ForEach(UserType.allCases) { type in
                        Text(type.displayName).tag(type)
                    }
                }
            }
        }
    }

    private var serviceBranchSection: some View {
        Section {
            NavigationLink {
                ServiceBranchPickerView(profile: profile)
            } label: {
                HStack {
                    Text("Service")
                    Spacer()
                    Text(CadenceSkinStore.serviceRowTitle(for: profile?.serviceBranch ?? ServiceBranchStore.current))
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
        }
    }

    private var friendsSection: some View {
        Section {
            Button {
                showFriends = true
            } label: {
                HStack {
                    Label("Friends", systemImage: "person.2.fill")
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
        }
    }

    private var organizationsSection: some View {
        Section("Organizations") {
            if let orgStatusMessage {
                Text(orgStatusMessage)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            if myOrganizations.isEmpty {
                Text("No organizations yet. Create one on this device (saved locally) or join with an invite code from an org already on this phone.")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            } else {
                ForEach(myOrganizations) { org in
                    Button {
                        NotificationCenter.default.post(name: .forceOrganizationTab, object: org.id)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(org.name)
                                    .foregroundStyle(CadenceTheme.primaryText)
                                Text(org.serviceBranch?.displayName ?? "Not Applicable")
                                    .font(.caption)
                                    .foregroundStyle(CadenceTheme.mutedText)
                            }
                            Spacer()
                            Text(org.inviteCode)
                                .font(.caption.monospaced())
                                .foregroundStyle(CadenceTheme.gold)
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }
                }
            }
            Button("Create organization") { showCreateOrg = true }
            Button("Join with code") { showJoinOrg = true }
        }
    }

    @ViewBuilder
    private var visibilitySection: some View {
        if let profile {
            Section("Privacy & iCloud") {
                Toggle("Sync community data with iCloud", isOn: Bindable(profile).preferICloudSync)
                    .onChange(of: profile.preferICloudSync) { _, on in
                        CommunityPreferences.preferICloudSync = on
                        Task {
                            await CommunityBackendProvider.prepare()
                            await CommunitySyncCoordinator.shared.syncAll(modelContext: modelContext)
                        }
                    }
                Toggle("Share all run summaries with friends", isOn: shareAllBinding)
                Toggle("Share runs with my units", isOn: $shareRunsWithOrganizations)
                    .onChange(of: shareRunsWithOrganizations) { _, on in
                        guard !on else { return }
                        let orgIDs = OrganizationRepository.shared.myOrganizationIDs(in: modelContext)
                        Task {
                            // What this device posted (orgs since left too), then anything else of
                            // ours in current orgs, e.g. from before a reinstall. Failures retry on sync.
                            await CloudKitShareService.shared.withdrawPublishedOrgActivity()
                            await CloudKitShareService.shared.deleteMyOrgActivity(orgIds: orgIDs)
                        }
                    }
                Text("Members see your name, distance and time. Never your route.")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                Toggle("Share heat alerts with my organizers", isOn: $shareHeatAlerts)
                    .onChange(of: shareHeatAlerts) { _, on in
                        heatAlertSharingChanged(on)
                    }
                Text("Organizers only: your heat level after each run. Never what went into it, like your answers, ratings or heart rate.")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                Text("Profile card + run summaries (distance, time, pace, exertion) use your iCloud via Cadence’s CloudKit container. GPS maps stay on this device only. Delete Account removes cloud community data without bricking the app.")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)

                NavigationLink {
                    PrivacyDisclosureView()
                } label: {
                    HStack {
                        Text("Privacy disclosure")
                        Spacer()
                        Text("Draft")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                }
            }
        }
    }

    private var backupSection: some View {
        Section("Backup") {
            Button {
                Task {
                    let saved = await backup.writeBackup(context: modelContext, force: true)
                    backupMessage = saved ? "Backed up to iCloud." : "Couldn't reach iCloud. Try again later."
                }
            } label: {
                HStack {
                    Text("Back Up Now")
                    Spacer()
                    if let last = backup.lastBackupAt {
                        Text(last, format: .relative(presentation: .named))
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                }
            }
            Button("Restore from iCloud") {
                Task {
                    do {
                        let summary = try await backup.restore(context: modelContext)
                        backupMessage = Self.restoreMessage(summary)
                    } catch {
                        backupMessage = error.localizedDescription
                    }
                }
            }
            Button("Export Spreadsheet") {
                guard let url = backup.exportSpreadsheet(context: modelContext) else {
                    backupMessage = "Nothing to export yet."
                    return
                }
                Self.presentShareSheet(items: [url])
            }
        }
        .disabled(backup.isWorking)
    }

    private func deleteAccount(alsoDeleteBackup: Bool) {
        CadenceHaptics.delete()
        Task {
            // Org activity first: it sits in organizers' zones, which deleteAccount leaves,
            // and the org list is read from SwiftData before the local wipe.
            await deleteOrgActivityBeforeAccountWipe()
            if alsoDeleteBackup {
                await CadenceBackupService.shared.deleteBackup()
            } else {
                // The backup stays in iCloud and restores on the next sign-in.
                await CadenceBackupService.shared.writeBackup(context: modelContext)
                CadenceBackupService.shared.forgetThisDevice()
            }
            // Cloud first while the Apple session is still live; failures must not brick local wipe.
            try? await auth.deleteAccount()
            LocalAccountWipe.wipeLocalCadenceData(modelContext: modelContext)
            await NotificationService.shared.clearAllForAccountWipe()
            dismiss()
        }
    }

    static func restoreMessage(_ summary: CadenceBackupService.RestoreSummary) -> String {
        if summary.isEmpty { return "Everything in the backup is already on this iPhone." }
        var parts: [String] = []
        if summary.runs > 0 { parts.append("\(summary.runs) run\(summary.runs == 1 ? "" : "s")") }
        if summary.fitnessTests > 0 {
            parts.append("\(summary.fitnessTests) fitness test\(summary.fitnessTests == 1 ? "" : "s")")
        }
        return "Restored " + parts.joined(separator: " and ") + "."
    }

    private static func presentShareSheet(items: [Any]) {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController else { return }
        var presenter = root
        while let shown = presenter.presentedViewController { presenter = shown }
        presenter.present(sheet, animated: true)
    }

    /// On: share the last week's logged runs now. Off: take down every alert this account posted.
    private func heatAlertSharingChanged(_ on: Bool) {
        let orgIDs = OrganizationRepository.shared.myOrganizationIDs(in: modelContext)
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let recent = (try? modelContext.fetch(FetchDescriptor<RunSession>(predicate: #Predicate { $0.startedAt >= weekAgo }))) ?? []
        Task {
            if on {
                await OrgHeatAlertService.shared.syncAsMember(runs: recent, orgIds: orgIDs)
            } else {
                await OrgHeatAlertService.shared.withdrawAll(orgIds: orgIDs)
            }
        }
    }

    private var shareAllBinding: Binding<Bool> {
        Binding(
            get: { CommunityPreferences.shareAllSummariesWithFriends },
            set: { CommunityPreferences.shareAllSummariesWithFriends = $0 }
        )
    }

    /// Delete Account: remove the runs this account posted to its organizations, and members'
    /// runs from orgs it organizes (best-effort).
    private func deleteOrgActivityBeforeAccountWipe() async {
        #if !CADENCE_DELTA
        // First, so a sync already running can't re-post runs after they're deleted.
        CloudKitShareService.shared.suspendOrgActivityPublishing()
        let orgIDs = OrganizationRepository.shared.myOrganizationIDs(in: modelContext)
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

    private var inboxSection: some View {
        Section {
            Button {
                showInbox = true
            } label: {
                HStack {
                    Label("Inbox", systemImage: "bell.fill")
                    Spacer()
                    if inbox.optedInUnreadCount > 0 {
                        Text("\(inbox.optedInUnreadCount)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CadenceTheme.onBadgeText)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(CadenceTheme.badgeFill, in: Capsule())
                            .accessibilityLabel("\(inbox.optedInUnreadCount) unread")
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }
            .accessibilityHint("Opens community notifications")
        } header: {
            Text("Activity")
        } footer: {
        }
    }

    private var runWidgetSection: some View {
        Section("Run Widget") {
            Toggle("Emergency Button on Live Activity", isOn: $runSettings.runWidgetEmergencyButton)
        }
    }

    /// Reversible — a plain red row, not the same weight as an irreversible delete.
    private var logoutSection: some View {
        Section {
            Button {
                CadenceHaptics.mediumTap()
                showSignOutConfirm = true
            } label: {
                Text("Sign Out")
                    .frame(maxWidth: .infinity)
            }
            .foregroundStyle(CadenceTheme.danger)
        }
    }

    /// Irreversible — its own section at the very bottom, away from everyday actions.
    private var deleteAccountSection: some View {
        Section {
            Button {
                CadenceHaptics.delete()
                showDeleteConfirm = true
            } label: {
                Text("Delete Account Forever")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .listRowBackground(CadenceTheme.danger)
        } footer: {
            Text("Permanently removes your Cadence profile and community data. This cannot be undone.")
        }
    }

    @ViewBuilder
    private func profileAvatar(for profile: UserProfile) -> some View {
        if let data = profile.profileImageData, let uiImage = UIImage(data: data) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
                .frame(width: 88, height: 88)
                .clipShape(Circle())
                .overlay(Circle().stroke(CadenceTheme.borderAccent, lineWidth: 2))
        } else {
            ZStack {
                Circle()
                    .fill(CadenceTheme.surface)
                    .frame(width: 88, height: 88)
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 44))
                    .foregroundStyle(CadenceTheme.gold)
            }
            .overlay(Circle().stroke(CadenceTheme.borderAccent, lineWidth: 2))
        }
    }

    private func loadPhoto(from item: PhotosPickerItem?) async {
        guard let item, let profile else { return }
        if let data = try? await item.loadTransferable(type: Data.self) {
            profile.profileImageData = data
        }
    }

    private func userTypeBinding(for profile: UserProfile) -> Binding<UserType> {
        Binding(
            get: { profile.userType },
            set: { profile.userType = $0 }
        )
    }

}

// MARK: - Saved Workouts

struct SavedWorkoutsListView: View {
    var reopenSetWorkoutOnUse: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \SavedWorkout.createdAt, order: .reverse) private var workouts: [SavedWorkout]
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @Query(sort: \Organization.name) private var organizations: [Organization]
    @ObservedObject private var unitBoard = OrgWorkoutBoardService.shared

    @State private var selected: SavedWorkout?
    @State private var units: [WorkoutUnit] = []
    @State private var importing: OrgWorkoutBoardService.Incoming?

    private var organizerUnits: [WorkoutUnit] {
        units.filter(\.isOrganizer)
    }

    /// Sent to the user's units and not saved on this iPhone yet.
    private var fromUnits: [OrgWorkoutBoardService.Incoming] {
        let saved = Set(workouts.map(\.id))
        return unitBoard.incoming.filter { !saved.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            Group {
                let incoming = fromUnits
                if workouts.isEmpty && incoming.isEmpty {
                    ContentUnavailableView(
                        "No Saved Workouts",
                        systemImage: "list.bullet.rectangle",
                        description: Text("From Set Workout → HIIT, save the current plan, or save after a HIIT run.")
                    )
                } else {
                    List {
                        if !incoming.isEmpty {
                            UnitWorkoutsSection(items: incoming) { importing = $0 }
                        }
                        ForEach(workouts) { workout in
                            Button {
                                selected = workout
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(workout.title)
                                        .font(.headline)
                                        .foregroundStyle(CadenceTheme.tint)
                                    Text(workout.planPreview(maxLines: 4))
                                        .font(.cadenceOps(.caption))
                                        .foregroundStyle(CadenceTheme.gold)
                                        .lineLimit(4)
                                        .multilineTextAlignment(.leading)
                                }
                                .padding(.vertical, 4)
                            }
                            .swipeActions {
                                Button(role: .destructive) {
                                    modelContext.delete(workout)
                                    try? modelContext.save()
                                } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .refreshable { await reloadUnits() }
                }
            }
            .task { await reloadUnits() }
            .sheet(item: $importing) { item in
                SharedWorkoutImportSheet(
                    spec: item.spec,
                    savedID: item.id,
                    note: "From \(item.unitName) · sent by \(item.entry.senderName)"
                ) { importing = nil }
            }
            .navigationTitle("Saved Workouts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $selected) { workout in
                NavigationStack {
                    SavedWorkoutDetailView(
                        workout: workout,
                        organizerUnits: organizerUnits,
                        onUse: {
                            applyWorkout(workout)
                            selected = nil
                            dismiss()
                        }
                    )
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Close") { selected = nil }
                        }
                    }
                }
            }
        }
    }

    /// The user's units, then what their organizers sent (`OrgWorkoutBoardService`).
    private func reloadUnits() async {
        units = WorkoutUnit.mine(in: modelContext, organizations: organizations)
        let names = Dictionary(units.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        await unitBoard.refresh(units: names)
    }

    private func applyWorkout(_ workout: SavedWorkout) {
        var config = runConfiguration.configuration
        guard config.loadSaved(json: workout.configJSON) else { return }
        runConfiguration.configuration = config
        UserDefaults.standard.set(false, forKey: "quickRunEnabled")
        if reopenSetWorkoutOnUse {
            NotificationCenter.default.post(name: .showSetWorkoutFromChallenge, object: nil)
        }
    }
}

struct SavedWorkoutDetailView: View {
    let workout: SavedWorkout
    /// Units the user organizes; each gets a Send button.
    var organizerUnits: [WorkoutUnit] = []
    let onUse: () -> Void

    @State private var sharePDF: URL?
    @State private var showShare = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(workout.title)
                    .font(.title2.weight(.bold))
                Text("\(workout.mode.displayName) · \(workout.authorDisplayName)")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)

                Text("WORKOUT PLAN")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
                    .tracking(0.8)
                    .padding(.top, 8)

                Text(workout.plainTextShareBody())
                    .font(.cadenceOps(.body))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)

                Button {
                    onUse()
                } label: {
                    Text("Use as HIIT Workout")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CadencePrimaryButtonStyle())
                .padding(.top, 8)

                ShareToCadenceLink(workout: workout)

                ShareLink(
                    item: workout.plainTextShareBody(),
                    subject: Text(workout.title),
                    message: Text("\(CadenceBrand.displayName) workout")
                ) {
                    Label("Share as Text", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CadenceSecondaryButtonStyle())

                Button {
                    sharePDF = workout.writePDF()
                    showShare = sharePDF != nil
                } label: {
                    Label("Share as PDF", systemImage: "doc.richtext")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CadenceSecondaryButtonStyle())

                if !organizerUnits.isEmpty {
                    SendToUnitSection(workout: workout, units: organizerUnits)
                }
            }
            .padding(20)
        }
        .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showShare) {
            if let sharePDF {
                ActivityShareSheet(items: [sharePDF])
            }
        }
    }
}

/// UIKit share sheet wrapper for PDF URLs.
struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

extension SavedWorkout {
    private static let log = Logger(subsystem: "com.cadence.app", category: "SavedWorkout")

    func planPreview(maxLines: Int) -> String {
        let lines = plainTextShareBody().components(separatedBy: "\n")
        // Skip title/header lines — show plan body
        let body = lines.dropFirst(3).prefix(maxLines)
        return body.joined(separator: "\n")
    }

    /// Writes a simple multi-page-safe PDF of the workout plan for email/share.
    func writePDF() -> URL? {
        let text = plainTextShareBody()
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Cadence-\(id.uuidString.prefix(8)).pdf")

        let renderer = UIGraphicsPDFRenderer(bounds: page)
        do {
            try renderer.writePDF(to: url) { ctx in
                ctx.beginPage()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                    .foregroundColor: UIColor.black
                ]
                let inset = page.insetBy(dx: 48, dy: 48)
                (text as NSString).draw(in: inset, withAttributes: attrs)
            }
            return url
        } catch {
            Self.log.error("PDF error: \(String(describing: error), privacy: .public)")
            return nil
        }
    }
}
