import CoreLocation
import SwiftData
import SwiftUI

private enum RecordsOverlay: Equatable {
    case calculator
    case log(FitnessTestType)
    case editLog(UUID)
    case recentRuns
    case effortAnalysis
    case goals
}

struct PersonalRecordsView: View {
    @Query(RunSession.summariesNewestFirst) private var sessions: [RunSession]
    @Query(sort: \FitnessTestLog.testedAt, order: .reverse) private var fitnessLogs: [FitnessTestLog]
    @Query private var profiles: [UserProfile]
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var runSettings: RunSettings

    @State private var statsPeriod: StatsPeriod = .month
    @State private var activeOverlay: RecordsOverlay?
    @State private var sessionPendingDelete: RunSession?
    @State private var showClearStatsConfirmation = false
    /// Pace over the selected period, by the rule Run Analysis colors use (walks, HIIT and treadmill
    /// left out). Loaded in `.task`.
    @State private var averagePace: TimeInterval?

    private var profile: UserProfile? {
        profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
    }

    private var completedSessions: [RunSession] {
        sessions.filter { $0.endedAt != nil }
    }

    private var recentSessions: [RunSession] {
        Array(completedSessions.prefix(5))
    }

    private var latestSession: RunSession? {
        completedSessions.first
    }

    private var periodStats: RunStatsSnapshot {
        RunStatsCalculator.snapshot(
            for: statsPeriod,
            sessions: completedSessions,
            weightKg: profile?.weightKg ?? 75
        )
    }

    private var allTimeStats: RunStatsSnapshot {
        RunStatsCalculator.allTimeSnapshot(
            sessions: completedSessions,
            weightKg: profile?.weightKg ?? 75
        )
    }

    private var sessionsInSelectedPeriod: [RunSession] {
        RunStatsCalculator.completedSessions(in: statsPeriod, from: completedSessions)
    }

    var body: some View {
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing * 1.5) {
                    header
                    exertionSection
                    statsSection
                    goalsSection
                    fitnessTestsSection
                    recentRunsSection
                    FriendsLeaderboardSection(
                        sessions: completedSessions,
                        currentProfile: profile
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, 52)
                .padding(.bottom, 16)
                .environment(\.cadenceOverMap, true)
            }
            .background { recordsBackground }

