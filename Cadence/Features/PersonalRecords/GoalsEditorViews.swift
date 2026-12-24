import SwiftData
import SwiftUI

// MARK: - Draft (shared onboarding + PR)

struct GoalsDraft: Equatable {
    var includeFitnessTest = false
    var includePersonal = false

    // Fitness test
    var fitnessTestType: ServiceFitnessTestID = .pft
    var lastScores: [ServiceFitnessTestID: Int] = [:]
    var targetTotalScore: Int = 260
    var eventPoints: [String: Int] = [:]
    var fitnessUserTargetDate: Date?
    var useFitnessUserDate = false

    // Personal
    var personalKind: UserGoalKind = .personalPace
    /// When kind is distance: pure distance vs distance + target pace.
    var distanceIncludesPace = false
    var targetPaceMinutes = 7
    var targetPaceSeconds = 30
    var targetDistanceMiles = 12.0
    var targetDurationMinutes = 60
    var personalUserTargetDate: Date?
    var usePersonalUserDate = false

    // Capability (may mirror profile baseline)
    var fastestMileMinutes = 8
    var fastestMileSeconds = 0
    var knowsFastestMile = false
    var maxDistanceMiles = 4.0
    var maxDistancePaceMinutes = 10
    var maxDistancePaceSeconds = 0
    var knowsMaxDistance = false

    static func from(profile: UserProfile?) -> GoalsDraft {
        var d = GoalsDraft()
        if let profile {
            let tests = ServiceFitnessTestCatalog.tests(for: profile.serviceBranch)
            d.fitnessTestType = tests.first ?? .pft
            if let mile = profile.estimatedFastestMileSeconds {
                d.knowsFastestMile = true
                d.fastestMileMinutes = Int(mile) / 60
                d.fastestMileSeconds = Int(mile) % 60
            }
            if let meters = profile.estimatedMaxDistanceMeters,
               let pace = profile.estimatedMaxDistancePaceSecondsPerMile {
                d.knowsMaxDistance = true
                d.maxDistanceMiles = meters / 1609.34
                d.maxDistancePaceMinutes = Int(pace) / 60
                d.maxDistancePaceSeconds = Int(pace) % 60
            }
            d.targetTotalScore = defaultTargetScore(for: d.fitnessTestType)
            d.rebalanceEqualSplit()
        }
        return d
    }

    var targetPaceSecondsPerMile: TimeInterval {
        TimeInterval(targetPaceMinutes * 60 + targetPaceSeconds)
    }

    var targetDistanceMeters: Double { targetDistanceMiles * 1609.34 }

    var targetDurationSeconds: TimeInterval {
        TimeInterval(targetDurationMinutes * 60)
    }

    var capabilityFastestMile: TimeInterval? {
        knowsFastestMile ? TimeInterval(fastestMileMinutes * 60 + fastestMileSeconds) : nil
    }

    var capabilityMaxDistanceMeters: Double? {
        knowsMaxDistance ? maxDistanceMiles * 1609.34 : nil
    }

    var capabilityMaxDistancePace: TimeInterval? {
        knowsMaxDistance ? TimeInterval(maxDistancePaceMinutes * 60 + maxDistancePaceSeconds) : nil
    }

    /// Pace target stored on personal goals (pace-only or distance+pace).
    var effectivePersonalPaceTarget: TimeInterval? {
        switch personalKind {
        case .personalPace:
            return targetPaceSecondsPerMile
        case .personalDistance where distanceIncludesPace:
            return targetPaceSecondsPerMile
        default:
            return nil
        }
    }

    /// Starting goal total for a test: 260 on the USMC 300 scale, the same share elsewhere.
    static func defaultTargetScore(for test: ServiceFitnessTestID) -> Int {
        let bound = ServiceFitnessTestCatalog.scoreUpperBound(for: test)
        return Int((Double(bound) * 260 / 300).rounded())
    }

    /// Switch test and rescale the goal total so it stays in range.
    mutating func selectTest(_ test: ServiceFitnessTestID) {
        guard test != fitnessTestType else { return }
        fitnessTestType = test
        targetTotalScore = min(targetTotalScore, ServiceFitnessTestCatalog.scoreUpperBound(for: test))
        if targetTotalScore == 0 { targetTotalScore = Self.defaultTargetScore(for: test) }
        rebalanceEqualSplit()
    }

