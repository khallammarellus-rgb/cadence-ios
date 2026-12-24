import SwiftData
import SwiftUI

/// Shared friend totals from CloudKit. Not a local `UserProfile`.
struct FriendSharedProfile: Identifiable, Equatable {
    let id: UUID
    let displayName: String
    let username: String
    let scopeTitle: String
    let distanceMeters: Double
    let durationSeconds: Double
    let paceSecondsPerMile: Double?
    let runCount: Int
}

struct FriendSharedProfileView: View {
    let profile: FriendSharedProfile

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    ProfileAvatarView(imageData: nil, name: profile.displayName, size: 88)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)

                    VStack(spacing: 4) {
                        Text(profile.displayName)
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                        if profile.username != "accepted", !profile.username.isEmpty {
                            Text("@\(profile.username)")
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        Text(profile.scopeTitle.uppercased())
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CadenceTheme.gold)
                        statRow("Distance", String(format: "%.2f mi", profile.distanceMeters / 1609.34))
                        statRow("Time", RunFormatters.elapsed(profile.durationSeconds))
                        statRow("Avg Pace", paceText)
                        statRow("Runs", "\(profile.runCount)")
                    }
                    .padding(12)
                    .cadenceCard()


                    if profile.runCount == 0 {
                        Text("No shared runs in this period. They need “Share all run summaries with friends” on when they finish a run.")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding()
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Friend")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var paceText: String {
        guard let pace = profile.paceSecondsPerMile, pace > 0 else { return "—" }
        return RunFormatters.pace(pace)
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
}

enum LeaderboardSort: String, CaseIterable, Identifiable {
    case name, distance, pace
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: "Name"
        case .distance: "Distance"
        case .pace: "Pace"
        }
    }
}

enum LeaderboardScope: String, CaseIterable, Identifiable {
    case day, week, month, year, allTime
    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: "Day"
        case .week: "Week"
        case .month: "Month"
        case .year: "Year"
        case .allTime: "All Time"
        }
    }

    var multiplier: Double {
        switch self {
        case .day: 0.15
        case .week: 1
        case .month: 3.8
        case .year: 42
        case .allTime: 68
        }
    }
}

private struct FriendEntry: Identifiable {
    let id = UUID()
    let name: String
    let username: String
    let imageData: Data?
    let distanceMiles: Double
    let durationSeconds: Double
    let paceSecondsPerMile: TimeInterval
    let runCount: Int
    let isYou: Bool
    let profile: UserProfile?
}

/// Friends distance/pace leaderboard on Personal Records (not the friends management list).
/// When `showOrgStrainFlames` is true (Organization tab only), avatars get exertion flame badges.
struct FriendsLeaderboardSection: View {
    var sectionSubtitle: String? = nil
    var showOrgStrainFlames: Bool = false
    var organizationID: UUID? = nil
    var memberships: [OrganizationMembership] = []
    var allProfiles: [UserProfile] = []
    var sessions: [RunSession] = []
    var currentProfile: UserProfile? = nil

    @Query private var profiles: [UserProfile]
    @Query(RunSession.summariesNewestFirst) private var localSessions: [RunSession]
    @ObservedObject private var friendsRepo = FriendsRepository.shared
    @State private var sort: LeaderboardSort = .distance
    @State private var scope: LeaderboardScope = .week
    @State private var selectedProfile: UserProfile?
    @State private var selectedFriend: FriendSharedProfile?
    /// Collapsed: ranks 1–2 plus the signed-in user if outside the top 2.
    @State private var isExpanded = false
    @Environment(\.cadenceOverMap) private var overMap

    private var profile: UserProfile? {
        profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
    }

    private var orgFlameByName: [String: StrainFlameKind] {
        guard showOrgStrainFlames, let organizationID else { return [:] }
        let rows = OrganizationStrainAnalytics.reportRows(
            organizationID: organizationID,
            memberships: memberships,
            profiles: allProfiles.isEmpty ? profiles : allProfiles,
            sessions: sessions,
            currentProfile: currentProfile ?? profile
        )
        var map: [String: StrainFlameKind] = [:]
        for row in rows {
            map[row.name.lowercased()] = CompoundingStrainEngine.flameKind(for: row.tier, hasData: row.hasData)
        }
        return map
    }