            if let overlay = activeOverlay {
                overlayView(for: overlay)
                    .zIndex(10)
            }
        }
        .onAppear {
            DemoModeSeeder.seedIfNeeded(context: modelContext, profile: profile)
        }
        // Keyed by the period's runs: a period with the same runs has the same pace.
        .task(id: sessionsInSelectedPeriod.map(\.id)) {
            let pace = await RunAnalysisLoader.averagePace(over: sessionsInSelectedPeriod)
            guard !Task.isCancelled else { return }
            averagePace = pace
        }
        .alert("Delete this run?", isPresented: Binding(
            get: { sessionPendingDelete != nil },
            set: { if !$0 { sessionPendingDelete = nil } }
        )) {
            Button("Delete", role: .destructive) {
                CadenceHaptics.delete()
                if let session = sessionPendingDelete { deleteRun(session) }
                sessionPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { sessionPendingDelete = nil }
        } message: {
            Text("This run will be permanently removed from your history and stats. This cannot be undone.")
        }
        .alert(clearStatsTitle, isPresented: $showClearStatsConfirmation) {
            Button("Clear Stats", role: .destructive) { clearStats(for: statsPeriod) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(clearStatsMessage)
        }
    }

    @ViewBuilder
    private func overlayView(for overlay: RecordsOverlay) -> some View {
        switch overlay {
        case .calculator:
            if let profile {
                FitnessCalculatorPanel(profile: profile, onDismiss: dismissOverlay)
            }
        case .log(let testType):
            if let profile {
                FitnessLogPanel(profile: profile, testType: testType, onDismiss: dismissOverlay)
            }
        case .editLog(let id):
            if let profile, let log = fitnessLogs.first(where: { $0.id == id }) {
                FitnessLogPanel(profile: profile, testType: log.testType, existingLog: log, onDismiss: dismissOverlay)
            }
        case .recentRuns:
            // Full completed history (not last-5 only) so period filters and effort work.
            RecentRunsPanel(
                sessions: completedSessions,
                weightKg: profile?.weightKg ?? 75,
                onDismiss: dismissOverlay,
                onDelete: { deleteRun($0) }
            )
            .environmentObject(runSettings)
        case .effortAnalysis:
            EffortAnalysisPanel(
                sessions: completedSessions,
                weightKg: profile?.weightKg ?? 75,
                onDismiss: dismissOverlay
            )
        case .goals:
            if let profile {
                GoalsPanel(
                    profile: profile,
                    sessions: completedSessions,
                    fitnessLogs: fitnessLogs,
                    onDismiss: dismissOverlay
                )
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: CadenceTheme.smallSpacing) {
            Text("Personal Records")
                .font(.cadencePageTitle)
                .foregroundStyle(CadenceLightSkin.onMapText)

            if let profile {
                HStack(spacing: 10) {
                    ProfileAvatarView(
                        imageData: profile.profileImageData,
                        name: profile.username.nilIfEmpty ?? profile.name,
                        size: 28
                    )
                    Text(profile.username.nilIfEmpty ?? profile.name)
                        .font(.subheadline)
                        .foregroundStyle(CadenceLightSkin.onMapSubtitle)
                }
            }
        }
    }

    // MARK: - Stats

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                RecordsSectionHeader(title: "Stats")
                Spacer(minLength: 8)
                if !sessionsInSelectedPeriod.isEmpty {
                    // Destructive action tucked in an overflow menu, not a standing red label
                    // sitting next to your numbers.
                    Menu {
                        Button(role: .destructive) {
                            showClearStatsConfirmation = true
                        } label: {
                            Label(statsPeriod.clearStatsLabel, systemImage: "trash")
                        }
                    } label: {
                        OnMapMenuIcon()
                    }
                    .accessibilityLabel("Stats options")
                }
            }

            Picker("Period", selection: $statsPeriod) {
                ForEach(StatsPeriod.allCases) { period in
                    Text(period.title).tag(period)
                }
            }
            .pickerStyle(.segmented)
            .cadenceOverMapChrome()

            StatsDividedCard(
                topLeading: ("Miles Run", formatMiles(periodStats.milesRun)),
                topTrailing: ("Runs", "\(periodStats.runsCompleted)"),
                bottomLeading: ("Avg Miles / Run", formatMiles(periodStats.averageMilesPerRun)),
                bottomTrailing: ("Avg Pace", averagePace.map(formatPace) ?? "—")
            )
        }
    }

    // MARK: - Goals

    private var goalsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            RecordsSectionHeader(title: "Goals")

            Button { present(.goals) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "flag.checkered")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CadenceTheme.iconAccent)
                        .frame(width: 28)
                    Text("Fitness test & personal goals")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CadenceTheme.mutedText)
                }
                .frame(minHeight: 24)
                .cadenceCard()
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Background

    /// The shared map, one step past Landing, dimmed the way News dims it.
    private var recordsBackground: some View {
        ZStack {
            SharedMapBackgroundView(page: .personalRecords)
            CadenceLightSkin.feedDim
                .allowsHitTesting(false)
        }
        .ignoresSafeArea()
    }

    // MARK: - Service fitness tests (directly under stats): USMC PFT / CFT, Army AFT, …

    private var serviceBranch: ServiceBranch {
        profile?.serviceBranch ?? ServiceBranchStore.current
    }

    private var fitnessTestsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // The specialty-test menu sits in the header, like the Stats menu.
            HStack(alignment: .center) {
                RecordsSectionHeader(title: ServiceFitnessTestCatalog.sectionTitle(for: serviceBranch))
                Spacer(minLength: 8)
                specialtyMenu
            }

            VStack(alignment: .leading, spacing: 12) {
                fitnessButtonsRow
                Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5)
                HStack {
                    Text("Last test")
                        .font(.subheadline)
                        .foregroundStyle(.white)
                    Spacer()
                    Text(fitnessLogs.first.map { $0.testedAt.formatted(date: .abbreviated, time: .omitted) } ?? "None logged")
                        .font(.subheadline)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }
            .cadenceCard()

            if !fitnessLogs.isEmpty {
                VStack(spacing: 8) {
                    ForEach(fitnessLogs.prefix(6)) { log in
                        FitnessLogPreviewRow(log: log) {
                            present(.editLog(log.id))
                        }
                    }
                }
            }
        }
    }

    private var fitnessButtonsRow: some View {
        HStack(spacing: 8) {
            Button { present(.calculator) } label: {
                Text("Calculator")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())

            ForEach(Array(ServiceFitnessTestCatalog.tests(for: serviceBranch).enumerated()), id: \.element) { index, test in
                let label = Text("Log \(test.shortName)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                // First test keeps the primary style (USMC: Log PFT), like before.
                if index == 0 {
                    Button { present(.log(test.logType)) } label: { label }
                        .buttonStyle(CadencePrimaryButtonStyle())
                } else {
                    Button { present(.log(test.logType)) } label: { label }
                        .buttonStyle(CadenceSecondaryButtonStyle())
                }
            }
        }
    }

    @ViewBuilder
    private var specialtyMenu: some View {
        let specialty = ServiceFitnessTestCatalog.specialtyTests(for: serviceBranch)
        if !specialty.isEmpty {
            Menu {
                ForEach(specialty) { test in
                    Button("Log \(test.fullName)") { present(.log(test.logType)) }
                }
            } label: {
                OnMapMenuIcon()
            }
            .accessibilityLabel("Log a specialty test")
        }
    }

    // MARK: - Recent runs (single preview)

    private var recentRunsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            RecordsSectionHeader(title: "Runner Analysis")

            if let latest = latestSession {
                Button { present(.recentRuns) } label: {
                    HStack(spacing: 12) {
                        RunPreviewThumbnail(session: latest)
                            .frame(width: 80, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                        VStack(alignment: .leading, spacing: 4) {
                            Text("Latest Run")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.white.opacity(0.72))
                            Text(RunFormatters.shortDateTime(latest.endedAt ?? latest.startedAt))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            HStack(spacing: 6) {
                                Text(RunFormatters.distance(latest.distanceMeters, unit: runSettings.distanceUnit))
                                Text("·")
                                Text(RunFormatters.elapsed(latest.durationSeconds))
                            }
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    .cadenceCard()
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(role: .destructive) {
                        CadenceHaptics.delete()
                        sessionPendingDelete = latest
                    } label: {
                        Label("Delete Run", systemImage: "trash")
                    }
                }
            } else {
                emptyCard(icon: "figure.run", title: "No runs logged yet", message: "Complete a workout from the Landing Page to see your history here.")
            }
        }
    }

    // MARK: - Exertion (the page's one hero)

    private var effortSessionsAllTime: [RunSession] {
        completedSessions.filter { $0.effortRating?.computedScore != nil }
    }

    private var latestEffortSession: RunSession? {
        effortSessionsAllTime.first
    }

    /// Ratings that count toward the personal baseline, newest first (the rule the rating sheet uses).
    private var baselineScores: [Double] {
        completedSessions.compactMap { session -> Double? in
            guard let rating = session.effortRating,
                  !rating.isRecoverySession,
                  rating.countsTowardExertionHistory,
                  let score = rating.computedScore else { return nil }
            return ExertionScoreCalculator.normalizeScore(score)
        }
    }

    private var exertionLimit: Double {
        ExertionScoreCalculator.horizon(
            recentScores: baselineScores,
            ageYears: profile?.ageYears,
            gender: profile?.gender ?? .male,
            branch: serviceBranch
        )
    }

    private var exertionSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            // ⓘ sits beside the header, not inside the card Button (that would swallow the tap).
            HStack(spacing: 6) {
                RecordsSectionHeader(title: "Exertion")
                ExertionInfoButton(overMap: true)
            }

            Button { present(.effortAnalysis) } label: {
                VStack(alignment: .leading, spacing: 12) {
                    if let latest = latestEffortSession, let raw = latest.effortRating?.computedScore {
                        let rating = ExertionScoreCalculator.normalizeScore(raw)
                        HStack(alignment: .firstTextBaseline) {
                            Text(stateWord(for: latest))
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text(String(format: "%.0f", rating))
                                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                        }
                        ExertionScale(value: rating, limit: exertionLimit)
                        HStack {
                            Text(logsSummary)
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    } else {
                        HStack {
                            Text("No exertion logs yet")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }
                }
                .cadenceCard(hero: true)
            }
            .buttonStyle(.plain)
        }
    }

    /// The latest log's pattern in glance terms (Normal / Elevated / Risk).
    private func stateWord(for session: RunSession) -> String {
        if let raw = session.effortRating?.strainTierRaw,
           let tier = CombinedStrainTier(rawValue: raw) {
            return CompoundingStrainEngine.glanceLabel(for: tier, hasData: true)
        }
        return "Latest run"
    }

    /// "Avg 48.1 · 12 logs": the all-time average the old card led with, beside the count.
    private var logsSummary: String {
        let count = effortSessionsAllTime.count
        let logs = "\(count) log\(count == 1 ? "" : "s")"
        guard let average = allTimeStats.averageEffortScore else { return logs }
        return "Avg \(String(format: "%.1f", average)) · \(logs)"
    }

    private var personaFitnessSubtitle: String {
        switch profile?.userType {
        case .recruit: "Train toward minimum standards and build your baseline."
        case .marine: "Maintain combat-ready scores across the cycle."
        default: "Track official USMC fitness test results."
        }
    }

    private var clearStatsTitle: String { "Clear \(statsPeriod.title) stats?" }

    private var clearStatsMessage: String {
        let count = sessionsInSelectedPeriod.count
        let runWord = count == 1 ? "run" : "runs"
        if statsPeriod == .allTime {
            return "Are you sure? This will permanently delete all \(count) completed \(runWord) and reset your stats. This cannot be undone."
        }
        return "Are you sure? This will permanently delete \(count) completed \(runWord) from the selected \(statsPeriod.title.lowercased()) period. This cannot be undone."
    }

    private func present(_ overlay: RecordsOverlay) {
        activeOverlay = overlay
    }

    private func dismissOverlay() {
        activeOverlay = nil
    }

    private func deleteRun(_ session: RunSession) {
        let runID = session.id
        modelContext.delete(session)
        try? modelContext.save()
        afterDeletingRuns([runID])
    }

    private func clearStats(for period: StatsPeriod) {
        let doomed = RunStatsCalculator.completedSessions(in: period, from: completedSessions)
        let runIDs: [UUID] = doomed.map { $0.id }
        for session in doomed {
            modelContext.delete(session)
        }
        try? modelContext.save()
        afterDeletingRuns(runIDs)
    }

    /// Keeps the Home Screen widget and the user's org activity in step with deleted runs.
    private func afterDeletingRuns(_ runIDs: [UUID]) {
        WidgetSnapshotPublisher.publishRunStats(context: modelContext)
        OrganizationRepository.shared.withdrawRunActivity(runIDs: runIDs, context: modelContext)
    }

    private func formatMiles(_ miles: Double) -> String { String(format: "%.1f mi", miles) }
    private func formatPace(_ seconds: TimeInterval) -> String { RunFormatters.pace(seconds) }

    private func emptyCard(icon: String, title: String, message: String?) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(CadenceTheme.iconAccent)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            if let message, !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .padding(.horizontal, 20)
        .cadenceCard()
    }
}

