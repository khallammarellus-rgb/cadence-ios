import SwiftData
import SwiftUI

struct FitnessLogPanel: View {
    let profile: UserProfile
    let testType: FitnessTestType
    var existingLog: FitnessTestLog?
    let onDismiss: () -> Void

    @Environment(\.modelContext) private var modelContext

    @State private var testedAt = Date()
    @State private var notes = ""
    @State private var entry = FitnessEntry()
    @State private var showDeleteConfirmation = false

    private var isEditing: Bool { existingLog != nil }

    private var result: FitnessTestResult { entry.result(testType, profile: profile) }

    var body: some View {
        SlideUpPanel(
            title: isEditing ? "Edit \(testType.displayName)" : "Log \(testType.displayName)",
            subtitle: isEditing ? "Changes receive an edited timestamp" : "Save to your fitness history",
            onBack: onDismiss
        ) {
            ScrollView {
                VStack(spacing: 16) {
                    DatePicker("Test Date", selection: $testedAt, displayedComponents: [.date, .hourAndMinute])
                        .tint(CadenceTheme.gold)
                        .padding(.horizontal, 24)

                    FitnessEntryInputs(testType: testType, heightCm: profile.heightCm, entry: $entry)

                    scorePreview
                    notesField

                    HStack(spacing: 10) {
                        if isEditing {
                            Button(role: .destructive) {
                                CadenceHaptics.delete()
                                showDeleteConfirmation = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(CadenceSecondaryButtonStyle())
                        }
                        Button(isEditing ? "Save Changes" : "Save Log") { save() }
                            .buttonStyle(CadencePrimaryButtonStyle())
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 24)
                }
                .padding(.bottom, 24)
            }
        }
        .onAppear(perform: loadExisting)
        .alert("Delete this log?", isPresented: $showDeleteConfirmation) {
            Button("Delete", role: .destructive) {
                CadenceHaptics.delete()
                deleteLog()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This fitness test log will be permanently removed.")
        }
    }

    private var scorePreview: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(result.totalScore) pts")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
                Text(result.rating)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
            Text(FitnessLogPreviewFormatter.eventsSummary(for: draftLog))
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .cadenceCard()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 24)
    }

    private var notesField: some View {
        TextField("Notes (optional)", text: $notes, axis: .vertical)
            .lineLimit(2...3)
            .padding(12)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 24)
    }

    private var draftLog: FitnessTestLog {
        let log = FitnessTestLog(
            testType: testType,
            testedAt: testedAt,
            totalScore: result.totalScore,
            classification: result.classification,
            notes: notes,
            pullUps: testType == .pft ? entry.pullUps : nil,
            plankSeconds: testType == .pft ? entry.plankTotal : nil,
            threeMileRunSeconds: testType == .pft ? entry.runTotal : nil,
            movementToContactSeconds: testType == .cft ? entry.mtcTotal : nil,
            ammoCanLifts: testType == .cft ? entry.ammoCanLifts : nil,
            maneuverUnderFireSeconds: testType == .cft ? entry.mufTotal : nil,
            eventValues: testType.isUSMC ? [:] : entry.eventValues
        )
        log.classificationRaw = result.rating
        return log
    }

    private func loadExisting() {
        guard let log = existingLog else {
            entry.seedEventValues(testType, profile: profile)
            return
        }
        entry.eventValues = log.eventValues
        testedAt = log.testedAt
        notes = log.notes
        if let pullUps = log.pullUps { entry.pullUps = pullUps }
        if let plank = log.plankSeconds { entry.plankMinutes = Int(plank) / 60; entry.plankSeconds = Int(plank) % 60 }
        if let run = log.threeMileRunSeconds { entry.runMinutes = Int(run) / 60; entry.runSeconds = Int(run) % 60 }
        if let mtc = log.movementToContactSeconds { entry.mtcMinutes = Int(mtc) / 60; entry.mtcSeconds = Int(mtc) % 60 }
        if let ammo = log.ammoCanLifts { entry.ammoCanLifts = ammo }
        if let muf = log.maneuverUnderFireSeconds { entry.mufMinutes = Int(muf) / 60; entry.mufSeconds = Int(muf) % 60 }
    }

    private func save() {
        if let log = existingLog {
            applyValues(to: log)
            log.editedAt = .now
            log.totalScore = result.totalScore
            log.classificationRaw = result.rating
        } else {
            modelContext.insert(draftLog)
        }
        try? modelContext.save()
        onDismiss()
    }

    private func applyValues(to log: FitnessTestLog) {
        log.testedAt = testedAt
        log.notes = notes
        switch testType {
        case .pft:
            log.pullUps = entry.pullUps
            log.plankSeconds = entry.plankTotal
            log.threeMileRunSeconds = entry.runTotal
        case .cft:
            log.movementToContactSeconds = entry.mtcTotal
            log.ammoCanLifts = entry.ammoCanLifts
            log.maneuverUnderFireSeconds = entry.mufTotal
        default:
            log.eventValues = entry.eventValues
        }
    }

    private func deleteLog() {
        if let log = existingLog {
            modelContext.delete(log)
            try? modelContext.save()
        }
        onDismiss()
    }
}

