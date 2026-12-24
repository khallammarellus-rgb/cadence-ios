import OSLog
import PhotosUI
import SwiftData
import SwiftUI
import UIKit

private extension Date {
    func navyDate() -> String {
        Self.navyDateFormatter.string(from: self).uppercased()
    }

    func navyTime() -> String {
        Self.navyTimeFormatter.string(from: self)
    }

    // Built once: bulletin and challenge rows format dates on every render.
    static let navyDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "ddMMMyy"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    static let navyTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HHmm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    func navyDateTime() -> String {
        return "\(navyDate()) \(navyTime())"
    }
}

struct OrganizationView: View {
    private static let log = Logger(subsystem: "com.cadence.app", category: "Organization")

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Organization.name) private var organizations: [Organization]
    @Query(sort: \OrganizationMembership.joinedAt) private var memberships: [OrganizationMembership]
    @Query(sort: \OrganizationActivityEvent.occurredAt, order: .reverse) private var activityEvents: [OrganizationActivityEvent]
    @Query(sort: \OrganizationChallenge.createdAt, order: .reverse) private var challenges: [OrganizationChallenge]
    @Query(sort: \OrganizationBulletin.postedAt, order: .reverse) private var bulletins: [OrganizationBulletin]
    @Query private var profiles: [UserProfile]
    @Query(RunSession.summariesNewestFirst) private var allSessions: [RunSession]

    @State private var selectedOrganizationID: UUID?
    @State private var showOrganizationPicker = false
    @State private var showOrganizerAdmin = false
    @State private var tutorialStep = 0
    @State private var showTutorial = false
    @State private var selectedProfile: UserProfile?
    @State private var showBulletinHistory = false
    @State private var selectedChallenge: OrganizationChallenge?
    @State private var showChallengeSetup = false
    @State private var showJoinSheet = false
    @State private var showCreateSheet = false
    @State private var joinCode = ""
    @State private var createName = ""
    @State private var communityStatus: String?
    @State private var showRosterSheet = false
    @State private var showCSVShare = false
    @State private var csvShareItems: [Any] = []
    @State private var csvExportError: String?

    /// Prefer the real signed-in profile over demo persona shells.
    private var profile: UserProfile? {
        profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
    }

    /// Orgs the current user belongs to (not every org row in the store).
    private var myOrganizations: [Organization] {
        guard let profile else { return organizations }
        let myOrgIDs = Set(
            memberships
                .filter { $0.userID == nil || $0.userID == profile.id || $0.userID == profile.remoteUserID }
                .map(\.organizationID)
        )
        let mine = organizations.filter { myOrgIDs.contains($0.id) }
        return mine.isEmpty ? organizations : mine
    }

    private var activeOrganization: Organization? {
        if let selectedOrganizationID,
           let match = myOrganizations.first(where: { $0.id == selectedOrganizationID }) {
            return match
        }
        return myOrganizations.first
    }

    private var currentMembership: OrganizationMembership? {
        guard let org = activeOrganization else { return nil }
        // Synced memberships use userID == nil for "me"; legacy rows may use local profile id.
        return memberships.first {
            $0.organizationID == org.id &&
            ($0.userID == nil || $0.userID == profile?.id || $0.userID == profile?.remoteUserID)
        }
    }

    private var canAdminister: Bool {
        if let role = currentMembership?.role {
            return role.isOrganizerLevel
        }
        return false
    }

    private var shouldShowOrganizerTutorial: Bool {
        guard let p = profile, canAdminister, !p.hasCompletedOrganizerTutorial else { return false }
        return true
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if let organization = activeOrganization {
                        banner(for: organization)

                        if canAdminister {
                            HStack(spacing: 10) {
                                Button {
                                    showChallengeSetup = true
                                } label: {
                                    Text("Add Challenge")
                                        .font(.subheadline.weight(.semibold))
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(CadencePrimaryButtonStyle())

                                // Less-frequent organizer admin actions tucked behind one control
                                // instead of three differently-shaped buttons competing for attention.
                                Menu {
                                    Button {
                                        showOrganizerAdmin = true
                                    } label: {
                                        Label("Organizer Features", systemImage: "gearshape")
                                    }
                                    Button {
                                        exportCSV(for: organization)
                                    } label: {
                                        Label("Export CSV", systemImage: "square.and.arrow.up")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(CadenceTheme.gold)
                                        .frame(width: 44, height: 44)
                                        .cadenceCard()
                                        .clipShape(Circle())
                                }
                                .accessibilityLabel("Organizer tools")
                            }
                            .padding(.top, -8)
                            .padding(.bottom, 4)
                        }

                        rosterSection(organization)
                        if canAdminister {
                            OrganizationStrainSection(
                                organization: organization,
                                memberships: memberships,
                                profiles: profiles,
                                sessions: allSessions,
                                currentProfile: profile
                            )
                        }
                        bulletinsSection(organization)
                        challengesSection(organization)
                        leaderboardSection(organization)
                        activitySection(organization)
                        notificationsSection(organization)
                    } else {
                        emptyState
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 52)
                // Clears the floating page-dot capsule so the last row isn't hidden under it.
                .padding(.bottom, 88)
                .environment(\.cadenceOverMap, CadenceLightSkin.isOn)
            }
            .background(CadenceTabBackground(page: .organization).ignoresSafeArea())
        }
        .task {
            await OrganizationRepository.shared.syncAll(into: modelContext)
            if selectedOrganizationID == nil || !myOrganizations.contains(where: { $0.id == selectedOrganizationID }) {
                selectedOrganizationID = myOrganizations.first?.id
            }
            repairOrganizerMembershipIfNeeded()
            // Members' runs (CloudKit) for the Activity Log; also refreshes the Unit widget.
            await OrganizationRepository.shared.syncCloudActivity(into: modelContext)
        }
        .onReceive(NotificationCenter.default.publisher(for: .pendingOrgJoinCode)) { note in
            if let code = note.userInfo?["code"] as? String {
                joinCode = code
                Task {
                    await joinOrg()
                }
            }
        }
        .confirmationDialog("Switch Organization", isPresented: $showOrganizationPicker, titleVisibility: .visible) {
            ForEach(myOrganizations) { organization in
                Button(organization.name) {
                    selectedOrganizationID = organization.id
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showOrganizerAdmin) {
            if let org = activeOrganization {
                OrganizerAdminView(organization: org, modelContext: modelContext, profile: profile, onDismiss: {
                    showOrganizerAdmin = false
                })
            }
        }
        .sheet(isPresented: $showCSVShare) {
            ActivityShareSheet(items: csvShareItems)
        }
        .alert("Export failed", isPresented: Binding(
            get: { csvExportError != nil },
            set: { if !$0 { csvExportError = nil } }
        )) {
            Button("OK", role: .cancel) { csvExportError = nil }
        } message: {
            Text(csvExportError ?? "")
        }
        .sheet(isPresented: $showTutorial) {
            // Keep simple sheet for now; inline spotlight implemented below as overlay when active
            OrganizationTutorialSpotlight(currentStep: $tutorialStep, onNext: {
                if tutorialStep < 3 { tutorialStep += 1 } else {
                    completeTutorial()
                }
            }, onComplete: {
                completeTutorial()
            })
        }
        .sheet(item: $selectedProfile) { prof in
            UserProfileDetailView(profile: prof)
        }
        .onAppear {
            if selectedOrganizationID == nil || !myOrganizations.contains(where: { $0.id == selectedOrganizationID }) {
                selectedOrganizationID = myOrganizations.first?.id
            }
            if shouldShowOrganizerTutorial && !showTutorial {
                // Auto start tutorial for organizer who hasn't completed it
                showTutorial = true
            }
        }
    }

    @ViewBuilder
    private func banner(for organization: Organization) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // Banner shows org identity only. Switcher is the long button below (no chevron control).
            Group {
                if canAdminister && myOrganizations.count <= 1 {
                    Button { showOrganizerAdmin = true } label: {
                        organizationBannerContent(organization)
                    }
                    .buttonStyle(.plain)
                } else {
                    organizationBannerContent(organization)
                }
            }

            if myOrganizations.count > 1 {
                Button {
                    showOrganizationPicker = true
                } label: {
                    Label("Switch organization", systemImage: "arrow.left.arrow.right")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(CadenceSecondaryButtonStyle())
            }

            HStack(spacing: 10) {
                Text("Invite code: \(organization.inviteCode)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceLightSkin.labelColor(overMap: true))
                Spacer(minLength: 8)
                Button {
                    UIPasteboard.general.string = organization.inviteCode
                    CadenceHaptics.lightTap()
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CadenceLightSkin.onMapIcon)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy invite code")

                ShareLink(item: "cadence://join/\(organization.inviteCode)") {
                    Image(systemName: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CadenceLightSkin.onMapIcon)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Share invite link")
            }
        }
    }

    @ViewBuilder
    private func organizationBannerContent(_ organization: Organization) -> some View {
        HStack(spacing: 12) {
            if organization.bannerStyle == .square {
                organizationBannerImage(organization)
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(organization.name)
                    .font(.cadencePageTitle)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            } else {
                ZStack(alignment: .bottomLeading) {
                    organizationBannerImage(organization)
                        .frame(height: 120)
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    Text(organization.name)
                        .font(.cadenceSectionTitle)
                        .foregroundStyle(.white)
                        .padding(14)
                }
            }
        }
    }

    @ViewBuilder
    private func organizationBannerImage(_ organization: Organization) -> some View {
        if let data = organization.bannerImageData, let uiImage = UIImage(data: data) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFill()
        } else {
            let branch = organization.serviceBranch ?? ServiceBranchStore.current
            LinearGradient(
                colors: [CadenceTheme.scarlet.opacity(0.55), CadenceTheme.navy],
                startPoint: .bottomLeading,
                endPoint: .topTrailing
            )
            .background(CadenceLightSkin.panelBase)
            .overlay {
                BranchMarkSilhouette(
                    imageName: branch.markImageName,
                    systemImage: branch.markSystemImage
                )
                .frame(width: 48, height: 48)
                .opacity(0.45)
            }
        }
    }

    private func leaderboardSection(_ organization: Organization) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FriendsLeaderboardSection(
                sectionSubtitle: "Organization mileage and pace",
                showOrgStrainFlames: true,
                organizationID: organization.id,
                memberships: memberships,
                allProfiles: profiles,
                sessions: allSessions,
                currentProfile: profile
            )
        }
    }

    private func rosterSection(_ organization: Organization) -> some View {
        let orgMembers = memberships.filter { $0.organizationID == organization.id }
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                showRosterSheet = true
            } label: {
                HStack(alignment: .center, spacing: 12) {
                    RecordsSectionHeader(
                        title: "Roster",
                        subtitle: "\(orgMembers.count) members"
                    )
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CadenceLightSkin.labelColor(overMap: true))
                        .frame(width: 28, height: 28)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open roster")
            .accessibilityHint("Opens the organization member list")
        }
        .sheet(isPresented: $showRosterSheet) {
            OrganizationRosterSheet(
                organization: organization,
                memberships: orgMembers,
                profiles: profiles,
                sessions: allSessions,
                currentProfile: profile,
                onSelectProfile: { selectedProfile = $0 }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .onChange(of: organization.id) { _, _ in
            showRosterSheet = false
        }
    }

    private func challengesSection(_ organization: Organization) -> some View {
        let orgChallenges = challenges
            .filter { $0.organizationID == organization.id }
            .sorted { ($0.dueAt ?? $0.createdAt) < ($1.dueAt ?? $1.createdAt) }

        return VStack(alignment: .leading, spacing: 12) {
            RecordsSectionHeader(title: "Challenges")
            if orgChallenges.isEmpty {
                placeholderCard("No active challenges yet")
            } else {
                ForEach(orgChallenges) { challenge in
                    Button {
                        selectedChallenge = challenge
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(challenge.title)
                                    .font(.cadenceOps(.subheadline, weight: .semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Text(challenge.kind.rawValue.capitalized)
                                    .font(.caption2)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CadenceTheme.scarlet.opacity(0.3))
                                    .clipShape(Capsule())
                            }
                            Text(challenge.details.prefix(120) + (challenge.details.count > 120 ? "..." : ""))
                                .font(.cadenceOps(.caption))
                                .foregroundStyle(CadenceTheme.mutedText)
                                .lineLimit(2)

                            HStack {
                                Text("by \(challenge.author)")
                                    .font(.caption2)
                                    .foregroundStyle(CadenceTheme.mutedText)
                                if let due = challenge.dueAt {
                                    Spacer()
                                    Text("Due: \(due.navyDate())")
                                        .font(.caption2)
                                        .foregroundStyle(CadenceTheme.gold)
                                }
                            }
                            Button("View Challenge") {}
                                .font(.caption.weight(.semibold))
                                .buttonStyle(CadenceSecondaryButtonStyle())
                                .allowsHitTesting(false)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .cadenceCard()
                        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .sheet(item: $selectedChallenge) { challenge in
            ChallengeDetailView(challenge: challenge, onStart: {
                selectedChallenge = nil
                // Start the challenge using the same flow as Set Workout
                // For demo we post a notification or rely on user going to landing; in real would prefill RunConfigurationStore
                NotificationCenter.default.post(name: .startChallengeFromOrg, object: challenge)
            })
        }
        .sheet(isPresented: $showChallengeSetup) {
            if let org = activeOrganization {
                ChallengeSetupView(organization: org, modelContext: modelContext, profile: profile, onComplete: {
                    showChallengeSetup = false
                })
            }
        }
    }

    private func bulletinsSection(_ organization: Organization) -> some View {
        let orgBulletins = bulletins
            .filter { $0.organizationID == organization.id }
            .sorted { $0.postedAt > $1.postedAt } // most recent first

        let latest = orgBulletins.first
        let hasHistory = orgBulletins.count > 1

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                RecordsSectionHeader(title: "Bulletins")
                Spacer()
                if hasHistory {
                    Button("History") {
                        showBulletinHistory = true
                    }
                    .font(.caption)
                    .buttonStyle(CadenceSecondaryButtonStyle())
                }
            }

            if let bulletin = latest {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(bulletin.title)
                            .font(.cadenceOps(.subheadline, weight: .semibold))
                            .foregroundStyle(.white)
                        Spacer()
                    }
                    Text(bulletin.body)
                        .font(.cadenceOps(.caption))
                        .foregroundStyle(CadenceTheme.mutedText)

                    let dateStr = bulletin.postedAt.navyDateTime()
                    Text("Posted by: \(bulletin.author) \(dateStr)")
                        .font(.caption2)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
                .padding(12)
                .cadenceCard()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                placeholderCard("No bulletins posted")
            }
        }
        .sheet(isPresented: $showBulletinHistory) {
            BulletinHistoryView(bulletins: orgBulletins, organizationID: organization.id, modelContext: modelContext)
        }
    }

    private func activitySection(_ organization: Organization) -> some View {
        let events = Array(activityEvents.filter { $0.organizationID == organization.id }.prefix(30))
        return VStack(alignment: .leading, spacing: 12) {
            RecordsSectionHeader(title: "Activity Log")
            if events.isEmpty {
                placeholderCard("Activity from runs, workouts, and challenges will appear here")
            } else {
                ForEach(events) { event in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(event.actorDisplayName)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(CadenceTheme.gold)
                            Spacer(minLength: 0)
                            Text(relativeTime(event.occurredAt))
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                        Text(event.summary)
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial)
                    .background(CadenceLightSkin.panelBase)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    /// "5 min. ago", "2 days ago" — short enough for the Activity Log row.
    private func relativeTime(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }

    private func notificationsSection(_ organization: Organization) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            RecordsSectionHeader(title: "Notifications", subtitle: "Alerts for this organization only")
            Toggle("Organization Notifications", isOn: organizationNotificationBinding(organization))
                .tint(CadenceTheme.tint)
                .padding(12)
                .cadenceCard()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func repairOrganizerMembershipIfNeeded() {
        guard let org = activeOrganization, let profile else { return }
        let forOrg = memberships.filter { $0.organizationID == org.id }
        guard forOrg.isEmpty else { return }
        modelContext.insert(
            OrganizationMembership(organizationID: org.id, userID: profile.id, role: .organizer)
        )
        try? modelContext.save()
    }

    private func exportCSV(for organization: Organization) {
        do {
            let pack = try OrganizationExportService.writePack(
                organization: organization,
                memberships: memberships,
                profiles: profiles,
                sessions: allSessions,
                activity: activityEvents,
                currentProfile: profile
            )
            csvShareItems = pack.urls
            showCSVShare = true
        } catch {
            csvExportError = error.localizedDescription
        }
    }

    private func organizationNotificationBinding(_ organization: Organization) -> Binding<Bool> {
        Binding(
            get: { organization.notificationsEnabled },
            set: { newValue in
                organization.notificationsEnabled = newValue
                Task {
                    do {
                        try await CadenceAPIClient.shared.setOrgNotifications(
                            orgId: organization.id,
                            enabled: newValue
                        )
                    } catch {
                        // Revert local state if server rejects.
                        organization.notificationsEnabled = !newValue
                        Self.log.error("notifications patch failed: \(error.localizedDescription, privacy: .public)")
                    }
                }
            }
        )
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            RecordsSectionHeader(
                title: "Organization",
                subtitle: "Create a unit or join with an invite code."
            )
            // Discovery hint: new orgs default to current service skin (filter at create time).
            if let communityStatus {
                Text(communityStatus)
                    .font(.caption)
                    .foregroundStyle(CadenceLightSkin.subtitleColor(overMap: true))
            }
            HStack(spacing: 12) {
                Button("Join with code") { showJoinSheet = true }
                    .buttonStyle(.borderedProminent)
                    .tint(CadenceTheme.tint)
                Button("Create organization") { showCreateSheet = true }
                    .buttonStyle(.bordered)
                    .tint(CadenceLightSkin.onMapTint)
            }
            .cadenceOverMapChrome()
            placeholderCard("Invite codes look like AB12CD34. Send the code or a cadence://join/CODE link. The other phone must use live Cadence, not Cadence Delta.")
        }
        .sheet(isPresented: $showJoinSheet) {
            NavigationStack {
                Form {
                    TextField("Invite code", text: $joinCode)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                .navigationTitle("Join Organization")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showJoinSheet = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Join") {
                            Task { await joinOrg() }
                        }
                        .disabled(joinCode.trimmingCharacters(in: .whitespacesAndNewlines).count < 4)
                    }
                }
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showCreateSheet) {
            CreateOrganizationSheet(
                initialBranch: ServiceBranchStore.current,
                onCancel: { showCreateSheet = false },
                onCreated: { org in
                    selectedOrganizationID = org.id
                    showCreateSheet = false
                    createName = ""
                    communityStatus = "Created \(org.name) · code \(org.inviteCode)"
                    NotificationCenter.default.post(name: .forceOrganizationTab, object: nil)
                },
                onError: { communityStatus = $0 }
            )
        }
    }

    private func joinOrg() async {
        let code = joinCode.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let org = try await OrganizationRepository.shared.joinOrganization(code: code, context: modelContext)
            selectedOrganizationID = org.id
            showJoinSheet = false
            joinCode = ""
            communityStatus = "Joined \(org.name)"
            NotificationCenter.default.post(name: .forceOrganizationTab, object: nil)
        } catch {
            communityStatus = error.localizedDescription
        }
    }

    private func placeholderCard(_ message: String) -> some View {
        Text(message)
            .font(.caption)
            .foregroundStyle(CadenceTheme.mutedText)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cadenceCard()
    }

    private func completeTutorial() {
        showTutorial = false
        tutorialStep = 0
        if let p = profile {
            p.hasCompletedOrganizerTutorial = true
            try? modelContext.save()
        }
        // Ensure we stay on the Organization tab (pager can sometimes reset on sheet dismiss)
        NotificationCenter.default.post(name: .forceOrganizationTab, object: nil)
    }
}

// MARK: - Bulletin History (anyone can view)

struct BulletinHistoryView: View {
    let organizationID: UUID
    let modelContext: ModelContext
    @State private var bulletins: [OrganizationBulletin]
    @Environment(\.dismiss) private var dismiss

    init(bulletins: [OrganizationBulletin], organizationID: UUID, modelContext: ModelContext) {
        self._bulletins = State(initialValue: bulletins)
        self.organizationID = organizationID
        self.modelContext = modelContext
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(bulletins) { bulletin in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(bulletin.title)
                            .font(.cadenceOps(.headline))
                            .foregroundStyle(.white)
                        Text(bulletin.body)
                            .font(.cadenceOps(.subheadline))
                            .foregroundStyle(.white.opacity(0.85))

                        let dateStr = bulletin.postedAt.navyDateTime()
                        Text("Posted by: \(bulletin.author) \(dateStr)")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    .padding(.vertical, 4)
                }
                .onDelete { indexSet in
                    deleteBulletins(at: indexSet)
                }
            }
            .scrollContentBackground(.hidden)
            .background(
                ZStack {
                    CadenceTheme.backgroundGradient
                    CadenceTheme.subtleVignette(width: 400, opacity: 0.3)
                }
            )
            .navigationTitle("Bulletin History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }
            }
        }
    }

    private func deleteBulletins(at offsets: IndexSet) {
        for index in offsets {
            let bulletin = bulletins[index]
            modelContext.delete(bulletin)
        }
        try? modelContext.save()
        bulletins.remove(atOffsets: offsets)
        WidgetSnapshotPublisher.publishUnit(context: modelContext)
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

// MARK: - Organizer Admin View

struct OrganizerAdminView: View {
    let organization: Organization
    let modelContext: ModelContext
    let profile: UserProfile?
    let onDismiss: () -> Void

    @State private var orgName: String
    @State private var bannerImageData: Data?
    @State private var isSquareBanner: Bool
    @State private var isPublic: Bool
    @State private var newBulletinTitle = ""
    @State private var newBulletinBody = ""
    @State private var showBannerPicker = false
    @State private var members: [OrganizationMembership] = []
    @State private var profilesByID: [UUID: UserProfile] = [:]
    @State private var errorMessage: String?
    @State private var inviteLinkShown = false
    @State private var bannerPickerItem: PhotosPickerItem?

    init(organization: Organization, modelContext: ModelContext, profile: UserProfile?, onDismiss: @escaping () -> Void) {
        self.organization = organization
        self.modelContext = modelContext
        self.profile = profile
        self.onDismiss = onDismiss
        _orgName = State(initialValue: organization.name)
        _bannerImageData = State(initialValue: organization.bannerImageData)
        _isSquareBanner = State(initialValue: organization.bannerStyle == .square)
        _isPublic = State(initialValue: organization.visibility == .public)
        _inviteLinkShown = State(initialValue: false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Edit Banner & Name (Organizer View)") {
                    TextField("Display Name", text: $orgName)
                        .font(.headline)

                    Button {
                        showBannerPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "photo.on.rectangle")
                            Text(bannerImageData == nil ? "Set / Change Banner Image" : "Replace Banner Image")
                            Spacer()
                            if let data = bannerImageData, let img = UIImage(data: data) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 60, height: 40)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }

                    Toggle("Square Image Setting", isOn: $isSquareBanner)
                        .tint(CadenceTheme.tint)

                    Toggle("Public (discoverable)", isOn: $isPublic)
                        .tint(CadenceTheme.tint)
                }

                if let err = errorMessage {
                    Text(err).foregroundStyle(CadenceTheme.tint)
                }

                Section("Members (remove)") {
                    if members.isEmpty {
                        Text("No members loaded.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(members) { mem in
                        let userID = mem.userID ?? UUID()
                        let name = profilesByID[userID]?.name
                        let displayName = name ?? "User \(userID.uuidString.prefix(6))"
                        HStack {
                            Text(displayName)
                            if mem.role == .organizer {
                                Text("Organizer").font(.caption).foregroundStyle(CadenceTheme.gold)
                            } else if mem.role == .coOrganizer {
                                Text("Co-Org").font(.caption).foregroundStyle(CadenceTheme.gold)
                            }
                            Spacer()
                            if mem.role != .organizer {
                                Button("Remove", role: .destructive) {
                                    removeMember(mem)
                                }
                                .font(.caption)
                            }
                        }
                    }
                }

                Section("Export") {
                    Button("Export CSV pack") {
                        do {
                            let memberships = (try? modelContext.fetch(FetchDescriptor<OrganizationMembership>())) ?? []
                            let profiles = (try? modelContext.fetch(FetchDescriptor<UserProfile>())) ?? []
                            let sessions = (try? modelContext.fetch(RunSession.summariesNewestFirst)) ?? []
                            let activity = (try? modelContext.fetch(FetchDescriptor<OrganizationActivityEvent>())) ?? []
                            let pack = try OrganizationExportService.writePack(
                                organization: organization,
                                memberships: memberships,
                                profiles: profiles,
                                sessions: sessions,
                                activity: activity,
                                currentProfile: profile
                            )
                            let sheet = UIActivityViewController(activityItems: pack.urls, applicationActivities: nil)
                            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                               let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
                                var presenter = root
                                while let shown = presenter.presentedViewController {
                                    presenter = shown
                                }
                                presenter.present(sheet, animated: true)
                            }
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                }

                Section("Invite") {
                    Button("Show Invite Link & Code") {
                        inviteLinkShown = true
                    }
                    if inviteLinkShown {
                        let code = organization.inviteCode
                        VStack(alignment: .leading) {
                            Text("https://semper.run/join/\(code)")
                                .font(.footnote)
                                .foregroundStyle(CadenceTheme.gold)
                                .textSelection(.enabled)
                            if !isPublic {
                                Text("Private code: \(code)")
                                    .font(.caption.bold())
                            }
                        }
                    }
                }

                Section("Add Bulletin") {
                    TextField("Title", text: $newBulletinTitle)
                    TextEditor(text: $newBulletinBody)
                        .frame(height: 60)
                    Button("Post Bulletin") {
                        postBulletin()
                    }
                    .disabled(newBulletinTitle.isEmpty)
                    .buttonStyle(.bordered)
                }



                Section {
                    Button("Save Changes") {
                        saveChanges()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CadenceTheme.tint)
                } footer: {
                }
            }
            .navigationTitle("Organizer Admin")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { onDismiss() }
                }
            }
            .sheet(isPresented: $showBannerPicker) {
                PhotosPicker(selection: $bannerPickerItem, matching: .images) {
                    Text("Select Banner Image")
                        .padding()
                }
            }
            .onChange(of: bannerPickerItem) { _, newItem in
                Task {
                    if let newItem, let data = try? await newItem.loadTransferable(type: Data.self) {
                        bannerImageData = data
                    }
                    bannerPickerItem = nil
                    showBannerPicker = false
                }
            }
            .onAppear {
                loadMembers()
            }
        }
    }

    private func loadMembers() {
        // Use in-memory filter (small data set) to avoid #Predicate macro issues with UUID.
        // Called from .onAppear (main thread), so safe for ModelContext.
        do {
            let allMems = try modelContext.container.mainContext.fetch(FetchDescriptor<OrganizationMembership>())
            members = allMems.filter { $0.organizationID == organization.id }
            let allProfs = try modelContext.container.mainContext.fetch(FetchDescriptor<UserProfile>())
            profilesByID = Dictionary(uniqueKeysWithValues: allProfs.map { ($0.id, $0) })
        } catch {
            // demo fallback empty
            members = []
            profilesByID = [:]
        }
    }

    private func saveChanges() {
        organization.name = orgName
        organization.bannerImageData = bannerImageData
        organization.bannerStyle = isSquareBanner ? .square : .landscape
        organization.visibility = isPublic ? .public : .private
        try? modelContext.save()
        // The Unit widget shows the org's name.
        WidgetSnapshotPublisher.publishUnit(context: modelContext)
        onDismiss()
    }

    private func removeMember(_ mem: OrganizationMembership) {
        modelContext.delete(mem)
        loadMembers()
    }

    private func postBulletin() {
        let authorName = profile?.name ?? "Organizer"
        let bulletin = OrganizationBulletin(organizationID: organization.id, title: newBulletinTitle, body: newBulletinBody, author: authorName)
        modelContext.insert(bulletin)
        newBulletinTitle = ""
        newBulletinBody = ""
        try? modelContext.save()
        WidgetSnapshotPublisher.publishUnit(context: modelContext)
    }
}

