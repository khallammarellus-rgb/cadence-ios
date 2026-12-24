import SwiftData
import SwiftUI

struct ConfigureRunMenuView: View {
    @EnvironmentObject private var runSettings: RunSettings
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @Environment(\.modelContext) private var modelContext
    @Query private var profiles: [UserProfile]
    @Binding var configuration: RunConfiguration
    let onDismiss: () -> Void

    @State private var distanceText = "3"
    @State private var durationHours = 0
    @State private var durationMinutes = 30
    @State private var hiitRoundsText = "8"
    @State private var hiitCapMinutesText = "12"
    @State private var hiitEverySecondsText = "60"
    @State private var targetLapsText = "5"
    @State private var fartlekIntervalsText = "3"
    @State private var fartlekPaceMinutes = 2
    @State private var fartlekPaceSeconds = 0
    @State private var fartlekRecoveryMinutes = 1
    @State private var fartlekRecoverySeconds = 30
    @State private var fartlekWarmUpEnabled = false
    @State private var fartlekWarmUpMinutes = 3
    @State private var fartlekWarmUpSeconds = 0
    @State private var fartlekCoolDownEnabled = false
    @State private var fartlekCoolDownMinutes = 3
    @State private var fartlekCoolDownSeconds = 0
    @State private var paceMinutes = 8
    @State private var paceSeconds = 0
    @State private var keyboardVisible = false
    /// The pager ignores the keyboard safe area, so the card sizes itself above the keys.
    @State private var keyboardHeight: CGFloat = 0
    @State private var showRoutePlanner = false
    @State private var showSavedWorkouts = false
    @State private var hiitLibraryMessage: String?
    /// When true, Begin uses open-ended Quick Run and mode fields are locked.
    @AppStorage("quickRunEnabled") private var quickRunEnabled = true

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                if !keyboardVisible {
                    Spacer(minLength: 0)
                }