// MARK: - Supporting views

struct RecordsSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    @Environment(\.cadenceOverMap) private var overMap

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            CadenceTheme.sectionLabel(title, color: CadenceLightSkin.labelColor(overMap: overMap))
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(CadenceLightSkin.subtitleColor(overMap: overMap))
            }
        }
    }
}

/// Four stats in one card, split by hairlines.
private struct StatsDividedCard: View {
    typealias Stat = (title: String, value: String)

    let topLeading: Stat
    let topTrailing: Stat
    let bottomLeading: Stat
    let bottomTrailing: Stat

    var body: some View {
        VStack(spacing: 0) {
            row(topLeading, topTrailing)
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 0.5).padding(.vertical, 10)
            row(bottomLeading, bottomTrailing)
        }
        .cadenceCard()
    }

    private func row(_ leading: Stat, _ trailing: Stat) -> some View {
        HStack(spacing: 0) {
            cell(leading)
            Rectangle().fill(Color.white.opacity(0.08)).frame(width: 0.5).padding(.horizontal, 12)
            cell(trailing)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func cell(_ stat: Stat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(stat.title)
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
            Text(stat.value)
                .font(.title3.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The 0–100 rating scale: a marker for the rating, and the member's limit with the band above it.
private struct ExertionScale: View {
    let value: Double
    /// From `ExertionScoreCalculator.horizon`.
    let limit: Double

    private static let limitLabelWidth: CGFloat = 28

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let width = geo.size.width
                let x = position(value, in: width)
                let limitX = position(limit, in: width)
                ZStack(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.12))
                        Rectangle()
                            .fill(CadenceTheme.danger.opacity(0.55))
                            .frame(width: width - limitX)
                            .offset(x: limitX)
                        Rectangle().fill(Color.white.opacity(0.6)).frame(width: x)
                    }
                    .frame(height: 6)
                    .clipShape(Capsule())
                    Rectangle().fill(Color.white).frame(width: 2, height: 16).offset(x: limitX - 1)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 14, height: 14)
                        .overlay(Circle().stroke(Color.black.opacity(0.55), lineWidth: 2))
                        .offset(x: x - 7)
                }
                .frame(height: 16)
            }
            .frame(height: 16)

            GeometryReader { geo in
                let width = geo.size.width
                let half = Self.limitLabelWidth / 2
                let limitX = position(limit, in: width)
                // LIMIT stays on the track; an end label it would cover steps aside.
                ZStack(alignment: .topLeading) {
                    if limitX - half > 16 {
                        Text("0")
                    }
                    Text("LIMIT")
                        .frame(width: Self.limitLabelWidth)
                        .offset(x: min(max(limitX - half, 0), width - Self.limitLabelWidth))
                    if limitX + half < width - 24 {
                        Text("100").frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(CadenceTheme.mutedText)
            }
            .frame(height: 12)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Limit \(Int(limit.rounded())) of 100")
    }

    private func position(_ rating: Double, in width: CGFloat) -> CGFloat {
        width * CGFloat(min(max(rating, 0), 100)) / 100
    }
}

