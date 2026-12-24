import SwiftUI

struct NotificationPreferencesSection: View {
    @ObservedObject var preferences: NotificationPreferences
    @ObservedObject var notificationService: NotificationService
    var profile: UserProfile?

    @State private var expandedBranch: ServiceBranch?

    private var activeBranch: ServiceBranch {
        profile?.serviceBranch ?? ServiceBranchStore.current
    }

    var body: some View {
        Section {
            authorizationRow

            Toggle("All Notifications", isOn: masterBinding)
                .disabled(notificationService.authorizationStatus == .denied)

            if preferences.masterEnabled {
                Toggle("App Icon Badges", isOn: badgesBinding)

                Picker("News mode", selection: electionBinding) {
                    ForEach(NotificationElectionMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }

                Text(preferences.electionMode.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                electionContent

                mediaGlobalGroup
            }
        } header: {
            Text("Notifications")
        } footer: {
            if preferences.masterEnabled {
            }
        }

        if preferences.masterEnabled {
            Section("Activity") {
                Toggle("Friends", isOn: friendsBinding)
                Toggle("Organizations", isOn: $preferences.organizations)
            }

            Section("Training & recaps") {
                Toggle("Weekly Recap", isOn: weeklyBinding)
                Toggle("Monthly Recap", isOn: monthlyBinding)
                Toggle("Gentle Check-Ins", isOn: $preferences.checkIns)
                Toggle("Personal Records", isOn: $preferences.personalRecords)
                Toggle("Exertion insights", isOn: $preferences.exertion)
                Toggle("Planned Workouts", isOn: $preferences.plannedWorkouts)
                #if DEBUG
                Button("Test weekly recap (10s)") {
                    Task { await notificationService.scheduleDebugWeeklyRecapTest() }
                }
                Text("DEBUG: lock the phone or background Cadence; a recap-category banner should land in Notification Center in 10 seconds.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                #endif
            }
        }
    }

    // MARK: - Auth

    @ViewBuilder
    private var authorizationRow: some View {
        switch notificationService.authorizationStatus {
        case .notDetermined:
            // "All Notifications" below already requests system permission on first enable —
            // a separate button here just duplicated that one action.
            EmptyView()
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                Text("Notifications are off in Settings. Enable them to receive alerts and badges.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Open Settings") {
                    notificationService.openSystemSettings()
                }
                .font(.caption.weight(.semibold))
            }
        default:
            EmptyView()
        }
    }

    // MARK: - Election content

    @ViewBuilder
    private var electionContent: some View {
        switch preferences.electionMode {
        case .global:
            jointNewsToggles

        case .serviceSkin:
            Text(activeBranch.displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CadenceTheme.gold)
            ForEach(NotificationPreferences.serviceSpecificRows(for: activeBranch), id: \.id) { row in
                Toggle(row.title, isOn: shelfBinding(row))
            }
            jointNewsToggles

        case .custom:
            jointNewsToggles
            ForEach(ServiceBranch.allCases) { branch in
                DisclosureGroup(
                    isExpanded: Binding(
                        get: { expandedBranch == branch },
                        set: { expandedBranch = $0 ? branch : nil }
                    )
                ) {
                    ForEach(NotificationPreferences.serviceSpecificRows(for: branch), id: \.id) { row in
                        Toggle(row.title, isOn: shelfBinding(row))
                    }
                } label: {
                    Text(branch.displayName)
                        .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var jointNewsToggles: some View {
        Group {
            Toggle("DOW News", isOn: shelfBinding(.dow))
            Toggle("Veterans Affairs", isOn: shelfBinding(.veteransAffairs))
        }
    }

    private var mediaGlobalGroup: some View {
        Group {
            Toggle("Untagged Workouts & Plans", isOn: $preferences.globalWorkouts)
            Toggle("Untagged Podcasts", isOn: $preferences.globalPodcasts)
        }
    }

    // MARK: - Bindings

    private var masterBinding: Binding<Bool> {
        Binding(
            get: { preferences.masterEnabled },
            set: { newValue in
                preferences.masterEnabled = newValue
                Task {
                    await notificationService.handleMasterToggle(enabled: newValue)
                    if newValue {
                        await NewsFeedStore.shared.refreshIfNeeded()
                    }
                }
            }
        )
    }

    private var badgesBinding: Binding<Bool> {
        Binding(
            get: { preferences.badgesEnabled },
            set: { newValue in
                preferences.badgesEnabled = newValue
                if !newValue {
                    Task { await notificationService.clearBadge() }
                } else {
                    Task {
                        await notificationService.syncBadge(
                            withUnreadRemote: NotificationInboxStore.shared.unreadCount
                        )
                    }
                }
            }
        )
    }

    private var electionBinding: Binding<NotificationElectionMode> {
        Binding(
            get: { preferences.electionMode },
            set: { newValue in
                preferences.electionMode = newValue
                Task { await NewsFeedStore.shared.refresh() }
            }
        )
    }

    private func shelfBinding(_ row: NewsFeedRow) -> Binding<Bool> {
        Binding(
            get: { preferences.isNewsShelfEnabled(row) },
            set: { enabled in
                preferences.setNewsShelfEnabled(row, enabled)
                if row == .maradmins {
                    profile?.notifyMARADMIN = enabled
                }
                Task { await NewsFeedStore.shared.refreshIfNeeded() }
            }
        )
    }

    private var friendsBinding: Binding<Bool> {
        Binding(
            get: { preferences.friendsActivity },
            set: { newValue in
                preferences.friendsActivity = newValue
                profile?.notifyFriendsActivity = newValue
                Task { await preferences.syncFriendsActivityToServer() }
            }
        )
    }

    private var weeklyBinding: Binding<Bool> {
        Binding(
            get: { preferences.weeklySummary },
            set: { newValue in
                preferences.weeklySummary = newValue
                preferences.applyToProfileIfPresent(profile)
                Task { await notificationService.rescheduleRecurringNotifications() }
            }
        )
    }

    private var monthlyBinding: Binding<Bool> {
        Binding(
            get: { preferences.monthlySummary },
            set: { newValue in
                preferences.monthlySummary = newValue
                preferences.applyToProfileIfPresent(profile)
                Task { await notificationService.rescheduleRecurringNotifications() }
            }
        )
    }
}

private extension NotificationPreferences {
    func applyToProfileIfPresent(_ profile: UserProfile?) {
        guard let profile else { return }
        applyToProfile(profile)
    }
}
