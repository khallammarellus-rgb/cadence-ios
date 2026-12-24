import Charts
import MapKit
import SwiftData
import SwiftUI

struct RunAnalysisView: View {
    let session: RunSession
    var allowsDelete: Bool = false
    var onDelete: (() -> Void)?
    let onDismiss: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @State private var showSavePrompt = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button {
                    // Template save is HIIT-only (reusable / shareable HIIT structure).
                    if session.runMode == .hiit {
                        showSavePrompt = true
                    } else {
                        onDismiss()
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(CadenceTheme.tint)
                        .frame(width: 36, height: 36)
                        .background(.ultraThinMaterial)
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")

                VStack(alignment: .leading, spacing: 2) {
                    Text(session.analysisTitle)
                        .font(.cadencePageTitle)
                        .foregroundStyle(.white)
                    Text(RunFormatters.shortDateTime(session.endedAt ?? session.startedAt))
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                }

                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            RunAnalysisContent(
                session: session,
                allowsDelete: allowsDelete,
                onDelete: onDelete,
                onDismiss: onDismiss
            )
        }
        .background(CadenceTheme.charcoal.opacity(0.98))
        // Alert so both Save and No show as equal actions (title only — no subtitle).
        .alert("Save Workout to Profile?", isPresented: $showSavePrompt) {
            Button("Save") {
                saveWorkoutTemplate()
                onDismiss()
            }
            Button("No", role: .cancel) {
                onDismiss()
            }
        }
    }

    private func saveWorkoutTemplate() {
        let author = profiles.first.map { $0.username.isEmpty ? $0.name : $0.username } ?? "Marine"
        // Prefer planned template encoded at run start; never interval-events / completed-only data.
        let json: String = {
            if let template = HIITWorkoutTemplate.decode(from: session.workoutConfigJSON) {
                return template.encodeJSON() ?? session.workoutConfigJSON ?? "[]"
            }
            return session.workoutConfigJSON ?? "[]"
        }()
        let title = "\(session.runMode.displayName) · \(session.startedAt.formatted(date: .abbreviated, time: .omitted))"
        let saved = SavedWorkout(
            title: title,
            authorDisplayName: author,
            sourceSessionID: session.id,
            mode: session.runMode,
            configJSON: json
        )
        modelContext.insert(saved)
        try? modelContext.save()
    }
}

struct RunAnalysisContent: View {
    let session: RunSession
    var allowsDelete: Bool = false
    var onDelete: (() -> Void)?
    let onDismiss: () -> Void

    @EnvironmentObject private var runSettings: RunSettings
    @Environment(\.modelContext) private var modelContext
    @Query(RunSession.summariesNewestFirst) private var allSessions: [RunSession]
    @Query(sort: \PlannedRoute.createdAt, order: .reverse) private var plannedRoutes: [PlannedRoute]
    /// Scrubber position. Only the chart and map observe it, so dragging doesn't re-render this whole view.
    @StateObject private var selection = ScrubSelection()
    /// Built once per run in `.task`, off the main actor. Nil until ready.
    @State private var model: RunAnalysisModel?
    @State private var showDeleteConfirmation = false
    @State private var routeSaveMessage: String?
    @ObservedObject private var strava = StravaService.shared

    private var historicalPeers: [RunSession] {
        allSessions.filter { $0.id != session.id }
    }