private struct FitnessLogPreviewRow: View {
    let log: FitnessTestLog
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(log.testType.displayName)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.white.opacity(0.72))
                        Text("\(log.totalScore)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                        if log.editedAt != nil {
                            Text("EDITED")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }
                    Text(FitnessLogPreviewFormatter.eventsSummary(for: log))
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                        .lineLimit(2)
                    Text(timestampLabel)
                        .font(.caption2)
                        .foregroundStyle(CadenceTheme.mutedText.opacity(0.8))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .padding(12)
            .cadenceCard()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var timestampLabel: String {
        if let edited = log.editedAt {
            return "Edited \(RunFormatters.shortDateTime(edited)) · Logged \(RunFormatters.shortDate(log.testedAt))"
        }
        return RunFormatters.shortDateTime(log.testedAt)
    }
}

struct RunPreviewThumbnail: View {
    let session: RunSession

    var body: some View {
        CadenceRouteMap(
            coordinates: RouteThumbnailCache.line(for: session),
            presentation: .thumbnail
        )
    }
}

/// Thumbnail lines, decoded and simplified once per run. Records re-renders its cards often, and each
/// render decoded the whole route JSON (~6 ms for a one-hour run) and handed MapKit every GPS point.
/// At 5 m the line looks the same at thumbnail size with ~50–100 points instead of ~3,600.
@MainActor
enum RouteThumbnailCache {
    private struct Entry {
        var object: ObjectIdentifier
        var line: [CLLocationCoordinate2D]
    }

    private static var entries: [UUID: Entry] = [:]
    private static let maxEntries = 32

    static func line(for session: RunSession) -> [CLLocationCoordinate2D] {
        // A run's route never changes once saved; the object check covers a deleted run restored later.
        if let hit = entries[session.id], hit.object == ObjectIdentifier(session) { return hit.line }
        let line = RouteGeometry.simplified(session.route.clCoordinates, toleranceMeters: 5)
        if entries.count >= maxEntries { entries.removeAll(keepingCapacity: true) }
        entries[session.id] = Entry(object: ObjectIdentifier(session), line: line)
        return line
    }
}

private extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}