                ScrollViewReader { proxy in
                    ScrollView {
                        menuContent
                            .padding(CadenceTheme.cardPadding + 8)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .environment(\.numericFieldFocusAction) { anchor in
                        // Wait for the card to shrink above the keys, then bring the field into view.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                            withAnimation(.easeOut(duration: 0.25)) {
                                proxy.scrollTo(anchor, anchor: .center)
                            }
                        }
                    }
                }
                .frame(maxHeight: keyboardVisible
                       ? max(200, geo.size.height - keyboardHeight - geo.safeAreaInsets.top - 20)
                       : geo.size.height * 0.72)
                .background(menuBackground)
                .padding(.horizontal, 16)
                .padding(.top, keyboardVisible ? geo.safeAreaInsets.top + 8 : 0)
                .padding(.bottom, keyboardVisible ? 8 : 24)
            }
        }
        .onAppear {
            configuration.gpsEnabled = runSettings.gpsEnabled
            loadFromConfiguration()
        }
        .onChange(of: configuration.treadmillMode) { _, isTreadmill in
            if isTreadmill {
                configuration.lapDetection = .manualButton
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
            withAnimation(.easeOut(duration: 0.25)) {
                keyboardHeight = frame?.height ?? 336
                keyboardVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.25)) { keyboardVisible = false }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    UIApplication.shared.dismissKeyboard()
                }
            }
        }
        .fullScreenCover(isPresented: $showRoutePlanner) {
            RoutePlannerView()
                .cadenceFullScreenScheme()
        }
        .sheet(isPresented: $showSavedWorkouts, onDismiss: {
            loadFromConfiguration()
            configuration = runConfiguration.configuration
            hiitRoundsText = String(configuration.hiitRounds ?? 8)
        }) {
            SavedWorkoutsListView()
                .environmentObject(runConfiguration)
        }
    }

    private var menuContent: some View {
        VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing) {
            header
            Button {
                showRoutePlanner = true
            } label: {
                Label("Plan route", systemImage: "map")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            .accessibilityLabel("Plan a walking route")
            quickRunToggle
            countdownSection
            modeHeaderRow
            modeTabBar
            modeInputs
                .disabled(quickRunEnabled)
                .opacity(quickRunEnabled ? 0.4 : 1)
            if showsPaceTarget, !quickRunEnabled {
                paceTargetSection
            }
            if !quickRunEnabled {
                workoutSummary
            }
            applyButton
        }
    }

    private var showsPaceTarget: Bool {
        switch configuration.mode {
        case .distance, .time, .lap: return true
        case .hiit, .fartlek: return false
        }
    }

    private var menuBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(CadenceTheme.charcoal.opacity(0.96))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(CadenceTheme.scarlet.opacity(0.35), lineWidth: 1)
            )
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Set Workout")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
            }
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .background(alignment: .trailing) {
            Image(ServiceBranch.marineCorps.markImageName)
                .resizable()
                .scaledToFit()
                .frame(width: 72, height: 72)
                .opacity(0.07)
                .offset(x: -28, y: 4)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var quickRunToggle: some View {
        Toggle(isOn: $quickRunEnabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Quick Run")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.white)
                if !quickRunEnabled {
                }
            }
        }
        .tint(CadenceTheme.tint)
    }

    private var countdownSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            CadenceTheme.sectionLabel("Countdown")
            Picker("Countdown", selection: $configuration.workoutCountdown) {
                ForEach(WorkoutCountdown.allCases) { option in
                    Text(option.rawValue == 0 ? "Off" : "\(option.rawValue)").tag(option)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 100)
            .clipped()
        }
    }

    private var modeHeaderRow: some View {
        HStack {
            CadenceTheme.sectionLabel("Workout Type")
            Spacer()
            Toggle(isOn: $configuration.treadmillMode) {
                Text("Treadmill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.gold)
            }
            .toggleStyle(.switch)
            .tint(CadenceTheme.tint)
            .disabled(quickRunEnabled)
        }
    }

    /// Horizontal tabs for Distance / Time / Lap / HIIT / Fartlek (not used when Quick Run is on).
    private var modeTabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(RunMode.allCases) { mode in
                    Button {
                        guard !quickRunEnabled else { return }
                        configuration.prepareForMode(mode)
                        if mode == .lap && !configuration.usesGPSTracking {
                            configuration.lapDetection = .manualButton
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: mode.systemImage)
                            Text(shortModeName(mode))
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundStyle(configuration.mode == mode && !quickRunEnabled ? CadenceTheme.onPrimaryActionText : CadenceTheme.mutedText)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            Capsule()
                                .fill(configuration.mode == mode && !quickRunEnabled
                                      ? CadenceTheme.scarlet.opacity(0.85)
                                      : Color.white.opacity(0.08))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(quickRunEnabled)
                }
            }
            .padding(.vertical, 2)
        }
        .opacity(quickRunEnabled ? 0.45 : 1)
    }

    private func shortModeName(_ mode: RunMode) -> String {
        switch mode {
        case .distance: return "Distance"
        case .time: return "Time"
        case .lap: return "Lap"
        case .hiit: return "HIIT"
        case .fartlek: return "Fartlek"
        }
    }

    @ViewBuilder
    private var modeInputs: some View {
        let unit = runSettings.distanceUnit.shortLabel
        switch configuration.mode {
        case .distance:
            distanceInputs(unit: unit)
        case .time:
            timePickerSection
        case .lap:
            lapInputs
        case .hiit:
            hiitLibrarySection
            if let spec = configuration.workoutSpec {
                LoadedWorkoutCard(spec: spec) {
                    configuration.workoutSpec = nil
                }
            } else {
                HIITFormatSection(
                    format: $configuration.hiitFormat,
                    capMinutesText: $hiitCapMinutesText,
                    everySecondsText: $hiitEverySecondsText
                )
                HIITSegmentEditor(
                    segments: $configuration.hiitSegments,
                    roundsText: $hiitRoundsText,
                    showsRounds: configuration.hiitFormat != .amrap
                )
                Toggle("Auto Rest", isOn: $configuration.hiitAutoRestAfterRounds)
                    .tint(CadenceTheme.tint)
                    .foregroundStyle(.white)
            }
            Button {
                configuration.resetHIITToDefault()
                hiitRoundsText = "8"
            } label: {
                Text("Reset to Run / Rest")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
        case .fartlek:
            fartlekInputs
        }
    }

    private func distanceInputs(unit: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CadenceTheme.sectionLabel("Target Distance")
            HStack(spacing: 8) {
                CadenceChip(title: "3 mi", isSelected: isDistancePreset(miles: 3)) {
                    applyDistancePreset(meters: 3 * 1609.34)
                }
                CadenceChip(title: "5K", isSelected: isDistancePreset(meters: 5000)) {
                    applyDistancePreset(meters: 5000)
                }
                CadenceChip(title: "10K", isSelected: isDistancePreset(meters: 10000)) {
                    applyDistancePreset(meters: 10000)
                }
            }
            NumericField(label: "Custom", unit: unit, text: $distanceText, allowsDecimal: true)
        }
    }

    private var fartlekInputs: some View {
        let intervals = max(1, Int(fartlekIntervalsText) ?? 3)
        let recoveryCount = RunConfiguration.fartlekRecoveryCount(atPaceIntervals: intervals)
        let warmUpSec = fartlekWarmUpEnabled
            ? TimeInterval(fartlekWarmUpMinutes * 60 + fartlekWarmUpSeconds) : 0
        let coolDownSec = fartlekCoolDownEnabled
            ? TimeInterval(fartlekCoolDownMinutes * 60 + fartlekCoolDownSeconds) : 0
        let totalSeconds = RunConfiguration.fartlekTotalDuration(
            atPaceCount: intervals,
            atPaceDuration: TimeInterval(fartlekPaceMinutes * 60 + fartlekPaceSeconds),
            recoveryDuration: TimeInterval(fartlekRecoveryMinutes * 60 + fartlekRecoverySeconds),
            warmUpDuration: warmUpSec,
            coolDownDuration: coolDownSec
        )
        var structureParts: [String] = []
        if fartlekWarmUpEnabled { structureParts.append("Warm Up") }
        structureParts.append("\(intervals) pace")
        if recoveryCount > 0 { structureParts.append("\(recoveryCount) recovery") }
        if fartlekCoolDownEnabled { structureParts.append("Cool Down") }

        return VStack(alignment: .leading, spacing: 14) {
            Toggle("Warm Up", isOn: $fartlekWarmUpEnabled)
                .tint(CadenceTheme.tint)
            if fartlekWarmUpEnabled {
                Text("Warm Up Duration")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
                DurationWheelPicker(durationSeconds: Binding(
                    get: { TimeInterval(fartlekWarmUpMinutes * 60 + fartlekWarmUpSeconds) },
                    set: { value in
                        fartlekWarmUpMinutes = Int(value) / 60
                        fartlekWarmUpSeconds = Int(value) % 60
                    }
                ))
            }

            Text("Pace Intervals")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CadenceTheme.tint)

            NumericField(label: "Intervals at pace", unit: "intervals", text: $fartlekIntervalsText, allowsDecimal: false)

            Text("Pace Interval")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CadenceTheme.mutedText)
            DurationWheelPicker(durationSeconds: Binding(
                get: { TimeInterval(fartlekPaceMinutes * 60 + fartlekPaceSeconds) },
                set: { value in
                    fartlekPaceMinutes = Int(value) / 60
                    fartlekPaceSeconds = Int(value) % 60
                }
            ))

            Text("Recovery Interval")
                .font(.caption.weight(.semibold))
                .foregroundStyle(CadenceTheme.mutedText)
            DurationWheelPicker(durationSeconds: Binding(
                get: { TimeInterval(fartlekRecoveryMinutes * 60 + fartlekRecoverySeconds) },
                set: { value in
                    fartlekRecoveryMinutes = Int(value) / 60
                    fartlekRecoverySeconds = Int(value) % 60
                }
            ))

            Toggle("Cool Down", isOn: $fartlekCoolDownEnabled)
                .tint(CadenceTheme.tint)
            if fartlekCoolDownEnabled {
                Text("Cool Down Duration")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
                DurationWheelPicker(durationSeconds: Binding(
                    get: { TimeInterval(fartlekCoolDownMinutes * 60 + fartlekCoolDownSeconds) },
                    set: { value in
                        fartlekCoolDownMinutes = Int(value) / 60
                        fartlekCoolDownSeconds = Int(value) % 60
                    }
                ))
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Workout Structure")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
                Text(structureParts.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.primaryText)
                Text("Total time: \(RunFormatters.elapsed(totalSeconds))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.tint)
            }
            .padding(12)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
        }
    }

    private var timePickerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            CadenceTheme.sectionLabel("Target Duration")
            HStack(spacing: 8) {
                CadenceChip(title: "20 min", isSelected: durationHours == 0 && durationMinutes == 20) {
                    durationHours = 0
                    durationMinutes = 20
                }
                CadenceChip(title: "30 min", isSelected: durationHours == 0 && durationMinutes == 30) {
                    durationHours = 0
                    durationMinutes = 30
                }
                CadenceChip(title: "45 min", isSelected: durationHours == 0 && durationMinutes == 45) {
                    durationHours = 0
                    durationMinutes = 45
                }
            }
            HStack(spacing: 0) {
                Picker("Hours", selection: $durationHours) {
                    ForEach(0..<24, id: \.self) { hour in
                        Text("\(hour) hr").tag(hour)
                    }
                }
                .pickerStyle(.wheel)
                .frame(maxWidth: .infinity)

                Picker("Minutes", selection: $durationMinutes) {
                    ForEach(0..<60, id: \.self) { minute in
                        Text("\(minute) min").tag(minute)
                    }
                }
                .pickerStyle(.wheel)
                .frame(maxWidth: .infinity)
            }
            .frame(height: 140)
            .clipped()
        }
    }

    private var lapInputs: some View {
        VStack(alignment: .leading, spacing: 12) {
            CadenceTheme.sectionLabel("Lap Detection")
            Picker("Lap Detection", selection: $configuration.lapDetection) {
                ForEach(LapDetection.allCases) { detection in
                    Text(detection.displayName).tag(detection)
                }
            }
            .pickerStyle(.segmented)
            .disabled(!configuration.usesGPSTracking)

            NumericField(label: "Target Laps", unit: "laps", text: $targetLapsText, allowsDecimal: false)
        }
    }

    private var paceTargetSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: $configuration.paceTargetEnabled) {
                Text("Pace Target")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.gold)
            }
            .tint(CadenceTheme.tint)

            if configuration.paceTargetEnabled {
                Picker("Unit", selection: Binding(
                    get: { configuration.paceTargetUnit ?? .perMile },
                    set: { configuration.paceTargetUnit = $0 }
                )) {
                    ForEach(PaceTargetUnit.allCases) { unit in
                        Text(unit.displayName).tag(unit)
                    }
                }
                .pickerStyle(.segmented)

                Text("Target pace")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
                DurationWheelPicker(durationSeconds: Binding(
                    get: { TimeInterval(paceMinutes * 60 + paceSeconds) },
                    set: { value in
                        paceMinutes = Int(value) / 60
                        paceSeconds = Int(value) % 60
                    }
                ))
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
    }

    private var workoutSummary: some View {
        VStack(alignment: .leading, spacing: 6) {
            CadenceTheme.sectionLabel("Workout Summary")
            Text(summaryText)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
                .fill(CadenceTheme.scarlet.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
                        .stroke(CadenceTheme.scarlet.opacity(0.25), lineWidth: 1)
                )
        )
    }

    private var summaryText: String {
        var parts: [String] = [configuration.mode.displayName]

        switch configuration.mode {
        case .distance:
            if let meters = parsedDistanceMeters {
                parts.append(RunFormatters.distance(meters, unit: runSettings.distanceUnit))
            }
        case .time:
            let total = TimeInterval(durationHours * 3600 + durationMinutes * 60)
            if total > 0 { parts.append(RunFormatters.elapsed(total)) }
        case .lap:
            parts.append("\(Int(targetLapsText) ?? 5) laps")
            parts.append(configuration.lapDetection.displayName)
        case .hiit:
            parts.append(contentsOf: hiitSummaryParts)
        case .fartlek:
            let n = max(1, Int(fartlekIntervalsText) ?? 3)
            parts.append("\(n) at-pace")
            let total = RunConfiguration.fartlekTotalDuration(
                atPaceCount: n,
                atPaceDuration: TimeInterval(fartlekPaceMinutes * 60 + fartlekPaceSeconds),
                recoveryDuration: TimeInterval(fartlekRecoveryMinutes * 60 + fartlekRecoverySeconds),
                warmUpDuration: fartlekWarmUpEnabled
                    ? TimeInterval(fartlekWarmUpMinutes * 60 + fartlekWarmUpSeconds) : 0,
                coolDownDuration: fartlekCoolDownEnabled
                    ? TimeInterval(fartlekCoolDownMinutes * 60 + fartlekCoolDownSeconds) : 0
            )
            parts.append(RunFormatters.elapsed(total))
        }

        if configuration.workoutCountdown != .none {
            parts.append("\(configuration.workoutCountdown.rawValue)s countdown")
        }
        if configuration.treadmillMode {
            parts.append("Treadmill")
        } else if configuration.usesGPSTracking {
            parts.append("GPS on")
        } else {
            parts.append("GPS off")
        }
        if showsPaceTarget, configuration.paceTargetEnabled {
            parts.append(String(format: "Pace %d:%02d", paceMinutes, paceSeconds))
        }
        return parts.joined(separator: " · ")
    }

    private var hiitSummaryParts: [String] {
        if let spec = configuration.workoutSpec {
            return [spec.headline]
        }
        let rounds = Int(hiitRoundsText) ?? 8
        let steps = "\(configuration.hiitSegments.count) steps"
        switch configuration.hiitFormat {
        case .rounds: return ["\(rounds) rounds", steps]
        case .amrap: return ["AMRAP \(hiitCapMinutesText) min", steps]
        case .emom: return ["EMOM \(rounds) × \(hiitEverySecondsText) s", steps]
        case .forTime: return ["For time · \(rounds) rounds", steps]
        }
    }

    private var hiitLibrarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            CadenceTheme.sectionLabel("Workouts")
            Text("Your saves stay on this iPhone.")
                .font(.caption2)
                .foregroundStyle(CadenceTheme.mutedText)

            ForEach(ExampleWorkoutCatalog.workouts) { example in
                Button {
                    apply(example.spec)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(example.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(CadenceTheme.primaryText)
                            Text("Example · \(example.summary)")
                                .font(.caption2)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Example workout \(example.title)")
            }

            WorkoutBuilderButton(onUse: apply)

            Button {
                showSavedWorkouts = true
            } label: {
                Text("Saved Workouts")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            .accessibilityLabel("Open saved workouts")

            Button {
                saveCurrentHIIT()
            } label: {
                Text("Save current HIIT")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            .accessibilityLabel("Save current HIIT workout")

            if let hiitLibraryMessage {
                Text(hiitLibraryMessage)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
    }

    /// An example or a built workout into Set Workout.
    private func apply(_ spec: WorkoutSpec) {
        quickRunEnabled = false
        configuration.load(spec)
        loadFromConfiguration()
        hiitLibraryMessage = "Loaded \(spec.title)."
    }

    private func saveCurrentHIIT() {
        applyHIITInputs()
        guard let payload = configuration.savedHIITPayload() else {
            hiitLibraryMessage = "Could not save this plan."
            return
        }
        let author = profiles.first(where: { !$0.isDemoPersona }).map {
            $0.username.isEmpty ? $0.name : $0.username
        } ?? "You"
        modelContext.insert(
            SavedWorkout(
                title: payload.title,
                authorDisplayName: author,
                mode: .hiit,
                configJSON: payload.json
            )
        )
        try? modelContext.save()
        hiitLibraryMessage = "Saved on this iPhone."
    }

    /// HIIT text fields → configuration (Apply and Save both need it).
    private func applyHIITInputs() {
        configuration.hiitRounds = Int(hiitRoundsText) ?? configuration.hiitRounds ?? 8
        configuration.hiitCapSeconds = max(1, Int(hiitCapMinutesText) ?? 12) * 60
        configuration.hiitEverySeconds = max(10, Int(hiitEverySecondsText) ?? 60)
    }

    private var applyButton: some View {
        Button("Apply") {
            applyInputs()
            onDismiss()
        }
        .buttonStyle(CadencePrimaryButtonStyle())
        .frame(maxWidth: .infinity)
    }

    // MARK: - Helpers

    private var parsedDistanceMeters: Double? {
        guard let value = Double(distanceText), value > 0 else { return nil }
        return runSettings.distanceUnit == .miles ? value * 1609.34 : value * 1000
    }

    private func isDistancePreset(miles: Double) -> Bool {
        guard let meters = parsedDistanceMeters else { return false }
        return abs(meters - miles * 1609.34) < 20
    }

    private func isDistancePreset(meters: Double) -> Bool {
        guard let current = parsedDistanceMeters else { return false }
        return abs(current - meters) < 20
    }

    private func applyDistancePreset(meters: Double) {
        configuration.targetDistanceMeters = meters
        if runSettings.distanceUnit == .miles {
            distanceText = String(format: "%.2f", meters / 1609.34)
        } else {
            distanceText = String(format: "%.2f", meters / 1000)
        }
    }

    private func loadFromConfiguration() {
        if let meters = configuration.targetDistanceMeters {
            if runSettings.distanceUnit == .miles {
                distanceText = String(format: "%.2f", meters / 1609.34)
            } else {
                distanceText = String(format: "%.2f", meters / 1000)
            }
        }
        if let seconds = configuration.targetDurationSeconds {
            durationHours = Int(seconds) / 3600
            durationMinutes = (Int(seconds) % 3600) / 60
        }
        if let rounds = configuration.hiitRounds {
            hiitRoundsText = String(rounds)
        }
        hiitCapMinutesText = String(configuration.hiitCapSeconds / 60)
        hiitEverySecondsText = String(configuration.hiitEverySeconds)
        if let laps = configuration.targetLaps {
            targetLapsText = String(laps)
        }
        fartlekIntervalsText = String(configuration.fartlekAtPaceCount)
        fartlekPaceMinutes = Int(configuration.fartlekAtPaceDurationSeconds) / 60
        fartlekPaceSeconds = Int(configuration.fartlekAtPaceDurationSeconds) % 60
        fartlekRecoveryMinutes = Int(configuration.fartlekRecoveryDurationSeconds) / 60
        fartlekRecoverySeconds = Int(configuration.fartlekRecoveryDurationSeconds) % 60
        fartlekWarmUpEnabled = configuration.fartlekWarmUpEnabled
        fartlekWarmUpMinutes = Int(configuration.fartlekWarmUpDurationSeconds) / 60
        fartlekWarmUpSeconds = Int(configuration.fartlekWarmUpDurationSeconds) % 60
        fartlekCoolDownEnabled = configuration.fartlekCoolDownEnabled
        fartlekCoolDownMinutes = Int(configuration.fartlekCoolDownDurationSeconds) / 60
        fartlekCoolDownSeconds = Int(configuration.fartlekCoolDownDurationSeconds) % 60

        if let pace = configuration.paceTargetSecondsPerUnit, pace > 0 {
            paceMinutes = Int(pace) / 60
            paceSeconds = Int(pace) % 60
        }
        if configuration.paceTargetUnit == nil {
            configuration.paceTargetUnit = .perMile
        }
    }

    private func applyInputs() {
        switch configuration.mode {
        case .distance:
            if let meters = parsedDistanceMeters {
                configuration.targetDistanceMeters = meters
            }
        case .time:
            let total = TimeInterval(durationHours * 3600 + durationMinutes * 60)
            if total > 0 {
                configuration.targetDurationSeconds = total
            }
        case .lap:
            configuration.targetLaps = Int(targetLapsText) ?? 5
        case .hiit:
            applyHIITInputs()
        case .fartlek:
            configuration.fartlekAtPaceCount = max(1, Int(fartlekIntervalsText) ?? 3)
            configuration.fartlekAtPaceDurationSeconds = TimeInterval(fartlekPaceMinutes * 60 + fartlekPaceSeconds)
            configuration.fartlekRecoveryDurationSeconds = TimeInterval(fartlekRecoveryMinutes * 60 + fartlekRecoverySeconds)
            configuration.fartlekWarmUpEnabled = fartlekWarmUpEnabled
            configuration.fartlekWarmUpDurationSeconds = TimeInterval(fartlekWarmUpMinutes * 60 + fartlekWarmUpSeconds)
            configuration.fartlekCoolDownEnabled = fartlekCoolDownEnabled
            configuration.fartlekCoolDownDurationSeconds = TimeInterval(fartlekCoolDownMinutes * 60 + fartlekCoolDownSeconds)
            configuration.applyFartlekConfiguration()
        }

        if showsPaceTarget, configuration.paceTargetEnabled {
            configuration.paceTargetSecondsPerUnit = TimeInterval(paceMinutes * 60 + paceSeconds)
            if configuration.paceTargetUnit == nil {
                configuration.paceTargetUnit = .perMile
            }
        }
    }
}

struct HIITSegmentEditor: View {
    @Binding var segments: [HIITSegment]
    @Binding var roundsText: String
    /// AMRAP has no round count — the time cap ends it.
    var showsRounds = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                CadenceTheme.sectionLabel("HIIT Rotation")
                Spacer()
                Button {
                    withAnimation {
                        segments.append(
                            HIITSegment(title: "Exercise", kind: .interval, durationSeconds: 45, isCustom: true)
                        )
                    }
                } label: {
                    // Single leading + (not two icons / not text-only) so it reads as an add control.
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.caption.weight(.bold))
                        Text("Exercise")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(CadenceTheme.tint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Exercise")
            }

            ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                HIITSegmentRow(
                    segment: binding(for: segment.id),
                    canDelete: segment.isCustom,
                    onDelete: segment.isCustom ? {
                        withAnimation { segments.removeAll(where: { $0.id == segment.id }) }
                    } : nil,
                    onMoveUp: index > 0 ? {
                        withAnimation { segments.swapAt(index, index - 1) }
                    } : nil,
                    onMoveDown: index < segments.count - 1 ? {
                        withAnimation { segments.swapAt(index, index + 1) }
                    } : nil
                )
            }

            if showsRounds {
                NumericField(label: "Rounds", unit: "rounds", text: $roundsText, allowsDecimal: false)
            }
        }
    }

    private func binding(for id: UUID) -> Binding<HIITSegment> {
        Binding(
            get: { segments.first(where: { $0.id == id }) ?? HIITSegment(title: "Step", kind: .interval) },
            set: { newValue in
                guard let index = segments.firstIndex(where: { $0.id == id }) else { return }
                segments[index] = newValue
            }
        )
    }
}