    /// Rebalance when the split is empty or belongs to another test (e.g. skin changed).
    mutating func ensureEventSplit() {
        let keys = ServiceFitnessTestCatalog.eventKeys(for: fitnessTestType)
        if Set(eventPoints.keys) != Set(keys) { rebalanceEqualSplit() }
    }

    mutating func rebalanceEqualSplit() {
        eventPoints = ServiceFitnessTestCatalog.equalEventPoints(for: fitnessTestType, totalScore: targetTotalScore)
    }

    mutating func syncTotalFromEvents() {
        guard !eventPoints.isEmpty else { return }
        targetTotalScore = ServiceFitnessTestCatalog.totalFromEventPoints(for: fitnessTestType, points: eventPoints)
    }
}

// MARK: - Choice step (HIG: actions are buttons, not toggles)

struct GoalsChoiceView: View {
    @Binding var draft: GoalsDraft
    var allowSkipNote: Bool = true
    /// When set, tapping a type navigates immediately (PR Add Goal).
    var onSelectFitness: (() -> Void)?
    var onSelectPersonal: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing) {
            SectionHeader(
                title: "Choose a goal type",
                subtitle: allowSkipNote
                    ? "Optional — tap Skip to set goals later. Nothing is assumed about your fitness."
                    : "Pick one type to configure. You can add the other later."
            )

            goalTypeButton(
                title: "Fitness Test Goal",
                subtitle: "Score goal for your service’s fitness test",
                systemImage: "medal.fill"
            ) {
                draft.includeFitnessTest = true
                draft.includePersonal = false
                draft.ensureEventSplit()
                onSelectFitness?()
            }

            goalTypeButton(
                title: "Personal Goal",
                subtitle: "Pace, distance, or continuous time",
                systemImage: "figure.run"
            ) {
                draft.includePersonal = true
                draft.includeFitnessTest = false
                onSelectPersonal?()
            }

        }
    }

    private func goalTypeButton(
        title: String,
        subtitle: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(CadenceTheme.tint)
                    .frame(width: 44, height: 44)
                    .background(CadenceTheme.tint.opacity(0.15))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(CadenceTheme.mutedText)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .padding(16)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .cadenceCard(bezelDepth: false)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Shared Cadence expected date (HIG: visual hierarchy)

struct CadenceExpectedDateBlock: View {
    let expectedDate: Date?
    let assumptionsNote: String
    var aggressiveMode: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cadence expected")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CadenceTheme.mutedText)

            if let expectedDate {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "calendar")
                        .font(.title3)
                        .foregroundStyle(CadenceTheme.tint)
                    Text(expectedDate.formatted(date: .abbreviated, time: .omitted))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                        .accessibilityAddTraits(.isHeader)
                }
                Text(assumptionsNote)
                    .font(.footnote)
                    .foregroundStyle(CadenceTheme.mutedText)
            } else {
                Text(assumptionsNote)
                    .font(.footnote)
                    .foregroundStyle(CadenceTheme.mutedText)
            }

            if aggressiveMode {
                Text("Your date is sooner than Cadence expects. Still accepted; milestones are aggressive.")
                    .font(.footnote)
                    .foregroundStyle(CadenceTheme.gold)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
    }
}

// MARK: - Fitness Test Goal editor

struct FitnessTestGoalEditorView: View {
    @Binding var draft: GoalsDraft
    let branch: ServiceBranch
    let gender: Gender
    let birthYear: Int

    @FocusState private var focusedField: String?

    private var tests: [ServiceFitnessTestID] {
        ServiceFitnessTestCatalog.tests(for: branch)
    }

    private var upperBound: Int {
        ServiceFitnessTestCatalog.scoreUpperBound(for: draft.fitnessTestType)
    }

    private var eventLabels: [String: String] {
        ServiceFitnessTestCatalog.eventTargetLabels(
            for: draft.fitnessTestType,
            points: draft.eventPoints,
            gender: gender,
            birthYear: birthYear
        )
    }

