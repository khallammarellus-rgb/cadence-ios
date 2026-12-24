import SwiftData
import SwiftUI

/// The workout builder's choices: styles, the session, format, minutes, focus,
/// level, equipment and no jumping. A style chip cycles on → occasional → off; the last style stays on.
struct WorkoutBuilderInputs: View {
    @Binding var request: WorkoutRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            CadenceTheme.sectionLabel("Styles")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(WorkoutSessionStyle.allCases) { style in
                        CadenceChip(title: chipTitle(style), isSelected: isPicked(style)) {
                            request.cycleStyle(style)
                        }
                        .accessibilityLabel(chipTitle(style))
                    }
                }
            }
            if request.styles.count > 1 {
                labeled("Session") { sessionPicker }
            }
            if request.likesCalisthenics || request.session == .calisthenics {
                labeled("Format") { formatPicker }
            }
            Stepper(value: $request.minutes, in: WorkoutRequest.minuteRange, step: 5) {
                labeled("Minutes") { Text("\(request.minutes)").foregroundStyle(CadenceTheme.gold) }
            }
            labeled("Focus") { focusPicker }
            Picker("Level", selection: $request.level) {
                ForEach(WorkoutLevel.allCases) { Text($0.displayName).tag($0) }
            }
            .pickerStyle(.segmented)
            CadenceTheme.sectionLabel("Equipment")
            HStack(spacing: 8) {
                ForEach(WorkoutEquipment.choices, id: \.rawValue) { item in
                    CadenceChip(title: item.displayName, isSelected: request.equipment.contains(item)) {
                        request.equipment.formSymmetricDifference(item)
                    }
                }
            }
            Toggle("No Jumping", isOn: $request.noJumping)
                .tint(CadenceTheme.tint)
                .foregroundStyle(.white)
        }
    }

    private var sessionPicker: some View {
        Picker("Session", selection: $request.session) {
            Text("Auto").tag(WorkoutSessionStyle?.none)
            ForEach(request.styles, id: \.style) { pick in
                Text(pick.style.displayName).tag(WorkoutSessionStyle?.some(pick.style))
            }
        }
        .pickerStyle(.menu)
        .tint(CadenceTheme.gold)
    }

    private var formatPicker: some View {
        Picker("Format", selection: $request.format) {
            ForEach(WorkoutFormatChoice.allCases) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.menu)
        .tint(CadenceTheme.gold)
    }

    private var focusPicker: some View {
        Picker("Focus", selection: $request.focus) {
            ForEach(WorkoutFocus.allCases) { Text($0.displayName).tag($0) }
        }
        .pickerStyle(.menu)
        .tint(CadenceTheme.gold)
    }

    private func labeled<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Spacer(minLength: 8)
            value()
        }
    }

    private func isPicked(_ style: WorkoutSessionStyle) -> Bool {
        request.styles.contains { $0.style == style }
    }

    private func chipTitle(_ style: WorkoutSessionStyle) -> String {
        let occasional = request.styles.contains { $0.style == style && $0.occasional }
        return occasional ? "\(style.displayName) · Occasional" : style.displayName
    }
}

extension WorkoutEquipment {
    /// The builder's equipment chips, in order.
    static let choices: [WorkoutEquipment] = [.pullUpBar, .bench, .weights]

    var displayName: String {
        switch self {
        case .pullUpBar: return "Pull-up Bar"
        case .bench: return "Bench or Box"
        default: return "Weights"
        }
    }
}

/// The builder's known maxes: the latest fitness test result per move from the last 6 weeks (older is stale,
/// and missing ones aren't guessed). Timed tests (1- or 2-minute push-ups) stand in for a max set.
enum WorkoutBuilderMaxes {
    static func recent(in context: ModelContext, now: Date = .now) -> [String: Int] {
        let cutoff = now.addingTimeInterval(-42 * 86_400)
        var descriptor = FetchDescriptor<FitnessTestLog>(predicate: #Predicate { $0.testedAt >= cutoff })
        descriptor.sortBy = [SortDescriptor(\.testedAt, order: .reverse)]
        descriptor.fetchLimit = 20
        let logs = (try? context.fetch(descriptor)) ?? []
        // Oldest first, so a newer test's number replaces an older one.
        return logs.reversed().reduce(into: [:]) { maxes, log in
            maxes.merge(values(in: log)) { _, newer in newer }
        }
    }

    private static func values(in log: FitnessTestLog) -> [String: Int] {
        var found: [String: Int] = [:]
        if let pullUps = log.pullUps { found["pullup"] = pullUps }
        if let plank = log.plankSeconds { found["plank"] = Int(plank) }
        for (event, value) in log.eventValues {
            guard let id = catalogID(forEvent: event) else { continue }
            found[id] = max(found[id] ?? 0, Int(value))
        }
        return found
    }

    /// "Push-Ups (2 min)" → "pushup"; nil for runs and everything else.
    private static func catalogID(forEvent event: String) -> String? {
        let name = event.lowercased()
        if name.contains("hand-release") { return "hrpush" }
        if name.contains("push-up") { return "pushup" }
        if name.contains("pull-up") { return "pullup" }
        if name.contains("chin-up") { return "chinup" }
        if name.contains("sit-up") || name.contains("curl-up") { return "situp" }
        return name.contains("plank") ? "plank" : nil
    }
}