// MARK: - Challenge Detail + Start (reuses run config flow)

struct ChallengeDetailView: View {
    let challenge: OrganizationChallenge
    let onStart: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(challenge.title)
                        .font(.cadenceOps(.title2, weight: .bold))
                        .foregroundStyle(.white)

                    HStack {
                        Text(challenge.kind.rawValue.capitalized)
                            .font(.subheadline)
                            .padding(6)
                            .background(CadenceTheme.scarlet.opacity(0.25))
                            .clipShape(Capsule())
                        if let due = challenge.dueAt {
                            Text("Complete by \(due.navyDate())")
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.gold)
                        }
                        Spacer()
                    }

                    Text("Posted by \(challenge.author)")
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)

                    Divider().background(Color.white.opacity(0.15))

                    Text("Details")
                        .font(.headline)
                        .foregroundStyle(CadenceTheme.gold)

                    Text(challenge.details)
                        .font(.cadenceOps(.body))
                        .foregroundStyle(.white)

                    if let workout = challenge.coachedWorkoutTitle {
                        Text("Linked: \(workout)")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }

                    Spacer(minLength: 40)

                    Button {
                        onStart()
                        dismiss()
                    } label: {
                        Text("Start Challenge")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CadenceTheme.tint)
                    .padding(.bottom, 20)
                }
                .padding()
            }
            .background(
                ZStack {
                    CadenceTheme.backgroundGradient
                    CadenceTheme.subtleVignette(width: 400, opacity: 0.3)
                }
                .ignoresSafeArea()
            )
            .navigationTitle("Challenge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Organizer Tutorial with Spotlight + Next only

struct OrganizationTutorialSpotlight: View {
    @Binding var currentStep: Int
    let onNext: () -> Void
    let onComplete: () -> Void

    private let steps: [(title: String, description: String, hint: String)] = [
        ("Banner Image", "Tap the banner (top) to open Organizer View. Change image, name, or toggle square/landscape.", "👆 Tap banner area to edit image & style"),
        ("Display Name", "The org name is shown in the banner. Edit it via the Organizer Admin (banner tap).", "Name lives in banner"),
        ("Bulletins & Challenges", "Scroll to Bulletins and Challenges sections to post announcements or assign challenges.", "Post below in sections"),
        ("Invite or Kick Members", "Tap members in Roster to view profile or use Organizer Admin to remove and share invite link/code.", "Roster + Admin for members")
    ]

    var body: some View {
        ZStack {
            // Softer faded dim so underlying org UI (banner, roster) is still faintly visible / "illuminated"
            Color.black.opacity(0.32)
                .ignoresSafeArea()
                .onTapGesture { /* consume */ }

            VStack(spacing: 16) {
                // Spotlight card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Organizer Spotlight")
                            .font(.headline)
                            .foregroundStyle(CadenceTheme.tint)
                        Spacer()
                        Text("\(currentStep + 1)/\(steps.count)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }

                    Text(steps[currentStep].title)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)

                    Text(steps[currentStep].description)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.92))

                    Text(steps[currentStep].hint)
                        .font(.caption.italic())
                        .foregroundStyle(CadenceTheme.gold)
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 14)
                        .fill(CadenceTheme.surface.opacity(0.97))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(CadenceTheme.scarlet.opacity(0.7), lineWidth: 1.5)
                        )
                )
                .shadow(radius: 12)

                Text("Step \(currentStep + 1) of 4 — tap Next to continue. The relevant area (banner/roster/sections) is visible behind this overlay.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)

                // Next only button as requested
                Button {
                    if currentStep < steps.count - 1 {
                        onNext()
                    } else {
                        onComplete()
                    }
                } label: {
                    Text(currentStep < steps.count - 1 ? "Next" : "Done")
                        .font(.headline.weight(.semibold))
                        .frame(maxWidth: 200)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(CadenceTheme.tint)
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 20)
            .padding(.top, 60)
        }
    }
}