enum FitnessLogPreviewFormatter {
    static func eventsSummary(for log: FitnessTestLog) -> String {
        switch log.testType {
        case .pft:
            let pull = log.pullUps.map { "\($0) pull-ups" } ?? "— pull-ups"
            let plank = log.plankSeconds.map { RunFormatters.elapsed($0) + " plank" } ?? "— plank"
            let run = log.threeMileRunSeconds.map { RunFormatters.elapsed($0) + " run" } ?? "— run"
            return [pull, plank, run].joined(separator: " · ")
        case .cft:
            let mtc = log.movementToContactSeconds.map { RunFormatters.elapsed($0) + " MTC" } ?? "— MTC"
            let ammo = log.ammoCanLifts.map { "\($0) ammo" } ?? "— ammo"
            let muf = log.maneuverUnderFireSeconds.map { RunFormatters.elapsed($0) + " MUF" } ?? "— MUF"
            return [mtc, ammo, muf].joined(separator: " · ")
        default:
            return BranchFitnessScoring.summary(log.testType.serviceTest, values: log.eventValues)
        }
    }
}

// MARK: - Shared entry (calculator + log)

/// Raw event inputs shared by the calculator and log panels: USMC fields plus the other
/// services' event values.
struct FitnessEntry {
    var pullUps = 15
    var plankMinutes = 2
    var plankSeconds = 0
    var runMinutes = 24
    var runSeconds = 0
    var mtcMinutes = 3
    var mtcSeconds = 30
    var ammoCanLifts = 45
    var mufMinutes = 3
    var mufSeconds = 15
    /// Army / Navy / Air Force / Space Force / Coast Guard: event key → value.
    var eventValues: [String: Double] = [:]

    var plankTotal: TimeInterval { TimeInterval(plankMinutes * 60 + plankSeconds) }
    var runTotal: TimeInterval { TimeInterval(runMinutes * 60 + runSeconds) }
    var mtcTotal: TimeInterval { TimeInterval(mtcMinutes * 60 + mtcSeconds) }
    var mufTotal: TimeInterval { TimeInterval(mufMinutes * 60 + mufSeconds) }

    func result(_ type: FitnessTestType, profile: UserProfile) -> FitnessTestResult {
        switch type {
        case .pft:
            return PFTCFTScoring.scorePFT(
                pullUps: pullUps,
                plankSeconds: plankTotal,
                threeMileRunSeconds: runTotal,
                gender: profile.gender,
                birthYear: profile.birthYear
            )
        case .cft:
            return PFTCFTScoring.scoreCFT(
                movementToContactSeconds: mtcTotal,
                ammoCanLifts: ammoCanLifts,
                maneuverUnderFireSeconds: mufTotal,
                gender: profile.gender,
                birthYear: profile.birthYear
            )
        default:
            return BranchFitnessScoring.score(
                type.serviceTest,
                values: eventValues,
                gender: profile.gender,
                birthYear: profile.birthYear
            ) ?? FitnessTestResult(totalScore: 0, classification: .unqualified, eventScores: [:])
        }
    }

    /// Start the other services' tests at sensible values for the runner's age and sex.
    mutating func seedEventValues(_ type: FitnessTestType, profile: UserProfile) {
        eventValues = BranchFitnessScoring.defaultValues(
            type.serviceTest,
            gender: profile.gender,
            birthYear: profile.birthYear
        )
    }
}