    private var samples: [RouteSample] {
        model?.samples ?? []
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if allowsDelete {
                    HStack {
                        Spacer()
                        Button(role: .destructive) { showDeleteConfirmation = true } label: {
                            Label("Delete Run", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CadenceTheme.tint)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if session.runMode == .hiit {
                    hiitAnalysisPlaceholder
                } else {
                    mapSection
                    routeActions
                    paceScrubber
                    // With a GPS pace chart, heart rate is a toggle on that chart instead.
                    if model?.heartRate.isEmpty == false, model?.paceAxis == nil || (model?.samples.count ?? 0) <= 2 {
                        heartRateChart
                    }
                }
                summaryGrid
                appleHealthRow
                stravaRow
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
        .task(id: session.id) {
            let built = await RunAnalysisLoader.load(session: session, peers: allSessions)
            selection.reset(to: max(0, built.samples.count - 1))
            model = built
        }
        .alert("Delete this run?", isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                onDelete?()
                onDismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This run will be permanently removed from your history and stats.")
        }
    }

    @ViewBuilder
    private var mapSection: some View {
        if let model {
            RunAnalysisMap(model: model, selection: selection)
                .frame(height: 240)
        } else {
            // Same footprint while the model builds (~0.1 s) so nothing below jumps.
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(CadenceTheme.navy)
                .overlay { ProgressView().tint(CadenceTheme.gold) }
                .frame(height: 240)
        }
    }

    @ViewBuilder
    private var stravaRow: some View {
        if strava.isConnected {
            let uploaded = strava.isUploaded(session)
            Button {
                Task { await strava.upload(session) }
            } label: {
                HStack {
                    Image(systemName: uploaded ? "checkmark.circle.fill" : "arrow.up.circle")
                    Text(uploaded ? "Sent to Strava" : "Send to Strava")
                    Spacer()
                    if strava.isWorking { ProgressView() }
                }
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            .disabled(uploaded || strava.isWorking)
            if let error = strava.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.danger)
            }
        }
    }

    private var alreadySavedRoute: Bool {
        plannedRoutes.contains { $0.sourceRunId == session.id }
    }

    @ViewBuilder
    private var routeActions: some View {
        if let coordinates = model?.coordinates, coordinates.count >= 2 {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Button {
                        if PlannedRoute.saveRecordedRun(session: session, in: modelContext) != nil {
                            routeSaveMessage = "Saved on this iPhone."
                        } else {
                            routeSaveMessage = "No GPS path to save."
                        }
                    } label: {
                        Text(alreadySavedRoute ? "Route saved" : "Save this route")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(CadenceSecondaryButtonStyle())
                    .disabled(alreadySavedRoute)

                    if let url = PlannedRoute.walkingMapsURL(from: coordinates) {
                        ShareLink(
                            item: url,
                            subject: Text("Cadence route"),
                            message: Text("Walking directions. GPS stays on this iPhone.")
                        ) {
                            Text("Share plan")
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(CadenceSecondaryButtonStyle())
                    }
                }
                if let routeSaveMessage {
                    Text(routeSaveMessage)
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }
        }
    }

    @ViewBuilder
    private var paceScrubber: some View {
        if let model, model.samples.count > 2 {
            PaceScrubberCard(model: model, selection: selection, distanceUnit: runSettings.distanceUnit)
        }
    }

    /// Simple workout-plan style summary (no cards) for HIIT analysis.
    private var hiitAnalysisPlaceholder: some View {
        VStack(alignment: .leading, spacing: 14) {
            hiitSection("WORKOUT", lines: hiitPlanLines)
            let resultLines = hiitResultLines
            if !resultLines.isEmpty {
                hiitSection("RESULT", lines: resultLines)
            }

            Text("Distance  \(RunFormatters.distance(session.distanceMeters, unit: runSettings.distanceUnit))")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            // Format-v2 runs say it block by block under RESULT.
            if resultLines.isEmpty, let rounds = session.hiitRoundsCompleted {
                Text("Rounds completed  \(rounds)")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
            }

            // Avg BPM from workout samples (auto-captured when HR available).
            HStack(spacing: 6) {
                Text("Avg Heart Rate")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
                if let bpm = session.effortRating?.averageHeartRateBPM ?? session.averageHeartRateBPM {
                    Text("\(bpm) BPM")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(CadenceTheme.tint)
                } else {
                    Text("— BPM")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }

            if let effort = session.effortRating, let rawScore = effort.computedScore {
                let score = ExertionScoreCalculator.normalizeScore(rawScore)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(ExertionCopy.todayScoreTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(CadenceTheme.mutedText)
                        Text(String(format: "%.0f", score))
                            .font(.title3.weight(.bold).monospacedDigit())
                            .foregroundStyle(effortScoreColor(score))
                        Text("/100")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(CadenceTheme.mutedText)
                        ExertionInfoButton()
                    }
                    if let personal = effort.personalBaseline {
                        Text("\(ExertionCopy.yourBaselineTitle)  \(String(format: "%.0f", ExertionScoreCalculator.normalizeScore(personal)))")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    if let objective = effort.objectiveBaseline {
                        Text("\(ExertionCopy.standardBaselineTitle)  \(String(format: "%.0f", ExertionScoreCalculator.normalizeScore(objective)))")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    if let residual = effort.objectiveResidual ?? effort.objectiveEfficiencyIndex {
                        Text("\(ExertionCopy.efficiencyTitle)  \(ExertionScoreCalculator.objectiveEfficiencyLabel(residual: residual))")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    if let tierRaw = effort.strainTierRaw,
                       let tier = CombinedStrainTier(rawValue: tierRaw),
                       tier != .normal {
                        Text("Pattern: \(CompoundingStrainEngine.shortLabel(for: tier))")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(CadenceTheme.gold)
                    }
                    if let note = effort.strainPlainLanguage, !note.isEmpty {
                        Text(note)
                            .font(.caption2)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    if let level = effort.heatHorizonLevel.flatMap(HeatHorizonLevel.init(rawValue:)), level >= .headsUp {
                        Text("Heat: \(level.label)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(level == .high ? CadenceTheme.danger : CadenceTheme.gold)
                        if let heatNote = effort.heatPlainLanguage, !heatNote.isEmpty {
                            Text(heatNote)
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }
                    let reported = CheckInSymptom.decode(effort.symptoms)
                    if !reported.isEmpty {
                        Text("Check-in: " + CheckInSymptom.line(reported))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CadenceTheme.primaryText)
                        if let response = ExertionCheckIn.response(for: reported) {
                            Text(response.text)
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }
                    if HeatIllnessEducation.shouldShowSignsAndSymptoms(
                        tier: effort.strainTierRaw.flatMap(CombinedStrainTier.init(rawValue:)),
                        heatLevel: effort.heatHorizonLevel.flatMap(HeatHorizonLevel.init(rawValue:)) ?? .clear,
                        symptoms: reported
                    ) {
                        NavigationLink {
                            ScrollView {
                                HeatIllnessEducationPanel(compact: false)
                                    .padding()
                            }
                            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
                            .navigationTitle("Warning Signs")
                            .navigationBarTitleDisplayMode(.inline)
                        } label: {
                            Text("View educational warning signs")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CadenceTheme.danger)
                        }
                    }
                }
                .padding(.top, 4)
            }

            if model?.heartRate.isEmpty == false {
                heartRateChart
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hiitPlanLines: [String] {
        // Always show the planned template when present — not what was completed mid-run.
        if let template = HIITWorkoutTemplate.decode(from: session.workoutConfigJSON) {
            let lines = template.planLines()
            return lines.isEmpty ? ["No exercise list recorded."] : lines
        }
        // Format v2 (AMRAP, EMOM, ladders…); what was done is listed under RESULT.
        if let spec = WorkoutSpec.decode(from: session.workoutConfigJSON) {
            return spec.planLines()
        }
        return ["No exercise list recorded."]
    }

    /// Format v2: one line per block that was started ("AMRAP 12:00 — 6 rounds + 14 reps").
    private var hiitResultLines: [String] {
        guard let spec = WorkoutSpec.decode(from: session.workoutConfigJSON) else { return [] }
        return session.workoutResult?.summaryLines(for: spec) ?? []
    }

    /// A gold caption over plain lines — the WORKOUT and RESULT sections.
    private func hiitSection(_ caption: String, lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(caption)
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
                .tracking(0.8)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.white)
                }
            }
        }
    }

    /// Higher exertion score → more red (0…100 scale).
    private func effortScoreColor(_ score: Double) -> Color {
        let normalized = ExertionScoreCalculator.normalizeScore(score)
        let t = min(1, max(0, normalized / ExertionScoreCalculator.displayTotal))
        return Color(
            red: 0.25 + t * (0.86 - 0.25),
            green: 0.72 + t * (0.15 - 0.72),
            blue: 0.38 + t * (0.15 - 0.38)
        )
    }

    @ViewBuilder
    private var heartRateChart: some View {
        let samples = model?.heartRate ?? []
        // Theme colors are rebuilt on every read; read once, not once per point.
        let accent = CadenceTheme.tint
        let gold = CadenceTheme.gold
        if samples.count > 1 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Heart Rate")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Chart {
                    ForEach(samples) { sample in
                        LineMark(
                            x: .value("Time", sample.offsetSeconds),
                            y: .value("BPM", sample.bpm)
                        )
                        .foregroundStyle(accent)
                    }
                    ForEach(model?.intervalEvents ?? [], id: \.segmentIndex) { event in
                        RuleMark(x: .value("Phase", event.startedAtOffset))
                            .foregroundStyle(
                                event.title == "Pace" || event.title == "Run" || event.title == "At Pace"
                                    ? accent.opacity(0.7)
                                    : gold.opacity(0.55)
                            )
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    }
                }
                .frame(height: 140)
            }
            .padding(14)
            .cadenceCard()
        }
    }

    private var summaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
            statCell("Distance", RunFormatters.distance(session.distanceMeters, unit: runSettings.distanceUnit))
            statCell("Duration", RunFormatters.elapsed(session.durationSeconds))
            if let pace = session.averagePaceSecondsPerMile {
                statCell("Avg Pace", RunFormatters.pace(pace))
            }
            statCell("Mode", session.runMode.displayName)
        }
    }

    /// Cadence-owned Health snapshot — not Apple Activity rings.
    private var appleHealthRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Apple Health")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                statCell("Avg HR", analysisAverageHeartRateLabel)
                statCell("Energy", analysisEnergyLabel)
            }
            HStack(spacing: 6) {
                Image(systemName: session.savedToAppleHealth ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(session.savedToAppleHealth ? CadenceTheme.gold : CadenceTheme.mutedText)
                Text(session.savedToAppleHealth ? "Saved to Apple Health" : "Not saved to Apple Health")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(session.savedToAppleHealth ? .white : CadenceTheme.mutedText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .cadenceCard()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var analysisAverageHeartRateLabel: String {
        if let bpm = session.averageHeartRateBPM
            ?? session.effortRating?.averageHeartRateBPM
            ?? session.healthKitMetrics?.averageHeartRateBPM.map({ Int($0.rounded()) }) {
            return "\(bpm) BPM"
        }
        return "—"
    }

    private var analysisEnergyLabel: String {
        guard let kcal = session.healthKitMetrics?.activeEnergyKcal, kcal > 0 else { return "—" }
        return "\(Int(kcal.rounded())) kcal"
    }

    private func statCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(CadenceTheme.mutedText)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Scrubber

/// Scrubber position, observed only by `PaceChart` and `RunAnalysisMap`.
@MainActor
final class ScrubSelection: ObservableObject {
    /// Chart rule and readout: follows every drag event.
    @Published private(set) var index = 0
    /// Map marker: follows `index` at most 15×/s while dragging (MapKit redraws the whole 3D map on
    /// each marker move), and lands exactly where the drag ends.
    @Published private(set) var mapIndex = 0
    private var lastMapMove = Date.distantPast

    func select(_ newIndex: Int, dragEnded: Bool = false) {
        if newIndex != index { index = newIndex }
        let now = Date()
        if dragEnded || now.timeIntervalSince(lastMapMove) >= 1.0 / 15 {
            lastMapMove = now
            if newIndex != mapIndex { mapIndex = newIndex }
        }
    }

    func reset(to newIndex: Int) {
        index = newIndex
        mapIndex = newIndex
    }
}

private struct RunAnalysisMap: View {
    let model: RunAnalysisModel
    @ObservedObject var selection: ScrubSelection

    var body: some View {
        CadenceRouteMap(
            coordinates: model.mapLine,
            segments: model.segments,
            selectedCoordinate: selectedCoordinate,
            presentation: .full
        )
    }

    private var selectedCoordinate: CLLocationCoordinate2D? {
        guard !model.samples.isEmpty else { return nil }
        let index = min(max(selection.mapIndex, 0), model.samples.count - 1)
        return model.samples[index].coordinate.clCoordinate
    }
}
