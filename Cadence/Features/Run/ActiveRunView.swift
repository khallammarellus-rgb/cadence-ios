import SwiftUI
import UIKit

struct ActiveRunView: View {
    @ObservedObject var tracker: RunTracker
    /// Time / distance / pace publish on `tracker.live`; observing it here keeps the dashboard live
    /// without the rest of the app re-rendering on every tick.
    @ObservedObject private var live: RunLiveMetrics
    @EnvironmentObject private var runSettings: RunSettings
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    let onFinished: () -> Void

    init(tracker: RunTracker, onFinished: @escaping () -> Void) {
        self.tracker = tracker
        self._live = ObservedObject(wrappedValue: tracker.live)
        self.onFinished = onFinished
    }

    @State private var showEndConfirm = false
    @State private var showStepsExpanded = false
    @State private var hapticTick = 0
    @State private var showLiveActivityDisabledHint = false

    private var config: RunConfiguration {
        tracker.isActive ? tracker.activeConfiguration : runConfiguration.configuration
    }
    private let lightHaptic = UIImpactFeedbackGenerator(style: .light)
    private let mediumHaptic = UIImpactFeedbackGenerator(style: .medium)

    var body: some View {
        GeometryReader { geo in
            let flankSize: CGFloat = 42
            let hPad: CGFloat = 16
            let sealSide = min(200, max(140, geo.size.width - hPad * 2 - flankSize * 2 - 24))

            ZStack {
                // Continuous navy under status bar so icons sit on same field as dashboard
                CadenceTheme.navy.ignoresSafeArea()
                CadenceTheme.backgroundGradient.ignoresSafeArea()
                // Was on the dashboard only, which left a hard black band under it; full-screen keeps one field.
                LinearGradient(
                    colors: [CadenceTheme.navy, CadenceTheme.navy.opacity(0.85), CadenceTheme.charcoal.opacity(0.5)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .ignoresSafeArea()

                VStack(spacing: 0) {
                    if showLiveActivityDisabledHint {
                        Text("Lock Screen Live Activity is off — enable in Settings → Cadence → Live Activities, then lock the phone.")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(CadenceTheme.primaryText)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(CadenceTheme.surface.opacity(0.92))
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .padding(.horizontal, hPad)
                            .padding(.top, geo.safeAreaInsets.top + 4)
                            .transition(.opacity)
                    }

                    dashboard(
                        safeTop: showLiveActivityDisabledHint ? 4 : geo.safeAreaInsets.top,
                        sealSide: sealSide,
                        flankSize: flankSize,
                        hPad: hPad
                    )
                    // Expanded: hero shrinks so the step list owns vertical space and pushes up.
                    .layoutPriority(showStepsExpanded ? 0 : 1)
                    .frame(maxHeight: showStepsExpanded ? geo.size.height * 0.36 : .infinity)

                    if config.mode.usesIntervalSegments {
                        expandToggle
                            .padding(.top, 6)
                            .padding(.bottom, 4)

                        // Expanded list fills remaining space BELOW toggle, growing upward as hero shrinks.
                        // Collapsed: prev/current/next carousel only (metrics fully visible above).
                        if showStepsExpanded {
                            expandedStepsList
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                                .padding(.horizontal, hPad)
                                .transition(.opacity.combined(with: .move(edge: .bottom)))
                        } else {
                            modeExtrasBody
                                .padding(.horizontal, hPad)
                                .transition(.opacity)
                            Spacer(minLength: 4)
                        }
                    } else {
                        modeExtrasBody
                            .padding(.horizontal, hPad)
                        Spacer(minLength: 4)
                    }
                }
                .padding(.bottom, geo.safeAreaInsets.bottom + 10)
                .animation(.easeInOut(duration: 0.28), value: showStepsExpanded)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .statusBarHidden(false)
        .interactiveDismissDisabled(true)
        .confirmationDialog("End this run?", isPresented: $showEndConfirm, titleVisibility: .visible) {
            Button("End Run", role: .destructive) {
                mediumHaptic.impactOccurred()
                tracker.endRun()
            }
            Button("Cancel", role: .cancel) {}
        }
        .onReceive(NotificationCenter.default.publisher(for: .liveActivityRequestEnd)) { _ in
            showEndConfirm = true
        }
        .onChange(of: tracker.completedSession) { _, session in
            if session != nil { onFinished() }
        }
        // If tracker is still active, this screen must stay up (RootView re-presents on isActive).
        .onChange(of: tracker.isActive) { _, active in
            if !active, tracker.completedSession != nil {
                onFinished()
            }
        }
        .onAppear {
            lightHaptic.prepare()
            mediumHaptic.prepare()
            // ActivityKit: if system Live Activities are disabled, lock screen widget never appears.
            if !RunLiveActivityManager.shared.isSupported {
                showLiveActivityDisabledHint = true
                #if DEBUG
                print("ActiveRun: Live Activities disabled system-wide for this app")
                #endif
            } else {
                // Debounced recovery only — never race RunTracker.startAsync (that created 3 LAs).
                Task { @MainActor in
                    await recoverLiveActivityIfNeeded()
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            guard tracker.isActive else { return }
            Task { @MainActor in
                await recoverLiveActivityIfNeeded()
            }
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: hapticTick)
    }

    // MARK: - Dashboard

    private func dashboard(safeTop: CGFloat, sealSide: CGFloat, flankSize: CGFloat, hPad: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .top) {
                cornerView(topLeading)
                Spacer(minLength: 8)
                cornerView(topTrailing)
            }
            .padding(.horizontal, hPad)
            .padding(.top, safeTop + 6)
            // Expanded: fade Pace/Distance/HR so the workout list owns attention.
            .opacity(showStepsExpanded ? 0.12 : 1)
            .allowsHitTesting(!showStepsExpanded)

            Spacer(minLength: showStepsExpanded ? 2 : 6)

            VStack(spacing: 10) {
                Group {
                // Extra gap from seal; bare icons only (no ring), ~15% larger, stop scarlet.
                HStack(alignment: .center, spacing: 36) {
                    bareIconControl(
                        systemName: tracker.isPaused ? "play.fill" : "pause.fill",
                        label: tracker.isPaused ? "Resume" : "Pause",
                        size: flankSize * 1.2,
                        color: CadenceTheme.gold
                    ) {
                        mediumHaptic.impactOccurred()
                        hapticTick &+= 1
                        if tracker.isPaused { tracker.resume() } else { tracker.pause() }
                    }

                    ActiveRunSealView(
                        mode: config.mode,
                        featuredTitle: sealContent.title,
                        featuredValue: sealContent.value,
                        featuredUnit: sealContent.unit,
                        diameter: showStepsExpanded ? sealSide * 0.82 : sealSide,
                        onTap: {
                            lightHaptic.impactOccurred()
                            hapticTick &+= 1
                            sealContent.onTap?()
                        }
                    )

                    if tracker.isPaused {
                        bareIconControl(
                            systemName: "stop.fill",
                            label: "End",
                            size: flankSize * 1.2,
                            // Always alert red — never branch fill (SF dark blue matched background).
                            color: CadenceTheme.danger
                        ) {
                            mediumHaptic.impactOccurred()
                            hapticTick &+= 1
                            showEndConfirm = true
                        }
                    } else {
                        Color.clear.frame(width: flankSize * 1.2, height: flankSize * 1.2)
                    }
                }
                .padding(.horizontal, max(4, hPad - 8))

                // Always laid out (hidden when running) so pausing never shifts the seal.
                Text(tracker.isPaused ? tracker.statusLabel.uppercased() : "PAUSED")
                    .font(.caption.weight(.bold))
                    .tracking(1.5)
                    .foregroundStyle(CadenceTheme.gold)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .opacity(tracker.isPaused ? 1 : 0)
                    .accessibilityHidden(!tracker.isPaused)

                // 7-segment stopwatch: `00 : 00 : 00`, continuous roll, no glow.
                LiveDigitalStopwatch(
                    isActive: tracker.isActive,
                    isPaused: tracker.isPaused,
                    startDate: tracker.workoutStartDate,
                    pausedAccumulated: tracker.totalPausedAccumulated,
                    pauseBeganAt: tracker.currentPauseBeganAt,
                    size: showStepsExpanded ? 28 : 34,
                    // Whole seconds only: centiseconds are unreadable mid-stride and force ~33fps redraws.
                    showsCentiseconds: false,
                    color: .white,
                    colonPadding: 6
                )
                }
                .opacity(showStepsExpanded ? 0.12 : 1)
                .allowsHitTesting(!showStepsExpanded)
            }

            Spacer(minLength: showStepsExpanded ? 2 : 6)

            HStack(alignment: .bottom) {
                cornerView(bottomLeading)
                Spacer(minLength: 8)
                cornerView(bottomTrailing)
            }
            .padding(.horizontal, hPad)
            .padding(.bottom, 4)
            .opacity(showStepsExpanded ? 0.12 : 1)
            .allowsHitTesting(!showStepsExpanded)
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.2), value: tracker.isPaused)
    }

    private var expandToggle: some View {
        Button {
            lightHaptic.impactOccurred()
            hapticTick &+= 1
            // Explicit set (not toggle) so label and layout never desync.
            withAnimation(.easeInOut(duration: 0.28)) {
                showStepsExpanded = !showStepsExpanded
            }
        } label: {
            HStack(spacing: 6) {
                Text(expandLabel)
                    .font(.caption.weight(.semibold))
                // Expand = chevron.up (list grows up); Collapse = chevron.down (list goes down).
                Image(systemName: showStepsExpanded ? "chevron.down" : "chevron.up")
                    .font(.caption2.weight(.bold))
            }
            .foregroundStyle(CadenceTheme.gold)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(CadenceTheme.gold.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expandLabel)
        .accessibilityValue(showStepsExpanded ? "Expanded" : "Collapsed")
    }

    private var expandLabel: String {
        if showStepsExpanded {
            return "Collapse"
        }
        return config.mode == .fartlek ? "Expand Intervals" : "Expand Workout"
    }

    @ViewBuilder
    private var modeExtrasBody: some View {
        VStack(spacing: 8) {
            switch config.mode {
            case .distance:
                if let target = config.targetDistanceMeters, target > 0 {
                    Text("Remaining \(formatDistance(max(0, target - tracker.distanceMeters)))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CadenceTheme.tint)
                }
            case .time:
                if let remaining = tracker.countdownRemaining {
                    Text("Remaining \(tracker.formatElapsed(remaining))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CadenceTheme.tint)
                }
            case .lap:
                lapList
            case .hiit, .fartlek:
                if let step = tracker.workoutStep {
                    WorkoutStepPanel(state: step, now: tracker.elapsedSeconds, isPaused: tracker.isPaused) { action in
                        tracker.performWorkoutAction(action)
                    }
                } else {
                    IntervalCarouselView(
                        segments: tracker.hiitSegmentsForDisplay,
                        currentIndex: tracker.hiitSegmentIndex,
                        isCompleted: { tracker.isHIITSegmentCompleted($0) }
                    )
                }
            }
        }
        .padding(.top, 4)
    }

    private var expandedStepsList: some View {
        ScrollView {
            VStack(spacing: 8) {
                if tracker.workoutStep != nil {
                    WorkoutPlanList(lines: tracker.workoutPlanLines)
                }
                ForEach(Array(legacyStepRows.enumerated()), id: \.element.id) { index, segment in
                    HIITWorkoutStepRow(
                        segment: segment,
                        isCurrent: index == tracker.hiitSegmentIndex,
                        isCompleted: tracker.isHIITSegmentCompleted(segment),
                        onComplete: {
                            mediumHaptic.impactOccurred()
                            hapticTick &+= 1
                            tracker.completeCurrentHIITStep()
                        }
                    )
                }
            }
        }
    }

    /// Segment-engine rows; a format-v2 workout shows its outline instead.
    private var legacyStepRows: [HIITSegment] {
        tracker.workoutStep == nil ? tracker.hiitSegmentsForDisplay : []
    }

    private func cornerView(_ item: CornerItem) -> some View {
        CornerMonitor(
            title: item.title,
            value: item.value,
            unit: item.unit,
            icon: item.icon,
            tint: item.tint
        )
        .cadenceCard()
    }

    /// Icon-only control (no circle/border) — HIG min ~44pt hit target via frame.
    private func bareIconControl(
        systemName: String,
        label: String,
        size: CGFloat,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size * 0.48, weight: .bold))
                .foregroundStyle(color)
                .frame(width: max(44, size), height: max(44, size))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var lapList: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(tracker.lapSplits.reversed().enumerated()), id: \.element.lapNumber) { _, lap in
                let prev = tracker.lapSplits.first(where: { $0.lapNumber == lap.lapNumber - 1 })
                let color = lapSplitColor(current: lap.durationSeconds, previous: prev?.durationSeconds)
                HStack {
                    Text("Lap \(lap.lapNumber)")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(tracker.formatElapsedLap(lap.durationSeconds))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                    Text(formatDistance(lap.distanceMeters))
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
                .foregroundStyle(color)
            }
        }
        .frame(maxHeight: 140)
    }

    private func lapSplitColor(current: TimeInterval, previous: TimeInterval?) -> Color {
        guard let previous else { return .white }
        let delta = current - previous
        if abs(delta) < 0.01 { return .white }
        return delta < 0 ? CadenceTheme.success : CadenceTheme.danger
    }



    // MARK: - Default seals per mode

    private var sealContent: (title: String, value: String, unit: String, onTap: (() -> Void)?) {
        switch config.mode {
        case .distance:
            // Default: distance so far; tap cycles metrics
            if tracker.featuredStatIndex == 0 {
                return ("DISTANCE", distanceValue, distanceUnit, { tracker.cycleFeaturedStat() })
            }
            let focused = cycledStats[tracker.featuredStatIndex % cycledStats.count]
            return (focused.title, focused.value, focused.unit, { tracker.cycleFeaturedStat() })

        case .time:
            // Default: pace
            if tracker.featuredStatIndex == 0 {
                return ("PACE", paceValue, paceUnit, { tracker.cycleFeaturedStat() })
            }
            let focused = cycledStats[tracker.featuredStatIndex % cycledStats.count]
            return (focused.title, focused.value, focused.unit, { tracker.cycleFeaturedStat() })

        case .lap:
            return ("LAP", "\(tracker.lapCount)", "", { tracker.markManualLap() })

        case .hiit:
            if let step = tracker.workoutStep {
                return (step.caption, step.counter, step.title, { tracker.completeCurrentHIITStep() })
            }
            let title = tracker.currentHIITSegment?.title ?? ""
            return (
                "ROUND",
                "\(tracker.hiitRound)",
                title,
                { tracker.completeCurrentHIITStep() }
            )

        case .fartlek:
            return ("PACE", paceValue, paceUnit, { tracker.completeCurrentHIITStep() })
        }
    }

    private var cycledStats: [CornerItem] {
        [
            CornerItem(title: "Distance", value: distanceValue, unit: distanceUnit, icon: "figure.run", tint: CadenceTheme.gold),
            CornerItem(title: "Pace", value: paceValue, unit: paceUnit, icon: "speedometer", tint: CadenceTheme.gold),
            CornerItem(title: "Heart Rate", value: tracker.heartRateDisplay, unit: tracker.heartRateDisplay == "—" ? "" : "BPM", icon: "heart.fill", tint: CadenceTheme.tint),
            CornerItem(title: "Time", value: tracker.formatElapsed(tracker.elapsedSeconds), unit: "", icon: "timer", tint: CadenceTheme.gold)
        ]
    }

    private var topLeading: CornerItem {
        CornerItem(title: "Heart Rate", value: tracker.heartRateDisplay, unit: tracker.heartRateDisplay == "—" ? "" : "BPM", icon: "heart.fill", tint: CadenceTheme.tint)
    }

    private var topTrailing: CornerItem {
        switch config.mode {
        case .lap:
            return CornerItem(title: "Target", value: "\(config.targetLaps ?? 0)", unit: "laps", icon: "arrow.triangle.2.circlepath", tint: CadenceTheme.gold)
        case .hiit:
            if let step = tracker.workoutStep {
                return workoutCorner(step)
            }
            return CornerItem(title: "Step", value: tracker.intervalProgressLabel, unit: "", icon: "bolt.heart.fill", tint: CadenceTheme.tint)
        case .fartlek:
            return CornerItem(title: tracker.currentHIITSegment?.title ?? "Phase", value: tracker.intervalProgressLabel, unit: "", icon: "waveform.path", tint: CadenceTheme.gold)
        case .time:
            return CornerItem(title: "Left", value: tracker.countdownRemaining.map { tracker.formatElapsed($0) } ?? "—", unit: "", icon: "timer", tint: CadenceTheme.gold)
        case .distance:
            return CornerItem(title: "Pace", value: paceValue, unit: paceUnit, icon: "speedometer", tint: CadenceTheme.gold)
        }
    }

    /// Format-v2 block clock: time left (AMRAP, EMOM interval), time so far (for time), else the set or step count.
    private func workoutCorner(_ step: WorkoutStepState) -> CornerItem {
        let clock = step.blockClock(at: tracker.elapsedSeconds)
        let title = step.blockEndsAt != nil ? "Left" : (step.countUpFrom != nil ? "Time" : step.caption.capitalized)
        return CornerItem(title: title, value: clock ?? step.counter, unit: "", icon: "bolt.heart.fill", tint: CadenceTheme.tint)
    }

    /// Average pace, not a second copy of live pace (top-trailing / seal already show that).
    private var bottomLeading: CornerItem {
        CornerItem(title: "Avg Pace", value: averagePaceValue, unit: paceUnit, icon: "gauge.with.dots.needle.33percent", tint: CadenceTheme.gold)
    }

    /// Distance mode already features distance in the seal, so show step cadence instead.
    private var bottomTrailing: CornerItem {
        if config.mode == .distance, tracker.featuredStatIndex == 0 {
            let spm = tracker.liveStepsPerMinute.map { String(format: "%.0f", $0) } ?? "—"
            return CornerItem(title: "Cadence", value: spm, unit: spm == "—" ? "" : "spm", icon: "shoeprints.fill", tint: CadenceTheme.gold)
        }
        return CornerItem(title: "Distance", value: distanceValue, unit: distanceUnit, icon: "figure.run", tint: CadenceTheme.gold)
    }

    private var paceValue: String {
        formatPace(tracker.currentPaceSecondsPerMile)
    }

    private var averagePaceValue: String {
        guard tracker.distanceMeters > 10, tracker.elapsedSeconds > 0 else { return "—" }
        return formatPace(tracker.elapsedSeconds / (tracker.distanceMeters / 1609.34))
    }

    /// Tracker pace is per mile; convert for km so the value matches the "/km" label.
    private func formatPace(_ secondsPerMile: TimeInterval?) -> String {
        guard let perMile = secondsPerMile, perMile.isFinite, perMile > 0 else { return "—" }
        let pace = runSettings.distanceUnit == .miles ? perMile : perMile / 1.609344
        let total = Int(pace.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var paceUnit: String {
        "/\(runSettings.distanceUnit == .miles ? "mi" : "km")"
    }

    private var distanceValue: String {
        formatDistanceValue(tracker.distanceMeters)
    }

    private var distanceUnit: String {
        runSettings.distanceUnit.shortLabel
    }

    private func formatDistanceValue(_ meters: Double) -> String {
        switch runSettings.distanceUnit {
        case .miles: return String(format: "%.2f", meters / 1609.34)
        case .kilometers: return String(format: "%.2f", meters / 1000)
        }
    }

    private func formatDistance(_ meters: Double) -> String {
        RunFormatters.distance(meters, unit: runSettings.distanceUnit)
    }

    /// Wait for an in-flight start before deciding to recover — prevents triple LA request race.
    @MainActor
    private func recoverLiveActivityIfNeeded() async {
        guard tracker.isActive else { return }
        if RunLiveActivityManager.shared.isStarting {
            // Coalesce: await whatever start is already running.
            await RunLiveActivityManager.shared.startAsync(
                runModeName: tracker.workoutDisplayTitle,
                runModeRaw: tracker.activeConfiguration.mode.rawValue
            )
            tracker.pushLiveActivity(force: true)
            return
        }
        if RunLiveActivityManager.shared.hasActiveActivity {
            tracker.pushLiveActivity(force: true)
            return
        }
        // Brief settle so RunTracker.startAsync can finish first.
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard tracker.isActive else { return }
        if RunLiveActivityManager.shared.hasActiveActivity {
            tracker.pushLiveActivity(force: true)
            return
        }
        #if DEBUG
        print("ActiveRun: no Live Activity after settle — single recovery start")
        #endif
        await RunLiveActivityManager.shared.startAsync(
            runModeName: tracker.workoutDisplayTitle,
            runModeRaw: tracker.activeConfiguration.mode.rawValue
        )
        tracker.pushLiveActivity(force: true)
        if !RunLiveActivityManager.shared.hasActiveActivity, !RunLiveActivityManager.shared.isSupported {
            showLiveActivityDisabledHint = true
        }
    }
}

// MARK: - Supporting

private struct CornerItem {
    let title: String
    let value: String
    let unit: String
    let icon: String
    let tint: Color
}

private struct CornerMonitor: View {
    let title: String
    let value: String
    let unit: String
    let icon: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.caption2)
                    .foregroundStyle(tint)
                Text(title.uppercased())
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(CadenceTheme.mutedText)
                    .tracking(0.8)
                    .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value)
                    .font(.title2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.55)
                if !unit.isEmpty {
                    Text(unit)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(CadenceTheme.dressGold)
                        .lineLimit(1)
                }
            }
        }
        .frame(minWidth: 72, alignment: .leading)
    }
}

