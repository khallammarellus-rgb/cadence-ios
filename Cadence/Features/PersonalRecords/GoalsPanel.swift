import SwiftData
import SwiftUI

struct GoalsPanel: View {
    let profile: UserProfile
    let sessions: [RunSession]
    let fitnessLogs: [FitnessTestLog]
    let onDismiss: () -> Void

    @Environment(\.modelContext) private var modelContext
    @Query(sort: \UserGoal.updatedAt, order: .reverse) private var allGoals: [UserGoal]

    @State private var draft = GoalsDraft()
    @State private var mode: Mode = .list
    @State private var goalPendingDelete: UserGoal?

    private enum Mode: Equatable {
        case list
        case addChoice
        case editFitness
        case editPersonal
    }

    private var activeGoals: [UserGoal] {
        allGoals.filter { $0.status == .active }
    }

    private var achievedGoals: [UserGoal] {
        allGoals.filter { $0.status == .achieved }.prefix(5).map { $0 }
    }

    /// Root list uses vertical dismiss; nested steps use horizontal so the panel does not stick off-screen.
    private var panelDismissStyle: PanelDismissStyle {
        mode == .list ? .vertical : .horizontal
    }

    var body: some View {
        SlideUpPanel(
            title: panelTitle,
            subtitle: panelSubtitle,
            dismissStyle: panelDismissStyle,
            onBack: backAction
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing) {
                    switch mode {
                    case .list:
                        listContent
                    case .addChoice:
                        GoalsChoiceView(
                            draft: $draft,
                            allowSkipNote: false,
                            onSelectFitness: {
                                draft.includeFitnessTest = true
                                draft.includePersonal = false
                                draft.ensureEventSplit()
                                mode = .editFitness
                            },
                            onSelectPersonal: {
                                draft.includePersonal = true
                                draft.includeFitnessTest = false
                                mode = .editPersonal
                            }
                        )
                        .padding(.horizontal, 20)
                    case .editFitness:
                        FitnessTestGoalEditorView(
                            draft: $draft,
                            branch: profile.serviceBranch,
                            gender: profile.gender,
                            birthYear: profile.birthYear
                        )
                        .padding(.horizontal, 20)
                        editorSaveBar()
                    case .editPersonal:
                        PersonalGoalEditorView(
                            draft: $draft,
                            gender: profile.gender,
                            birthYear: profile.birthYear
                        )
                        .padding(.horizontal, 20)
                        editorSaveBar()
                    }
                }
                .padding(.top, 4)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear {
            // Only seed draft when first opening the panel (list). Do not reset while editing.
            if mode == .list {
                draft = GoalsDraft.from(profile: profile)
            }
            for g in activeGoals {
                GoalProgressService.applyAchievementIfNeeded(
                    goal: g,
                    sessions: sessions,
                    fitnessLogs: fitnessLogs
                )
            }
            try? modelContext.save()
        }
        .alert("Remove this goal?", isPresented: Binding(
            get: { goalPendingDelete != nil },
            set: { if !$0 { goalPendingDelete = nil } }
        )) {
            Button("Remove", role: .destructive) {
                if let g = goalPendingDelete {
                    g.status = .abandoned
                    g.updatedAt = .now
                    try? modelContext.save()
                }
                goalPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { goalPendingDelete = nil }
        } message: {
            Text("This removes the goal from your active list. You can add a new one anytime.")
        }
    }

    private var panelTitle: String {
        switch mode {
        case .list: "Goals"
        case .addChoice: "Add Goal"
        case .editFitness: "Fitness Test Goal"
        case .editPersonal: "Personal Goal"
        }
    }

    private var panelSubtitle: String? {
        switch mode {
        case .list: "Track fitness test and personal goals"
        case .addChoice: "Choose what to set up"
        case .editFitness, .editPersonal: nil
        }
    }

    private func backAction() {
        UIApplication.shared.dismissKeyboard()
        switch mode {
        case .list:
            onDismiss()
        case .addChoice:
            mode = .list
            draft = GoalsDraft.from(profile: profile)
        case .editFitness, .editPersonal:
            mode = .addChoice
        }
    }

    // MARK: - List

    private var listContent: some View {
        VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing) {
            Button {
                draft = GoalsDraft.from(profile: profile)
                mode = .addChoice
            } label: {
                Label("Add Goal", systemImage: "plus.circle.fill")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
            }
            .buttonStyle(CadencePrimaryButtonStyle())
            .padding(.horizontal, 20)

            if activeGoals.isEmpty {
                emptyState
                    .padding(.horizontal, 20)
            } else {
                ForEach(activeGoals) { goal in
                    goalCard(goal)
                        .padding(.horizontal, 20)
                }
            }

            if !achievedGoals.isEmpty {
                Text("Recently achieved")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(CadenceTheme.mutedText)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                ForEach(achievedGoals) { goal in
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(CadenceTheme.gold)
                        Text(goal.title)
                            .foregroundStyle(.white)
                        Spacer()
                    }
                    .padding(16)
                    .frame(minHeight: 44)
                    .cadenceCard(bezelDepth: false)
                    .padding(.horizontal, 20)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "flag.checkered")
                .font(.largeTitle)
                .foregroundStyle(CadenceTheme.tint)
                .accessibilityHidden(true)
            Text("No goals yet")
                .font(.headline)
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .cadenceCard(bezelDepth: false)
    }

    private func goalCard(_ goal: UserGoal) -> some View {
        let progress = GoalProgressService.progress(
            for: goal,
            sessions: sessions,
            fitnessLogs: fitnessLogs
        )

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(goal.kind.isPersonal ? "Personal · \(goal.kind.displayName)" : "Fitness Test")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(CadenceTheme.tint)
                    Text(goal.title)
                        .font(.headline)
                        .foregroundStyle(.white)
                }
                Spacer()
                Button(role: .destructive) {
                    goalPendingDelete = goal
                } label: {
                    Image(systemName: "trash")
                        .foregroundStyle(CadenceTheme.mutedText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove goal")
            }

            ProgressView(value: progress.fraction)
                .tint(CadenceTheme.tint)

            HStack {
                Text("\(progress.currentLabel) / \(progress.targetLabel)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(CadenceTheme.mutedText)
                Spacer()
                Text(progress.detail)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                    .multilineTextAlignment(.trailing)
            }

            if let userDate = goal.userTargetDate {
                Text("Your date: \(userDate.formatted(date: .abbreviated, time: .omitted))")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
            }
            if let cadence = goal.cadenceExpectedDate {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Cadence expected")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CadenceTheme.mutedText)
                    Text(cadence.formatted(date: .abbreviated, time: .omitted))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                }
                .padding(.top, 2)
            }
            if goal.aggressiveMode {
                Text("Aggressive timeline vs Cadence estimate")
                    .font(.footnote)
                    .foregroundStyle(CadenceTheme.gold)
            }

            if !goal.milestones.isEmpty {
                DisclosureGroup("Milestones") {
                    ForEach(goal.milestones) { m in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Week \(m.weekOffset): \(m.metric) → \(m.target)")
                                .font(.footnote)
                                .foregroundStyle(.white)
                            Text(m.note)
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .foregroundStyle(CadenceTheme.mutedText)
            }

            if goal.kind == .fitnessTest, !goal.eventTargets.isEmpty {
                DisclosureGroup("Event targets (\(goal.fitnessTestType.map(ServiceFitnessTestCatalog.standardsSource) ?? "MCO 6100.13A"))") {
                    ForEach(goal.eventTargets.keys.sorted(), id: \.self) { key in
                        HStack {
                            Text(key)
                            Spacer()
                            Text(goal.eventTargets[key] ?? "")
                                .foregroundStyle(CadenceTheme.tint)
                        }
                        .font(.footnote)
                        .foregroundStyle(.white)
                    }
                }
                .foregroundStyle(CadenceTheme.mutedText)
            }
        }
        .padding(16)
        .cadenceCard(bezelDepth: false)
    }

    // MARK: - Save

    private func editorSaveBar() -> some View {
        Button("Save Goal") {
            UIApplication.shared.dismissKeyboard()
            GoalPersistence.saveDraft(draft, profile: profile, context: modelContext)
            mode = .list
            draft = GoalsDraft.from(profile: profile)
        }
        .buttonStyle(CadencePrimaryButtonStyle())
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}