struct HIITSegmentRow: View {
    @Binding var segment: HIITSegment
    var canDelete: Bool
    var onDelete: (() -> Void)?
    var onMoveUp: (() -> Void)?
    var onMoveDown: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                VStack(spacing: 4) {
                    if let onMoveUp {
                        Button(action: onMoveUp) {
                            Image(systemName: "chevron.up")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(CadenceTheme.gold)
                    }
                    if let onMoveDown {
                        Button(action: onMoveDown) {
                            Image(systemName: "chevron.down")
                                .font(.caption.weight(.bold))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(CadenceTheme.gold)
                    }
                }
                .frame(width: 28)

                if segment.isCustom {
                    TextField("Step name", text: $segment.title)
                        .textFieldStyle(.plain)
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(10)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.smallCornerRadius, style: .continuous))
                } else {
                    Text(segment.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                Spacer()
                if canDelete, let onDelete {
                    Button(action: onDelete) {
                        Image(systemName: "trash")
                            .foregroundStyle(CadenceTheme.danger.opacity(0.85))
                    }
                    .buttonStyle(.plain)
                }
            }

            if segment.isCustom {
                Picker("Timing", selection: $segment.kind) {
                    ForEach(HIITSegmentKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }

            switch segment.kind {
            case .interval:
                DurationWheelPicker(durationSeconds: $segment.durationSeconds)
            case .reps:
                RepCountField(repCount: $segment.repCount)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
    }
}

struct DurationWheelPicker: View {
    @Binding var durationSeconds: TimeInterval
    @State private var minutes = 1
    @State private var seconds = 0

    var body: some View {
        HStack(spacing: 0) {
            Picker("Min", selection: $minutes) {
                ForEach(0..<60, id: \.self) { value in
                    Text("\(value)m").tag(value)
                }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)

            Picker("Sec", selection: $seconds) {
                ForEach(0..<60, id: \.self) { value in
                    Text("\(value)s").tag(value)
                }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 100)
        .clipped()
        .onAppear {
            minutes = Int(durationSeconds) / 60
            seconds = Int(durationSeconds) % 60
        }
        .onChange(of: durationSeconds) { _, newValue in
            minutes = Int(newValue) / 60
            seconds = Int(newValue) % 60
        }
        .onChange(of: minutes) { _, _ in syncDuration() }
        .onChange(of: seconds) { _, _ in syncDuration() }
    }

    private func syncDuration() {
        durationSeconds = TimeInterval(minutes * 60 + seconds)
    }
}

/// Native Timer-style min/sec wheels for entering a clock time (fitness test events).
/// Replaces paired +/- steppers, which needed dozens of taps to reach a 20+ minute run.
struct MinuteSecondWheelPicker: View {
    @Binding var minutes: Int
    @Binding var seconds: Int
    var minuteRange: ClosedRange<Int> = 0...59

    var body: some View {
        HStack(spacing: 0) {
            Picker("Minutes", selection: $minutes) {
                ForEach(Array(minuteRange), id: \.self) { value in
                    Text("\(value) min").tag(value)
                }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)

            Picker("Seconds", selection: $seconds) {
                ForEach(0..<60, id: \.self) { value in
                    Text("\(value) sec").tag(value)
                }
            }
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 110)
        .clipped()
    }
}

/// Single wheel for counts (reps, pounds) where a stepper would need many taps.
struct CountWheelPicker: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    var unit: String = ""

    var body: some View {
        Picker("Value", selection: $value) {
            ForEach(Array(stride(from: range.lowerBound, through: range.upperBound, by: step)), id: \.self) { option in
                Text(unit.isEmpty ? "\(option)" : "\(option) \(unit)").tag(option)
            }
        }
        .pickerStyle(.wheel)
        .frame(width: 150, height: 100)
        .clipped()
    }
}

struct RepCountField: View {
    @Binding var repCount: Int
    @State private var text = "10"

    var body: some View {
        NumericField(label: "Reps to complete", unit: "reps", text: $text, allowsDecimal: false)
            .onAppear { text = String(repCount) }
            .onChange(of: text) { _, newValue in
                repCount = Int(newValue) ?? repCount
            }
    }
}

/// Lets a scroll container bring a focused `NumericField` above the keyboard.
private struct NumericFieldFocusActionKey: EnvironmentKey {
    static let defaultValue: ((UUID) -> Void)? = nil
}

extension EnvironmentValues {
    var numericFieldFocusAction: ((UUID) -> Void)? {
        get { self[NumericFieldFocusActionKey.self] }
        set { self[NumericFieldFocusActionKey.self] = newValue }
    }
}

struct NumericField: View {
    let label: String
    let unit: String
    @Binding var text: String
    var allowsDecimal: Bool
    @Environment(\.numericFieldFocusAction) private var focusAction
    @FocusState private var isFocused: Bool
    @State private var anchorID = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty {
                Text(label)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CadenceTheme.gold)
            }

            HStack(spacing: 8) {
                TextField("0", text: $text)
                    .keyboardType(allowsDecimal ? .decimalPad : .numberPad)
                    .multilineTextAlignment(.trailing)
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
                    .focused($isFocused)
                    .onChange(of: text) { _, newValue in
                        text = sanitized(newValue)
                    }

                Text(unit)
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .frame(minWidth: 36, alignment: .leading)
            }
        }
        .id(anchorID)
        .onChange(of: isFocused) { _, focused in
            if focused { focusAction?(anchorID) }
        }
    }

    private func sanitized(_ input: String) -> String {
        var result = ""
        var hasDecimal = false
        for char in input {
            if char.isNumber {
                result.append(char)
            } else if allowsDecimal && char == "." && !hasDecimal {
                hasDecimal = true
                result.append(char)
            }
        }
        return result
    }
}