// MARK: - Universal Profile Detail View (shared across friends, leaderboard, roster, orgs)

struct UserProfileDetailView: View {
    let profile: UserProfile
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @Query private var allMemberships: [OrganizationMembership]
    @Query private var allOrgs: [Organization]
    /// Your own totals: the same numbers as Records › All Time. Loaded in `.task`.
    @State private var ownStats: (avgPace: TimeInterval?, avgMiles: Double, totalMiles: Double)?

    /// Only your own runs are on this iPhone, so other people's profiles show no run stats
    /// instead of invented ones.
    private var isOwnProfile: Bool {
        profile.id == (profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first)?.id
    }

    private var publicOrganizations: [Organization] {
        let memIDs = allMemberships.filter { $0.userID == profile.id }.map { $0.organizationID }
        return allOrgs.filter { memIDs.contains($0.id) && $0.visibility == .public }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ProfileAvatarView(imageData: profile.profileImageData, name: profile.name, size: 88)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)

                    VStack(alignment: .center, spacing: 4) {
                        Text(profile.name)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                        Text("@\(profile.username)")
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    .frame(maxWidth: .infinity)

                    if isOwnProfile {
                        VStack(alignment: .leading, spacing: 12) {
                            RecordsSectionHeader(title: "Run Stats", subtitle: "")
                            statRow("Avg Pace", ownStats.map { formatPace($0.avgPace) } ?? "—")
                            statRow("Avg Miles per Run", ownStats.map { String(format: "%.1f mi", $0.avgMiles) } ?? "—")
                            statRow("Total Miles Run", ownStats.map { String(format: "%.1f mi", $0.totalMiles) } ?? "—")
                        }
                        .padding(12)
                        .cadenceCard()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        RecordsSectionHeader(title: "Organizations", subtitle: profile.discoverableToNonFriends ? "Publicly visible" : "")
                        if publicOrganizations.isEmpty {
                            Text(profile.discoverableToNonFriends ? "No public organizations listed." : "Organizations hidden (private profile).")
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                        } else {
                            ForEach(publicOrganizations) { org in
                                HStack {
                                    Text(org.name)
                                    Spacer()
                                    Text(org.visibility == .public ? "Public" : "")
                                        .font(.caption)
                                        .foregroundStyle(CadenceTheme.gold)
                                }
                                .padding(8)
                                .background(.ultraThinMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    .padding(12)
                    .cadenceCard()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .padding()
            }
            .background(
                ZStack {
                    CadenceTheme.backgroundGradient
                    CadenceTheme.subtleVignette(width: 400, opacity: 0.3)
                }
                .ignoresSafeArea()
            )
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task { await loadOwnStats() }
    }

    private func loadOwnStats() async {
        guard isOwnProfile else { return }
        let runs = ((try? modelContext.fetch(RunSession.summariesNewestFirst)) ?? []).filter { $0.endedAt != nil }
        let totals = RunStatsCalculator.allTimeSnapshot(sessions: runs, weightKg: profile.weightKg)
        let pace = await RunAnalysisLoader.averagePace(over: runs)
        ownStats = (pace, totals.averageMilesPerRun, totals.milesRun)
    }

    private func statRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .foregroundStyle(.white)
            Spacer()
            Text(value)
                .foregroundStyle(CadenceTheme.gold)
                .font(.subheadline.weight(.semibold))
        }
    }

    private func formatPace(_ p: TimeInterval?) -> String {
        guard let p = p else { return "N/A" }
        let m = Int(p) / 60
        let s = Int(p) % 60
        return "\(m):\(String(format: "%02d", s)) /mi"
    }
}

// MARK: - Dedicated Challenge Setup Page (opened from Organizer Features / Add Challenge button)

struct ChallengeSetupView: View {
    let organization: Organization
    let modelContext: ModelContext
    let profile: UserProfile?
    let onComplete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var kind: OrganizationChallengeKind = .custom
    @State private var dueDate = Date().addingTimeInterval(86400 * 14)
    @State private var hasDueDate = true