    private var standardsSource: String {
        ServiceFitnessTestCatalog.standardsSource(for: draft.fitnessTestType)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing) {
            SectionHeader(
                title: "Fitness Test Goal",
                subtitle: "Based on \(branch.displayName). Scoring uses \(standardsSource)."
            )

            testTypeCapsules
            lastScoresCard
            goalScoreCard
            eventDistribution

            fitnessDateSection
        }
        .onAppear {
            draft.ensureEventSplit()
        }
        .onDisappear { focusedField = nil }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    focusedField = nil
                }
                .fontWeight(.semibold)
            }
        }
    }

    /// Horizontal capsule selector — same pattern as Set Workout mode tabs.
    private var testTypeCapsules: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Test type")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(tests) { test in
                        let selected = draft.fitnessTestType == test
                        Button {
                            draft.selectTest(test)
                        } label: {
                            Text(test.shortName)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(selected ? CadenceTheme.onPrimaryActionText : CadenceTheme.mutedText)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 36)
                                .background(
                                    Capsule()
                                        .fill(selected
                                              ? CadenceTheme.scarlet.opacity(0.85)
                                              : Color.white.opacity(0.08))
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                    }
                }
                .padding(.vertical, 2)
            }

            Text(ServiceFitnessTestCatalog.displayName(for: draft.fitnessTestType, branch: branch))
                .font(.footnote)
                .foregroundStyle(CadenceTheme.mutedText)
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }

    private var lastScoresCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Last scores")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            ForEach(ServiceFitnessTestCatalog.lastScoreFields(for: branch), id: \.id) { field in
                ScoreNumberField(
                    label: field.label,
                    value: Binding(
                        get: { draft.lastScores[field.id] },
                        set: { draft.lastScores[field.id] = $0 }
                    ),
                    upperBound: ServiceFitnessTestCatalog.scoreUpperBound(for: field.id),
                    focusID: "last-\(field.id.rawValue)",
                    focusedField: $focusedField
                )
            }
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }

    private var goalScoreCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Goal score")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            ScoreNumberField(
                label: "Target \(draft.fitnessTestType.shortName)",
                value: Binding(
                    get: { Optional(draft.targetTotalScore) },
                    set: { newVal in
                        if let v = newVal {
                            draft.targetTotalScore = min(upperBound, max(0, v))
                            draft.rebalanceEqualSplit()
                        }
                    }
                ),
                upperBound: upperBound,
                allowsNil: false,
                focusID: "target-score",
                focusedField: $focusedField
            )
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }

    private var eventDistribution: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Event points")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button("Equal split") {
                    draft.rebalanceEqualSplit()
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CadenceTheme.tint)
                .frame(minHeight: 44)
            }

            ForEach(ServiceFitnessTestCatalog.eventKeys(for: draft.fitnessTestType), id: \.self) { key in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(key)
                            .foregroundStyle(.white)
                        Spacer()
                        Text("\(draft.eventPoints[key] ?? 0) pts")
                            .monospacedDigit()
                            .foregroundStyle(CadenceTheme.tint)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(draft.eventPoints[key] ?? 0) },
                            set: { val in
                                draft.eventPoints[key] = Int(val.rounded())
                                draft.syncTotalFromEvents()
                            }
                        ),
                        in: 0...Double(ServiceFitnessTestCatalog.eventMaxPoints(for: draft.fitnessTestType, key: key)),
                        step: 1
                    )
                    .tint(CadenceTheme.tint)
                    if let label = eventLabels[key] {
                        Text("Target: \(label)")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                }
            }

            Text("Goal total: \(draft.targetTotalScore)")
                .font(.headline)
                .foregroundStyle(.white)
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }

    private var fitnessDateSection: some View {
        let last = draft.lastScores[draft.fitnessTestType]
        let forecast = GoalForecastService.forecastFitnessTest(
            lastScore: last,
            targetScore: draft.targetTotalScore,
            scoreScale: upperBound,
            userTargetDate: draft.useFitnessUserDate ? draft.fitnessUserTargetDate : nil
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("Target date")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            Toggle("Set my own date", isOn: $draft.useFitnessUserDate)
                .tint(CadenceTheme.tint)
                .frame(minHeight: 44)

            if draft.useFitnessUserDate {
                DatePicker(
                    "My goal date",
                    selection: Binding(
                        get: { draft.fitnessUserTargetDate ?? Date().addingTimeInterval(90 * 86400) },
                        set: { draft.fitnessUserTargetDate = $0 }
                    ),
                    in: Date()...,
                    displayedComponents: .date
                )
                .colorScheme(.dark)
            }

            CadenceExpectedDateBlock(
                expectedDate: forecast.cadenceExpectedDate,
                assumptionsNote: forecast.assumptionsNote,
                aggressiveMode: forecast.aggressiveMode
            )
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }
}

// MARK: - Personal Goal editor

struct PersonalGoalEditorView: View {
    @Binding var draft: GoalsDraft
    let gender: Gender
    let birthYear: Int