/// Event inputs for any test: USMC PFT / CFT cards, or cards from the service's spec.
struct FitnessEntryInputs: View {
    let testType: FitnessTestType
    let heightCm: Double
    @Binding var entry: FitnessEntry

    var body: some View {
        switch testType {
        case .pft:
            VStack(spacing: 12) {
                stepperCard("Pull-Ups", value: $entry.pullUps, range: 0...30)
                timeCard("Plank", minutes: $entry.plankMinutes, seconds: $entry.plankSeconds)
                timeCard("3-Mile Run", minutes: $entry.runMinutes, seconds: $entry.runSeconds)
            }
            .padding(.horizontal, 24)
        case .cft:
            VStack(spacing: 12) {
                timeCard("Movement to Contact", minutes: $entry.mtcMinutes, seconds: $entry.mtcSeconds)
                stepperCard("Ammo Can Lifts", value: $entry.ammoCanLifts, range: 0...100)
                timeCard("Maneuver Under Fire", minutes: $entry.mufMinutes, seconds: $entry.mufSeconds)
            }
            .padding(.horizontal, 24)
        default:
            BranchEventInputs(test: testType.serviceTest, heightCm: heightCm, values: $entry.eventValues)
        }
    }

    private func stepperCard(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Spacer(minLength: 8)
            CountWheelPicker(value: value, range: range)
        }
        .padding(14)
        .cadenceCard()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func timeCard(_ title: String, minutes: Binding<Int>, seconds: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            MinuteSecondWheelPicker(minutes: minutes, seconds: seconds)
        }
        .padding(14)
        .cadenceCard()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Army / Navy / Air Force / Space Force / Coast Guard inputs

/// Event inputs for the non-USMC tests, laid out from the `BranchFitnessScoring` spec.
struct BranchEventInputs: View {
    let test: ServiceFitnessTestID
    let heightCm: Double
    @Binding var values: [String: Double]

    private var heightInches: Double { heightCm > 0 ? heightCm / 2.54 : 68 }

    var body: some View {
        VStack(spacing: 12) {
            ForEach(BranchFitnessScoring.spec(for: test)?.events ?? [], id: \.key) { event in
                VStack(alignment: .leading, spacing: 6) {
                    Text(event.key).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    control(for: event).tint(CadenceTheme.gold)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .cadenceCard()
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.horizontal, 24)
    }

    @ViewBuilder
    private func control(for event: BranchFitnessScoring.EventSpec) -> some View {
        let key = event.key
        let value = values[key] ?? 0
        switch event.measure {
        case .reps:
            CountWheelPicker(value: intBinding(key, step: 1), range: 0...150)
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .pounds:
            CountWheelPicker(value: intBinding(key, step: 10), range: 0...500, step: 10, unit: "lb")
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .holdSeconds, .timedSeconds:
            MinuteSecondWheelPicker(
                minutes: clockBinding(key, minutes: true),
                seconds: clockBinding(key, minutes: false)
            )
        case .passFail:
            Toggle("Completed", isOn: Binding(
                get: { (values[key] ?? 0) >= 1 },
                set: { values[key] = $0 ? 1 : 0 }
            ))
        case .waistToHeight:
            Stepper(
                String(format: "Waist %.1f in · WHtR %.2f", value * heightInches, value),
                value: Binding(
                    get: { ((values[key] ?? 0) * heightInches * 2).rounded() / 2 },
                    set: { values[key] = $0 / heightInches }
                ),
                in: 20...60,
                step: 0.5
            )
        }
    }

    /// Whole-number view of an event value, snapped to the wheel's step so a row is always selected.
    private func intBinding(_ key: String, step: Int) -> Binding<Int> {
        Binding(
            get: { Int(((values[key] ?? 0) / Double(step)).rounded()) * step },
            set: { values[key] = Double($0) }
        )
    }

    private func clockBinding(_ key: String, minutes: Bool) -> Binding<Int> {
        Binding(
            get: {
                let total = Int(values[key] ?? 0)
                return minutes ? total / 60 : total % 60
            },
            set: { newValue in
                let total = Int(values[key] ?? 0)
                values[key] = Double(minutes ? newValue * 60 + total % 60 : total / 60 * 60 + newValue)
            }
        )
    }
}
