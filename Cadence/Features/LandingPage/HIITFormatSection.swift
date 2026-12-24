import SwiftUI

/// Set Workout → HIIT: how the step list repeats. Rounds keep the original segment engine; AMRAP, EMOM and For Time
/// run on `WorkoutExecutor`.
struct HIITFormatSection: View {
    @Binding var format: HIITFormat
    @Binding var capMinutesText: String
    @Binding var everySecondsText: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CadenceTheme.sectionLabel("Format")
            Picker("Format", selection: $format) {
                ForEach(HIITFormat.allCases) { option in
                    Text(option.displayName).tag(option)
                }
            }
            .pickerStyle(.segmented)

            switch format {
            case .rounds:
                EmptyView()
            case .amrap, .forTime:
                NumericField(label: "Time Cap", unit: "min", text: $capMinutesText, allowsDecimal: false)
            case .emom:
                NumericField(label: "Every", unit: "sec", text: $everySecondsText, allowsDecimal: false)
            }
        }
    }
}

/// Set Workout → HIIT when the loaded workout has no row form (a ladder, max sets, several parts).
struct LoadedWorkoutCard: View {
    let spec: WorkoutSpec
    let onClear: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            CadenceTheme.sectionLabel(spec.title)
            ForEach(Array(spec.planLines().enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: onClear) {
                Text("Clear")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            .accessibilityLabel("Clear \(spec.title)")
        }
        .padding(12)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
    }
}