    private var personalKinds: [UserGoalKind] {
        [.personalPace, .personalDistance, .personalTime]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing) {
            SectionHeader(
                title: "Personal Goal",
                subtitle: "One active personal goal. Uses your entered capability only — nothing is invented."
            )

            Picker("Kind", selection: $draft.personalKind) {
                ForEach(personalKinds) { kind in
                    Text(kind.displayName).tag(kind)
                }
            }
            .pickerStyle(.segmented)
            .frame(minHeight: 36)

            targetInputs
            capabilityInputs
            personalDateSection
        }
    }

    @ViewBuilder
    private var targetInputs: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch draft.personalKind {
            case .personalPace:
                Text("Target pace (per mile)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                TimePickerRow(minutes: $draft.targetPaceMinutes, seconds: $draft.targetPaceSeconds)

            case .personalDistance:
                Text("Distance goal style")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)

                Picker("Distance style", selection: $draft.distanceIncludesPace) {
                    Text("Distance only").tag(false)
                    Text("Distance + pace").tag(true)
                }
                .pickerStyle(.segmented)

                Text("Target distance")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.top, 4)
                HStack {
                    Text(String(format: "%.1f mi", draft.targetDistanceMiles))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 56, alignment: .leading)
                    Slider(value: $draft.targetDistanceMiles, in: 1...26.2, step: 0.5)
                        .tint(CadenceTheme.tint)
                }

                if draft.distanceIncludesPace {
                    Text("Target pace at that distance")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.top, 4)
                    TimePickerRow(minutes: $draft.targetPaceMinutes, seconds: $draft.targetPaceSeconds)
                }

            case .personalTime:
                Text("Target continuous time")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Stepper(value: $draft.targetDurationMinutes, in: 10...300, step: 5) {
                    Text("\(draft.targetDurationMinutes) min")
                        .foregroundStyle(.white)
                }
                .frame(minHeight: 44)

            case .fitnessTest:
                EmptyView()
            }
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }

    private var capabilityInputs: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your capability")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            Toggle("I know my fastest mile", isOn: $draft.knowsFastestMile)
                .tint(CadenceTheme.tint)
                .frame(minHeight: 44)
            if draft.knowsFastestMile {
                TimePickerRow(minutes: $draft.fastestMileMinutes, seconds: $draft.fastestMileSeconds)
            }

            Toggle("I know my max steady distance", isOn: $draft.knowsMaxDistance)
                .tint(CadenceTheme.tint)
                .frame(minHeight: 44)
            if draft.knowsMaxDistance {
                HStack {
                    Text(String(format: "%.1f mi", draft.maxDistanceMiles))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                    Slider(value: $draft.maxDistanceMiles, in: 1...13.1, step: 0.5)
                        .tint(CadenceTheme.tint)
                }
                Text("At pace")
                    .font(.footnote)
                    .foregroundStyle(CadenceTheme.mutedText)
                TimePickerRow(minutes: $draft.maxDistancePaceMinutes, seconds: $draft.maxDistancePaceSeconds)
            }
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }

    private var personalDateSection: some View {
        let age = Calendar.current.component(.year, from: .now) - birthYear
        let capability = GoalForecastService.Capability(
            lastFitnessScore: nil,
            fastestMileSeconds: draft.capabilityFastestMile,
            maxDistanceMeters: draft.capabilityMaxDistanceMeters,
            maxDistancePaceSecondsPerMile: draft.capabilityMaxDistancePace,
            ageYears: age,
            gender: gender
        )
        let forecast = GoalForecastService.forecastPersonal(
            kind: draft.personalKind,
            capability: capability,
            targetPaceSecondsPerMile: draft.effectivePersonalPaceTarget,
            targetDistanceMeters: draft.personalKind == .personalDistance ? draft.targetDistanceMeters : nil,
            targetDurationSeconds: draft.personalKind == .personalTime ? draft.targetDurationSeconds : nil,
            distanceIncludesPace: draft.personalKind == .personalDistance && draft.distanceIncludesPace,
            userTargetDate: draft.usePersonalUserDate ? draft.personalUserTargetDate : nil
        )

        return VStack(alignment: .leading, spacing: 12) {
            Text("Target date")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)

            Toggle("Set my own date", isOn: $draft.usePersonalUserDate)
                .tint(CadenceTheme.tint)
                .frame(minHeight: 44)

            if draft.usePersonalUserDate {
                DatePicker(
                    "My goal date",
                    selection: Binding(
                        get: { draft.personalUserTargetDate ?? Date().addingTimeInterval(90 * 86400) },
                        set: { draft.personalUserTargetDate = $0 }
                    ),
                    in: Date()...,
                    displayedComponents: .date
                )
                .colorScheme(.dark)
            }

            CadenceExpectedDateBlock(
                expectedDate: forecast.cadenceExpectedDate,
                assumptionsNote: forecast.assumptionsNote,
                aggressiveMode: forecast.aggressiveMode
            )
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }
}