    private var isValidated: Bool {
        profile?.isAccountValidated ?? false
    }

    private var completedLocalSessions: [RunSession] {
        let source = sessions.isEmpty ? localSessions : sessions
        return source.filter { $0.endedAt != nil }
    }

    private var youEntry: FriendEntry {
        let you = currentProfile ?? profile
        let name = you?.username.nilIfEmpty ?? you?.name ?? "You"
        #if CADENCE_DELTA
        let yourMiles = max(10.0, DemoModeSeeder.leaderboardPersonas.map(\.distanceMilesWeek).sorted().dropLast(5).last ?? 14.0)
        let yourPace = DemoModeSeeder.userDemoPaceSeconds
        let scaledDist = yourMiles * scope.multiplier / LeaderboardScope.week.multiplier
        return FriendEntry(
            name: name,
            username: you?.username ?? "you",
            imageData: you?.profileImageData,
            distanceMiles: scaledDist,
            durationSeconds: 0,
            paceSecondsPerMile: yourPace,
            runCount: 0,
            isYou: true,
            profile: you
        )
        #else
        let scoped = completedLocalSessions.filter { session in
            CloudKitShareService.isDate(session.endedAt ?? session.startedAt, inLeaderboardScope: scope.rawValue)
        }
        let meters = scoped.reduce(0.0) { $0 + $1.distanceMeters }
        let duration = scoped.reduce(0.0) { $0 + $1.durationSeconds }
        let paceSamples = scoped.compactMap(\.averagePaceSecondsPerMile).filter { $0.isFinite && $0 > 0 }
        let pace = paceSamples.isEmpty ? 0 : paceSamples.reduce(0, +) / Double(paceSamples.count)
        return FriendEntry(
            name: name,
            username: you?.username ?? "you",
            imageData: you?.profileImageData,
            distanceMiles: meters / 1609.34,
            durationSeconds: duration,
            paceSecondsPerMile: pace,
            runCount: scoped.count,
            isYou: true,
            profile: you
        )
        #endif
    }

    private var entries: [FriendEntry] {
        var result: [FriendEntry] = [youEntry]

        if !friendsRepo.leaderboard.isEmpty {
            for entry in friendsRepo.leaderboard where !entry.you {
                result.append(
                    FriendEntry(
                        name: CommunityIdentity.humanDisplayName(
                            entry.displayName.isEmpty ? entry.username : entry.displayName
                        ),
                        username: CommunityIdentity.humanUsername(
                            entry.username,
                            displayName: CommunityIdentity.humanDisplayName(entry.displayName)
                        ),
                        imageData: nil,
                        distanceMiles: entry.distanceMeters / 1609.34,
                        durationSeconds: entry.durationSeconds,
                        paceSecondsPerMile: entry.averagePaceSecondsPerMile ?? 0,
                        runCount: entry.runCount,
                        isYou: false,
                        profile: nil
                    )
                )
            }
            return sorted(result)
        }

        #if CADENCE_DELTA
        let personas = DemoModeSeeder.leaderboardPersonas.isEmpty
            ? DemoModeSeeder.fallbackPersonas()
            : DemoModeSeeder.leaderboardPersonas
        for p in personas {
            let scaledDist = p.distanceMilesWeek * scope.multiplier / LeaderboardScope.week.multiplier
            result.append(FriendEntry(
                name: p.name,
                username: p.name,
                imageData: nil,
                distanceMiles: scaledDist,
                durationSeconds: 0,
                paceSecondsPerMile: p.paceSecondsPerMile,
                runCount: 0,
                isYou: false,
                profile: nil
            ))
        }
        #endif

        return sorted(result)
    }

