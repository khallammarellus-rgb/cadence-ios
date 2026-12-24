import SwiftUI

/// Optional onboarding step: Fitness Test Goal, Personal Goal, or skip (nil goals).
struct GoalsStep: View {
    @Binding var draft: GoalsDraft
    let serviceBranch: ServiceBranch
    let gender: Gender
    let birthYear: Int

    @State private var phase: Phase = .choice

    private enum Phase {
        case choice
        case fitness
        case personal
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch phase {
                case .choice:
                    // Brand-styled stand-in for GoalsChoiceView, which Records shares and keeps branch-skinned.
                    OnboardingTitle(title: "Set a goal")
                    goalTypeButton(
                        title: "Fitness test goal",
                        systemImage: "medal"
                    ) {
                        draft.includeFitnessTest = true
                        draft.includePersonal = false
                        draft.ensureEventSplit()
                        phase = .fitness
                    }
                    goalTypeButton(
                        title: "Personal goal",
                        systemImage: "figure.run"
                    ) {
                        draft.includePersonal = true
                        draft.includeFitnessTest = false
                        phase = .personal
                    }
                    capabilitySection
                        .padding(.top, 4)
                case .fitness:
                    FitnessTestGoalEditorView(
                        draft: $draft,
                        branch: serviceBranch,
                        gender: gender,
                        birthYear: birthYear
                    )
                case .personal:
                    PersonalGoalEditorView(
                        draft: $draft,
                        gender: gender,
                        birthYear: birthYear
                    )
                }

                if phase != .choice {
                    Button {
                        phase = .choice
                    } label: {
                        Text("Back to goal types")
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                    }
                    .foregroundStyle(OnboardingTheme.muted)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Baseline answers (was its own onboarding step). "Not sure" avoids a switch-then-enter hop
    /// and leaves the value nil, so nothing is assumed.
    private var capabilitySection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("KNOW YOUR NUMBERS?")
                .font(OnboardingTheme.title(size: 15))
                .tracking(3)
                .foregroundStyle(OnboardingTheme.sand)
                .accessibilityAddTraits(.isHeader)

            menuRow("Fastest mile", selection: fastestMileBinding, options: Self.paceOptions) { Self.clock($0) }
            menuRow("Steady distance", selection: steadyDistanceBinding, options: Self.distanceOptions) {
                String(format: "%.1f mi", $0)
            }
            if draft.knowsMaxDistance {
                menuRow("At pace", selection: steadyPaceBinding, options: Self.paceOptions) { "\(Self.clock($0)) /mi" }
            }
        }
        .onboardingCard()
    }

    private func goalTypeButton(
        title: String,
        systemImage: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title3)
                    .foregroundStyle(OnboardingTheme.alert)
                    .frame(width: 44, height: 44)
                    .background(OnboardingTheme.scarlet.opacity(0.18))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                    .foregroundStyle(OnboardingTheme.spaceWhite)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(OnboardingTheme.muted)
                    .accessibilityHidden(true)
            }
            .onboardingCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func menuRow<Value: Hashable>(
        _ label: String,
        selection: Binding<Value?>,
        options: [Value],
        format: @escaping (Value) -> String
    ) -> some View {
        HStack {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(OnboardingTheme.spaceWhite)
            Spacer()
            Picker(label, selection: selection) {
                Text("Not sure").tag(Value?.none)
                ForEach(options, id: \.self) { option in
                    Text(format(option)).tag(Value?.some(option))
                }
            }
            .pickerStyle(.menu)
            .tint(OnboardingTheme.sand)
        }
        .frame(minHeight: 44)
    }

    private static let paceOptions: [Int] = Array(stride(from: 240, through: 900, by: 15))
    private static let distanceOptions: [Double] = Array(stride(from: 1.0, through: 13.1, by: 0.5)) + [13.1]

    private static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private var fastestMileBinding: Binding<Int?> {
        Binding(
            get: { draft.knowsFastestMile ? draft.fastestMileMinutes * 60 + draft.fastestMileSeconds : nil },
            set: { value in
                draft.knowsFastestMile = value != nil
                if let value {
                    draft.fastestMileMinutes = value / 60
                    draft.fastestMileSeconds = value % 60
                }
            }
        )
    }

    private var steadyDistanceBinding: Binding<Double?> {
        Binding(
            get: { draft.knowsMaxDistance ? draft.maxDistanceMiles : nil },
            set: { value in
                draft.knowsMaxDistance = value != nil
                if let value { draft.maxDistanceMiles = value }
            }
        )
    }

    private var steadyPaceBinding: Binding<Int?> {
        Binding(
            get: { draft.maxDistancePaceMinutes * 60 + draft.maxDistancePaceSeconds },
            set: { value in
                guard let value else { return }
                draft.maxDistancePaceMinutes = value / 60
                draft.maxDistancePaceSeconds = value % 60
            }
        )
    }
}