// MARK: - Number field (HIG: dismissible keyboard)

struct ScoreNumberField: View {
    let label: String
    @Binding var value: Int?
    var upperBound: Int = 300
    var allowsNil: Bool = true
    var focusID: String = "score"
    var focusedField: FocusState<String?>.Binding

    @State private var text: String = ""

    var body: some View {
        HStack(spacing: 12) {
            Text(label)
                .font(.body)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)

            TextField(allowsNil ? "—" : "0", text: $text)
                .keyboardType(.numberPad)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .multilineTextAlignment(.trailing)
                .font(.body.monospacedDigit())
                .frame(width: 88, height: 44)
                .padding(.horizontal, 10)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .foregroundStyle(.white)
                .focused(focusedField, equals: focusID)
                .onChange(of: text) { _, new in
                    let digits = new.filter(\.isNumber)
                    if digits != new { text = digits }
                    if digits.isEmpty {
                        value = allowsNil ? nil : 0
                    } else if let n = Int(digits) {
                        value = min(upperBound, n)
                        if n > upperBound { text = String(upperBound) }
                    }
                }
                .onAppear {
                    if let value { text = String(value) }
                    else { text = allowsNil ? "" : "0" }
                }
                .accessibilityLabel(label)
        }
        .frame(minHeight: 44)
    }
}

// MARK: - Persist helpers

enum GoalPersistence {
    @MainActor
    static func saveDraft(
        _ draft: GoalsDraft,
        profile: UserProfile,
        context: ModelContext,
        replacingActive: Bool = true
    ) {
        if replacingActive {
            abandonActive(kinds: kindsToReplace(draft), context: context)
        }

        if draft.includeFitnessTest {
            insertFitnessGoal(draft: draft, profile: profile, context: context)
        }
        if draft.includePersonal {
            insertPersonalGoal(draft: draft, profile: profile, context: context)
        }
        try? context.save()
    }

    private static func kindsToReplace(_ draft: GoalsDraft) -> [UserGoalKind] {
        var kinds: [UserGoalKind] = []
        if draft.includeFitnessTest { kinds.append(.fitnessTest) }
        if draft.includePersonal {
            kinds.append(contentsOf: [.personalPace, .personalDistance, .personalTime])
        }
        return kinds
    }

    @MainActor
    private static func abandonActive(kinds: [UserGoalKind], context: ModelContext) {
        let descriptor = FetchDescriptor<UserGoal>(
            predicate: #Predicate { $0.statusRaw == "active" }
        )
        guard let existing = try? context.fetch(descriptor) else { return }
        let replacePersonal = kinds.contains(where: \.isPersonal)
        let replaceFitness = kinds.contains(.fitnessTest)
        for goal in existing {
            if replaceFitness, goal.kind == .fitnessTest {
                goal.status = .abandoned
                goal.updatedAt = .now
            } else if replacePersonal, goal.kind.isPersonal {
                goal.status = .abandoned
                goal.updatedAt = .now
            }
        }
    }