private struct IntervalCarouselView: View {
    let segments: [HIITSegment]
    let currentIndex: Int
    let isCompleted: (HIITSegment) -> Bool

    var body: some View {
        VStack(spacing: 6) {
            if currentIndex > 0 {
                row(segments[currentIndex - 1], style: .previous)
            }
            if currentIndex < segments.count {
                row(segments[currentIndex], style: .current)
            }
            if currentIndex + 1 < segments.count {
                row(segments[currentIndex + 1], style: .next)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: currentIndex)
    }

    private enum Style { case previous, current, next }

    private func row(_ segment: HIITSegment, style: Style) -> some View {
        let opacity: Double = style == .current ? 1 : 0.45
        return HStack {
            Text(segment.title)
                .font(style == .current ? .subheadline.weight(.bold) : .caption.weight(.semibold))
            Spacer()
            Text(detail(segment))
                .font(.caption.monospacedDigit())
                .foregroundStyle(CadenceTheme.mutedText)
            if isCompleted(segment) {
                Image(systemName: "checkmark")
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.gold)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, style == .current ? 10 : 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(style == .current ? 0.12 : 0.05))
        )
        .opacity(opacity)
        .allowsHitTesting(false)
    }

    private func detail(_ segment: HIITSegment) -> String {
        switch segment.kind {
        case .interval:
            let m = Int(segment.durationSeconds) / 60
            let s = Int(segment.durationSeconds) % 60
            return String(format: "%d:%02d", m, s)
        case .reps:
            return "\(segment.repCount) reps"
        }
    }
}

private struct HIITWorkoutStepRow: View {
    let segment: HIITSegment
    let isCurrent: Bool
    let isCompleted: Bool
    let onComplete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(segment.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isCompleted ? CadenceTheme.mutedText : .white)
                Text(detailLabel)
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            Spacer()
            if isCurrent && !isCompleted {
                Button("Done", action: onComplete)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(CadenceTheme.onPrimaryActionText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(CadenceTheme.scarlet)
                    .clipShape(Capsule())
            } else if isCompleted {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(CadenceTheme.gold.opacity(0.7))
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(isCurrent ? 0.1 : 0.05))
        )
        .opacity(isCompleted ? 0.55 : 1)
    }

    private var detailLabel: String {
        switch segment.kind {
        case .interval:
            let minutes = Int(segment.durationSeconds) / 60
            let seconds = Int(segment.durationSeconds) % 60
            return String(format: "%d:%02d", minutes, seconds)
        case .reps:
            return "\(segment.repCount) reps"
        }
    }
}
