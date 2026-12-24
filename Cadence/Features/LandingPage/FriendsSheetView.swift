import SwiftData
import SwiftUI
import UIKit

/// Scrollable friends list presented from Profile (sheet / detachable panel).
struct FriendsSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var profiles: [UserProfile]
    @Query(RunSession.summariesNewestFirst) private var sessions: [RunSession]
    @ObservedObject private var friendsRepo = FriendsRepository.shared
    @State private var selectedProfile: UserProfile?
    @State private var inviteMessage: String?
    @State private var joinCode = ""
    @State private var isWorking = false
    @State private var selectedFriend: FriendSharedProfile?

    private var me: UserProfile? {
        profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
    }

    private var listRows: [FriendListRow] {
        if !friendsRepo.friends.isEmpty {
            return friendsRepo.friends.map { f in
                let name = CommunityIdentity.humanDisplayName(
                    f.displayName.isEmpty ? f.username : f.displayName
                )
                let handle = CommunityIdentity.humanUsername(f.username, displayName: name)
                return FriendListRow(
                    id: f.id,
                    name: name,
                    username: handle,
                    subtitle: handle == "accepted" ? "Accepted" : "@\(handle)",
                    userType: f.userType,
                    isYou: false
                )
            }
        }
        #if CADENCE_DELTA
        let personas = DemoModeSeeder.leaderboardPersonas.isEmpty
            ? DemoModeSeeder.fallbackPersonas()
            : DemoModeSeeder.leaderboardPersonas
        return personas.prefix(20).map { p in
            FriendListRow(
                id: UUID(),
                name: p.name,
                username: p.name,
                subtitle: "Demo friend",
                userType: "marine",
                isYou: false
            )
        }
        #else
        return []
        #endif
    }

    var body: some View {
        NavigationStack {
            Group {
                if listRows.isEmpty {
                    ScrollView {
                        VStack(spacing: 20) {
                            ContentUnavailableView(
                                "No friends yet",
                                systemImage: "person.2",
                                description: Text("Text an invite to add someone. If you received a code, enter it below.")
                            )
                            inviteControls
                            if let inviteMessage {
                                Text(inviteMessage)
                                    .font(.caption)
                                    .foregroundStyle(CadenceTheme.mutedText)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 24)
                            }
                        }
                        .padding(.bottom, 24)
                    }
                } else {
                    List {
                        Section {
                            inviteControls
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
                        }
                        if let me {
                            Section("You") {
                                friendRow(
                                    name: me.username.isEmpty ? me.name : me.username,
                                    subtitle: me.name,
                                    systemImage: "person.crop.circle.fill",
                                    showsChevron: true
                                ) {
                                    selectedProfile = me
                                }
                            }
                        }
                        Section("Friends (\(listRows.count))") {
                            ForEach(listRows) { row in
                                friendRow(
                                    name: row.name,
                                    subtitle: row.subtitle,
                                    systemImage: "person.fill",
                                    showsChevron: true
                                ) {
                                    selectedFriend = sharedProfile(for: row)
                                }
                            }
                        }
                        if let inviteMessage {
                            Section {
                                Text(inviteMessage)
                                    .font(.caption)
                                    .foregroundStyle(CadenceTheme.mutedText)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollContentBackground(.hidden)
                }
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.body.weight(.semibold))
                            .foregroundStyle(CadenceTheme.iconAccent)
                    }
                    .accessibilityLabel("Close")
                }
            }
            .toolbarBackground(CadenceTheme.charcoal.opacity(0.92), for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .task {
                await friendsRepo.refreshFriendsAndRequests(
                    username: me?.username,
                    displayName: me?.name,
                    userType: me?.userType.rawValue
                )
                await friendsRepo.refreshLeaderboard(scope: "week")
            }
            .refreshable {
                await friendsRepo.refreshFriendsAndRequests(
                    username: me?.username,
                    displayName: me?.name,
                    userType: me?.userType.rawValue
                )
                await friendsRepo.refreshLeaderboard(scope: "week")
            }
            .sheet(item: $selectedProfile) { prof in
                UserProfileDetailView(profile: prof)
            }
            .sheet(item: $selectedFriend) { friend in
                FriendSharedProfileView(profile: friend)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var inviteControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                Task { await sendTextInvite() }
            } label: {
                Text("Text invite")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(CadencePrimaryButtonStyle())
            .disabled(isWorking)
            .accessibilityLabel("Text invite")

            HStack(spacing: 8) {
                TextField("Enter code", text: $joinCode)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.body.monospaced())
                    .foregroundStyle(CadenceTheme.primaryText)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(CadenceTheme.fieldFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(CadenceTheme.borderAccent.opacity(0.35), lineWidth: 1)
                    )
                    .submitLabel(.go)
                    .onSubmit {
                        Task { await enterCode() }
                    }
                    .accessibilityLabel("Enter invite code")

                Button {
                    Task { await enterCode() }
                } label: {
                    Text("Add")
                        .font(.subheadline.weight(.semibold))
                        .frame(minWidth: 64, minHeight: 44)
                }
                .buttonStyle(CadenceSecondaryButtonStyle())
                .disabled(joinCode.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 || isWorking)
                .accessibilityLabel("Submit code")
            }
            Text("Someone sent you a Cadence code")
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private func friendRow(
        name: String,
        subtitle: String,
        systemImage: String,
        showsChevron: Bool,
        action: (() -> Void)? = nil
    ) -> some View {
        let content = HStack(spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(CadenceTheme.iconAccent)
                .frame(width: 36, height: 36)
                .background(CadenceTheme.fieldFill, in: Circle())
                .overlay(Circle().stroke(CadenceTheme.borderAccent.opacity(0.35), lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.primaryText)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            Spacer()
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        }
        .padding(.vertical, 4)

        if let action {
            Button(action: action) { content }
                .buttonStyle(.plain)
                .listRowBackground(CadenceTheme.fieldFill)
        } else {
            content
                .listRowBackground(CadenceTheme.fieldFill)
        }
    }

    @MainActor
    private func sendTextInvite() async {
        #if CADENCE_DELTA
        inviteMessage = "Cadence Delta is demo-only. Use live Cadence to invite a real teammate."
        return
        #else
        isWorking = true
        defer { isWorking = false }
        do {
            let invite = try await CloudKitShareService.shared.makeFriendInvite(
                username: me?.username ?? "runner",
                displayName: me?.name ?? me?.username ?? "Cadence",
                userType: me?.userType.rawValue ?? "civilian",
                serviceBranch: me?.serviceBranch.rawValue
            )
            UIPasteboard.general.string = invite.body
            await RunSummaryUploader.shared.republishCompleted(sessions.filter { $0.endedAt != nil })
            if CadenceMessageInvitePresenter.canSend {
                CadenceMessageInvitePresenter.shared.present(
                    body: invite.body,
                    code: invite.code,
                    fromName: me?.name ?? me?.username ?? "Cadence"
                ) { sent in
                    inviteMessage = sent
                        ? "Text sent. You will see them after they enter the code."
                        : "Invite not sent. Code is copied."
                }
            } else {
                inviteMessage = "Messages is not available. Invite copied. Text it to them."
            }
        } catch {
            inviteMessage = error.localizedDescription
        }
        #endif
    }

    @MainActor
    private func enterCode() async {
        #if CADENCE_DELTA
        inviteMessage = "Cadence Delta is demo-only."
        return
        #else
        let code = CommunityIdentity.normalizedInviteCode(joinCode)
        guard code.count >= 4 else {
            inviteMessage = "Enter the 8-character code they texted you."
            return
        }
        isWorking = true
        defer { isWorking = false }
        do {
            try await CloudKitShareService.shared.acceptFriendInvite(
                code: code,
                username: me?.username,
                displayName: me?.name,
                userType: me?.userType.rawValue
            )
            await friendsRepo.refreshFriendsAndRequests(
                username: me?.username,
                displayName: me?.name,
                userType: me?.userType.rawValue
            )
            await friendsRepo.refreshLeaderboard(scope: "week")
            await RunSummaryUploader.shared.republishCompleted(sessions.filter { $0.endedAt != nil })
            joinCode = ""
            inviteMessage = "You're now friends. They will see you the next time they open Friends."
        } catch {
            inviteMessage = error.localizedDescription
        }
        #endif
    }
}

private struct FriendListRow: Identifiable {
    let id: UUID
    let name: String
    let username: String
    let subtitle: String
    let userType: String
    let isYou: Bool
}

extension FriendsSheetView {
    fileprivate func sharedProfile(for row: FriendListRow) -> FriendSharedProfile {
        let match = friendsRepo.leaderboard.first { entry in
            guard !entry.you else { return false }
            let name = CommunityIdentity.humanDisplayName(
                entry.displayName.isEmpty ? entry.username : entry.displayName
            )
            let handle = CommunityIdentity.humanUsername(entry.username, displayName: name)
            return name.caseInsensitiveCompare(row.name) == .orderedSame
                || handle.caseInsensitiveCompare(row.username) == .orderedSame
        }
        return FriendSharedProfile(
            id: row.id,
            displayName: row.name,
            username: row.username,
            scopeTitle: "This week",
            distanceMeters: match?.distanceMeters ?? 0,
            durationSeconds: match?.durationSeconds ?? 0,
            paceSecondsPerMile: match?.averagePaceSecondsPerMile,
            runCount: match?.runCount ?? 0
        )
    }
}