    @MainActor
    private static func insertFitnessGoal(draft: GoalsDraft, profile: UserProfile, context: ModelContext) {
        let last = draft.lastScores[draft.fitnessTestType]
        var sibling: [String: Int] = [:]
        for (id, score) in draft.lastScores {
            sibling[id.rawValue] = score
        }
        let siblingJSON: String? = {
            guard !sibling.isEmpty,
                  let data = try? JSONEncoder().encode(sibling),
                  let s = String(data: data, encoding: .utf8) else { return nil }
            return s
        }()

        var eventPoints = draft.eventPoints
        if eventPoints.isEmpty {
            eventPoints = ServiceFitnessTestCatalog.equalEventPoints(
                for: draft.fitnessTestType,
                totalScore: draft.targetTotalScore
            )
        }
        let eventTargets = ServiceFitnessTestCatalog.eventTargetLabels(
            for: draft.fitnessTestType,
            points: eventPoints,
            gender: profile.gender,
            birthYear: profile.birthYear
        )

        let forecast = GoalForecastService.forecastFitnessTest(
            lastScore: last,
            targetScore: draft.targetTotalScore,
            scoreScale: ServiceFitnessTestCatalog.scoreUpperBound(for: draft.fitnessTestType),
            userTargetDate: draft.useFitnessUserDate ? draft.fitnessUserTargetDate : nil
        )

        let goal = UserGoal(
            kind: .fitnessTest,
            serviceBranch: profile.serviceBranch,
            fitnessTestType: draft.fitnessTestType,
            lastScore: last,
            lastSiblingScoresJSON: siblingJSON,
            targetTotalScore: draft.targetTotalScore,
            userTargetDate: draft.useFitnessUserDate ? draft.fitnessUserTargetDate : nil,
            cadenceExpectedDate: forecast.cadenceExpectedDate,
            aggressiveMode: forecast.aggressiveMode,
            baselineFastestMileSeconds: draft.capabilityFastestMile,
            baselineMaxDistanceMeters: draft.capabilityMaxDistanceMeters,
            baselineMaxDistancePaceSecondsPerMile: draft.capabilityMaxDistancePace
        )
        goal.eventPoints = eventPoints
        goal.eventTargets = eventTargets
        goal.milestones = forecast.milestones
        goal.forecastAssumptionsJSON = forecast.assumptionsNote
        context.insert(goal)
    }

    @MainActor
    private static func insertPersonalGoal(draft: GoalsDraft, profile: UserProfile, context: ModelContext) {
        let age = Calendar.current.component(.year, from: .now) - profile.birthYear
        let capability = GoalForecastService.Capability(
            lastFitnessScore: nil,
            fastestMileSeconds: draft.capabilityFastestMile,
            maxDistanceMeters: draft.capabilityMaxDistanceMeters,
            maxDistancePaceSecondsPerMile: draft.capabilityMaxDistancePace,
            ageYears: age,
            gender: profile.gender
        )
        let forecast = GoalForecastService.forecastPersonal(
            kind: draft.personalKind,
            capability: capability,
            targetPaceSecondsPerMile: draft.effectivePersonalPaceTarget,
            targetDistanceMeters: draft.personalKind == .personalDistance ? draft.targetDistanceMeters : nil,
            targetDurationSeconds: draft.personalKind == .personalTime ? draft.targetDurationSeconds : nil,
            distanceIncludesPace: draft.personalKind == .personalDistance && draft.distanceIncludesPace,
            userTargetDate: draft.usePersonalUserDate ? draft.personalUserTargetDate : nil
        )

        let paceTarget: TimeInterval? = draft.effectivePersonalPaceTarget
        let distanceTarget: Double? = draft.personalKind == .personalDistance ? draft.targetDistanceMeters : nil
        let timeTarget: TimeInterval? = draft.personalKind == .personalTime ? draft.targetDurationSeconds : nil

        let goal = UserGoal(
            kind: draft.personalKind,
            serviceBranch: profile.serviceBranch,
            targetPaceSecondsPerMile: paceTarget,
            targetDistanceMeters: distanceTarget,
            targetDurationSeconds: timeTarget,
            userTargetDate: draft.usePersonalUserDate ? draft.personalUserTargetDate : nil,
            cadenceExpectedDate: forecast.cadenceExpectedDate,
            aggressiveMode: forecast.aggressiveMode,
            baselineFastestMileSeconds: draft.capabilityFastestMile,
            baselineMaxDistanceMeters: draft.capabilityMaxDistanceMeters,
            baselineMaxDistancePaceSecondsPerMile: draft.capabilityMaxDistancePace
        )
        goal.milestones = forecast.milestones
        goal.forecastAssumptionsJSON = forecast.assumptionsNote
        context.insert(goal)
    }
}

struct TimePickerRow: View {
    @Binding var minutes: Int
    @Binding var seconds: Int

    var body: some View {
        HStack(spacing: 16) {
            Picker("Min", selection: $minutes) {
                ForEach(4..<20, id: \.self) { m in
                    Text("\(m) min").tag(m)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 100)

            Picker("Sec", selection: $seconds) {
                ForEach(0..<60, id: \.self) { s in
                    Text("\(s) sec").tag(s)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 100)
        }
    }
}
