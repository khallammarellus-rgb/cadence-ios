import SwiftUI

/// Run screen panel for workout format v2 (AMRAP, EMOM, for time, ladders, max sets): the step with its clock or
/// target, Done / Missed, the reps for a finished max set, and what's next. Clocks come from the end times in
/// `WorkoutStepState`, so the panel redraws on the run's 1 Hz live tick.
struct WorkoutStepPanel: View {
    let state: WorkoutStepState
    /// The run's active seconds (`RunTracker.elapsedSeconds`).
    let now: TimeInterval
    let isPaused: Bool
    let onAction: (WorkoutAction) -> Void

    @State private var reps = 10
    @State private var tapCount = 0

    var body: some View {
        VStack(spacing: 8) {
            currentRow
            if let entry = state.repEntry {
                repEntryRow(entry)
            }
            if state.canComplete || state.canMiss {
                actionRow
            }
            if let next = state.nextTitle {
                nextRow(next)
            }
        }
        .sensoryFeedback(.impact(flexibility: .soft, intensity: 0.7), trigger: tapCount)
        .onAppear { reps = state.repEntry?.suggested ?? reps }
        .onChange(of: state.repEntry) { _, entry in
            reps = entry?.suggested ?? reps
        }
    }

    private var currentRow: some View {
        HStack {
            Text(state.title)
                .font(.subheadline.weight(.bold))
            Spacer()
            Text(state.stepClock(at: now) ?? state.target)
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .foregroundStyle(state.isRest ? CadenceTheme.mutedText : CadenceTheme.gold)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.12))
        )
    }

    private func repEntryRow(_ entry: WorkoutRepEntry) -> some View {
        HStack(spacing: 10) {
            Text(entry.label)
                .font(.subheadline.weight(.semibold))
            Spacer()
            adjustButton("minus", label: "Fewer reps") { reps = max(0, reps - 1) }
            Text("\(reps)")
                .font(.title3.monospacedDigit().weight(.bold))
                .frame(minWidth: 40)
            adjustButton("plus", label: "More reps") { reps = min(WorkoutLimits.reps.upperBound, reps + 1) }
            Button("Save") {
                tapCount &+= 1
                onAction(.reps(reps))
            }
            .font(.subheadline.weight(.bold))
            .foregroundStyle(CadenceTheme.onPrimaryActionText)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(CadenceTheme.scarlet)
            .clipShape(Capsule())
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            if state.canMiss {
                actionButton("Missed", tint: CadenceTheme.danger, action: .miss)
            }
            if state.canComplete {
                actionButton("Done", tint: CadenceTheme.scarlet, label: CadenceTheme.onPrimaryActionText, action: .complete)
            }
        }
        .disabled(isPaused)
        .opacity(isPaused ? 0.4 : 1)
    }

    private func nextRow(_ title: String) -> some View {
        HStack {
            Text(title)
                .font(.caption.weight(.semibold))
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .opacity(0.45)
        .accessibilityLabel("Next: \(title)")
    }

    private func actionButton(_ title: String, tint: Color, label: Color = .white, action: WorkoutAction) -> some View {
        Button {
            tapCount &+= 1
            onAction(action)
        } label: {
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(label)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(tint)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func adjustButton(_ systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The whole format-v2 workout, for the run screen's expanded list.
struct WorkoutPlanList: View {
    let lines: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
    }
}