    /// Indexed ranks for display (1-based). Collapsed shows 1, 2, and you if rank ≥ 3.
    private var visibleRankedEntries: [(rank: Int, entry: FriendEntry)] {
        let ranked = Array(entries.enumerated()).map { (rank: $0.offset + 1, entry: $0.element) }
        guard !isExpanded else { return ranked }
        guard ranked.count > 2 else { return ranked }

        var out: [(rank: Int, entry: FriendEntry)] = Array(ranked.prefix(2))
        if let you = ranked.first(where: { $0.entry.isYou }), you.rank > 2 {
            out.append(you)
        }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                RecordsSectionHeader(title: "Leaderboard", subtitle: sectionSubtitle)
                Spacer()
                if isValidated, entries.count > 2 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.22)) {
                            isExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isExpanded ? "Collapse" : "Show all")
                                .font(.caption.weight(.semibold))
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(CadenceLightSkin.labelColor(overMap: overMap))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !isValidated {
                Text("Validate your account to use this feature")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(.ultraThinMaterial)
                    .background(CadenceLightSkin.panelBase)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            } else {
                Picker("Sort", selection: $sort) {
                    ForEach(LeaderboardSort.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .tint(CadenceTheme.borderAccent)
                .cadenceOverMapChrome(overMap)

                Picker("Scope", selection: $scope) {
                    ForEach(LeaderboardScope.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .tint(CadenceTheme.borderAccent)
                .cadenceOverMapChrome(overMap)
                .onChange(of: scope) { _, newScope in
                    Task { await friendsRepo.refreshLeaderboard(scope: newScope.rawValue) }
                }
                .task {
                    await friendsRepo.refreshLeaderboard(scope: scope.rawValue)
                }

                VStack(spacing: 8) {
                    ForEach(visibleRankedEntries, id: \.entry.id) { item in
                        leaderboardRow(rank: item.rank, entry: item.entry)
                    }
                }
            }
        }
        .sheet(item: $selectedProfile) { prof in
            UserProfileDetailView(profile: prof)
        }
        .sheet(item: $selectedFriend) { friend in
            FriendSharedProfileView(profile: friend)
        }
    }

    private var collapseHint: String {
        if let youRank = entries.firstIndex(where: \.isYou).map({ $0 + 1 }), youRank > 2 {
            return "Showing #1, #2, and you (#\(youRank)). Expand for full board."
        }
        return "Showing top 2. Expand for full board."
    }

    private func leaderboardRow(rank: Int, entry: FriendEntry) -> some View {
        Button {
            if entry.isYou {
                selectedProfile = entry.profile ?? profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
            } else {
                selectedFriend = FriendSharedProfile(
                    id: UUID(),
                    displayName: entry.name,
                    username: entry.username,
                    scopeTitle: scope.title,
                    distanceMeters: entry.distanceMiles * 1609.34,
                    durationSeconds: entry.durationSeconds,
                    paceSecondsPerMile: entry.paceSecondsPerMile > 0 ? entry.paceSecondsPerMile : nil,
                    runCount: entry.runCount
                )
            }
        } label: {
            HStack(spacing: 12) {
                Text("\(rank)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
                    .frame(width: 20)
                Group {
                    if showOrgStrainFlames {
                        ProfileAvatarView(imageData: entry.imageData, name: entry.name, size: 32)
                            .orgStrainFlameOverlay(
                                orgFlameByName[entry.name.lowercased()] ?? .empty,
                                avatarSize: 32
                            )
                    } else {
                        ProfileAvatarView(imageData: entry.imageData, name: entry.name, size: 32)
                    }
                }
                Text(entry.name)
                    .font(.subheadline.weight(entry.isYou ? .bold : .semibold))
                    .foregroundStyle(entry.isYou ? CadenceTheme.gold : CadenceTheme.primaryText)
                Spacer()
                Text(String(format: "%.1f mi", entry.distanceMiles))
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                Text(entry.paceSecondsPerMile > 0 ? RunFormatters.pace(entry.paceSecondsPerMile) : "—")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                entry.isYou
                    ? CadenceTheme.gold.opacity(0.12)
                    : CadenceTheme.fieldFill
            )
            .background(CadenceLightSkin.panelBase)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(
                        entry.isYou
                            ? CadenceTheme.borderAccent.opacity(0.45)
                            : CadenceTheme.borderAccent.opacity(0.12),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private func sorted(_ result: [FriendEntry]) -> [FriendEntry] {
        switch sort {
        case .name:
            return result.sorted { $0.name < $1.name }
        case .distance:
            return result.sorted { $0.distanceMiles > $1.distanceMiles }
        case .pace:
            return result.sorted { lhs, rhs in
                switch (lhs.paceSecondsPerMile > 0, rhs.paceSecondsPerMile > 0) {
                case (true, false): return true
                case (false, true): return false
                default: return lhs.paceSecondsPerMile < rhs.paceSecondsPerMile
                }
            }
        }
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}
