import SwiftData
import SwiftUI

struct FitnessTestLogSheet: View {
    let profile: UserProfile
    let testType: FitnessTestType

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var testedAt = Date()
    @State private var notes = ""

    // PFT
    @State private var pullUps = 15
    @State private var plankMinutes = 2
    @State private var plankSeconds = 0
    @State private var runMinutes = 24
    @State private var runSeconds = 0

    // CFT
    @State private var mtcMinutes = 3
    @State private var mtcSeconds = 30
    @State private var ammoCanLifts = 45
    @State private var mufMinutes = 3
    @State private var mufSeconds = 15

    @State private var previewResult: FitnessTestResult?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    DatePicker("Test Date", selection: $testedAt, displayedComponents: .date)
                        .tint(CadenceTheme.gold)

                    if testType == .pft {
                        pftInputs
                    } else {
                        cftInputs
                    }

                    if let previewResult {
                        resultCard(previewResult)
                    }

                    TextField("Notes (optional)", text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                        .padding(12)
                        .background(.ultraThinMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .padding(20)
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Log \(testType.displayName)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(previewResult == nil)
                }
            }
            .onAppear { recalculate() }
            .onChange(of: pullUps) { _, _ in recalculate() }
            .onChange(of: plankMinutes) { _, _ in recalculate() }
            .onChange(of: plankSeconds) { _, _ in recalculate() }
            .onChange(of: runMinutes) { _, _ in recalculate() }
            .onChange(of: runSeconds) { _, _ in recalculate() }
            .onChange(of: mtcMinutes) { _, _ in recalculate() }
            .onChange(of: mtcSeconds) { _, _ in recalculate() }
            .onChange(of: ammoCanLifts) { _, _ in recalculate() }
            .onChange(of: mufMinutes) { _, _ in recalculate() }
            .onChange(of: mufSeconds) { _, _ in recalculate() }
        }
    }

    private var pftInputs: some View {
        VStack(alignment: .leading, spacing: 16) {
            stepperRow("Pull-Ups", value: $pullUps, range: 0...30)
            timeRow(title: "Plank", minutes: $plankMinutes, seconds: $plankSeconds)
            timeRow(title: "3-Mile Run", minutes: $runMinutes, seconds: $runSeconds)
        }
    }

    private var cftInputs: some View {
        VStack(alignment: .leading, spacing: 16) {
            timeRow(title: "Movement to Contact (880 yd)", minutes: $mtcMinutes, seconds: $mtcSeconds)
            stepperRow("Ammo Can Lifts", value: $ammoCanLifts, range: 0...100)
            timeRow(title: "Maneuver Under Fire", minutes: $mufMinutes, seconds: $mufSeconds)
        }
    }

    private func stepperRow(_ title: String, value: Binding<Int>, range: ClosedRange<Int>) -> some View {
        HStack {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Spacer(minLength: 8)
            CountWheelPicker(value: value, range: range)
        }
        .cadenceCard()
    }

    private func timeRow(title: String, minutes: Binding<Int>, seconds: Binding<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            MinuteSecondWheelPicker(minutes: minutes, seconds: seconds)
        }
        .cadenceCard()
    }

    private func resultCard(_ result: FitnessTestResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Estimated Score")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                Text("\(result.totalScore)")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(CadenceTheme.gold)
            }

            Text(result.classification.rawValue)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(classificationColor(result.classification))

            ForEach(result.eventScores.sorted(by: { $0.key < $1.key }), id: \.key) { event, score in
                HStack {
                    Text(event)
                        .foregroundStyle(CadenceTheme.mutedText)
                    Spacer()
                    Text("\(score) pts")
                        .foregroundStyle(.white)
                }
                .font(.caption)
            }

        }
        .cadenceCard()
    }

    private func classificationColor(_ classification: FitnessClass) -> Color {
        switch classification {
        case .first: CadenceTheme.gold
        case .second: CadenceTheme.tint
        case .third: CadenceTheme.mutedText
        case .unqualified: CadenceTheme.tint.opacity(0.7)
        }
    }

    private func recalculate() {
        if testType == .pft {
            previewResult = PFTCFTScoring.scorePFT(
                pullUps: pullUps,
                plankSeconds: TimeInterval(plankMinutes * 60 + plankSeconds),
                threeMileRunSeconds: TimeInterval(runMinutes * 60 + runSeconds),
                gender: profile.gender,
                birthYear: profile.birthYear
            )
        } else {
            previewResult = PFTCFTScoring.scoreCFT(
                movementToContactSeconds: TimeInterval(mtcMinutes * 60 + mtcSeconds),
                ammoCanLifts: ammoCanLifts,
                maneuverUnderFireSeconds: TimeInterval(mufMinutes * 60 + mufSeconds),
                gender: profile.gender,
                birthYear: profile.birthYear
            )
        }
    }

    private func save() {
        guard let previewResult else { return }

        let log: FitnessTestLog
        if testType == .pft {
            log = FitnessTestLog(
                testType: .pft,
                testedAt: testedAt,
                totalScore: previewResult.totalScore,
                classification: previewResult.classification,
                notes: notes,
                pullUps: pullUps,
                plankSeconds: TimeInterval(plankMinutes * 60 + plankSeconds),
                threeMileRunSeconds: TimeInterval(runMinutes * 60 + runSeconds)
            )
        } else {
            log = FitnessTestLog(
                testType: .cft,
                testedAt: testedAt,
                totalScore: previewResult.totalScore,
                classification: previewResult.classification,
                notes: notes,
                movementToContactSeconds: TimeInterval(mtcMinutes * 60 + mtcSeconds),
                ammoCanLifts: ammoCanLifts,
                maneuverUnderFireSeconds: TimeInterval(mufMinutes * 60 + mufSeconds)
            )
        }

        modelContext.insert(log)
        try? modelContext.save()
        dismiss()
    }
}