    // For custom (mirrors Set Workout)
    @State private var distanceText = "3"
    @State private var hiitRoundsText = "8"
    @State private var targetLapsText = "5"
    @State private var fartlekIntervalsText = "3"
    @State private var mode: RunMode = .distance

    // For coached selection
    @State private var selectedCoached: String? = nil
    private let coachedWorkouts: [String] = [
        "3 Mile Build", "4 Mile Progression", "5 Mile Endurance", "6 Mile Long Run",
        "Build Confidence Walk-Run", "Pace Intervals 400m", "Tempo 20 min"
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section("Challenge Details") {
                    TextField("Title", text: $title)
                        .textInputAutocapitalization(.words)

                    TextEditor(text: $notes)
                        .frame(minHeight: 80)
                        .overlay(alignment: .topLeading) {
                            if notes.isEmpty {
                                Text("Notes / Description (optional)")
                                    .foregroundStyle(CadenceTheme.mutedText)
                                    .padding(4)
                            }
                        }
                }

                Section("Type") {
                    Picker("Challenge Type", selection: $kind) {
                        ForEach(OrganizationChallengeKind.allCases, id: \.self) { k in
                            Text(k.rawValue.capitalized).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                if kind == .custom {
                    Section("Workout Configuration (Set Workout template)") {
                        Picker("Mode", selection: $mode) {
                            Text("Distance").tag(RunMode.distance)
                            Text("Time").tag(RunMode.time)
                            Text("HIIT").tag(RunMode.hiit)
                            Text("Fartlek").tag(RunMode.fartlek)
                            Text("Lap").tag(RunMode.lap)
                        }
                        .pickerStyle(.segmented)

                        if mode == .distance {
                            TextField("Distance (miles)", text: $distanceText)
                                .keyboardType(.decimalPad)
                        } else if mode == .time {
                            HStack {
                                Text("Duration")
                                Spacer()
                                Stepper(value: .constant(0)) { Text("30 min") } // simplified
                            }
                        } else if mode == .hiit {
                            TextField("Rounds", text: $hiitRoundsText)
                                .keyboardType(.numberPad)
                        } else if mode == .fartlek {
                            TextField("Intervals", text: $fartlekIntervalsText)
                                .keyboardType(.numberPad)
                        } else if mode == .lap {
                            TextField("Target Laps", text: $targetLapsText)
                                .keyboardType(.numberPad)
                        }
                    }
                }

                if kind == .coachedWorkout {
                    Section("Select Coached Workout") {
                        Picker("Coached Workout", selection: $selectedCoached) {
                            Text("None").tag(nil as String?)
                            ForEach(coachedWorkouts, id: \.self) { w in
                                Text(w).tag(w as String?)
                            }
                        }
                    }
                }

                if kind == .pftCFT {
                    Section {
                    }
                }

                Section("Deadline") {
                    Toggle("Has due date", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("Complete by", selection: $dueDate, displayedComponents: .date)
                    }
                }

                Section {
                    Button("Create Challenge") {
                        createChallenge()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CadenceTheme.tint)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
                    .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Set Up Challenge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }

    private func createChallenge() {
        let authorName = profile?.name ?? "Organizer"
        var fullDetails = notes
        if kind == .custom {
            fullDetails = "Mode: \(mode.displayName)\nDistance/Rounds: \(distanceText) \(hiitRoundsText) \(targetLapsText) \(fartlekIntervalsText)\n" + notes
        } else if kind == .coachedWorkout, let coached = selectedCoached {
            fullDetails = "Coached: \(coached)\n" + notes
        } else if kind == .pftCFT {
            fullDetails = "PFT/CFT Challenge\n" + notes
        }

        let challenge = OrganizationChallenge(
            organizationID: organization.id,
            title: title.trimmingCharacters(in: .whitespaces),
            details: fullDetails,
            author: authorName,
            kind: kind,
            coachedWorkoutTitle: kind == .coachedWorkout ? selectedCoached : nil,
            dueAt: hasDueDate ? dueDate : nil
        )
        modelContext.insert(challenge)
        try? modelContext.save()
        WidgetSnapshotPublisher.publishUnit(context: modelContext)

        onComplete()
        dismiss()
    }
}

