import SwiftData
import SwiftUI

/// Set Workout → HIIT → Build a Workout: pick styles, format, time,
/// focus, level and equipment; `WorkoutGenerator` builds the workout; Regenerate moves to the next seed and any move
/// can be made easier, harder or swapped. Save keeps it as a `SavedWorkout`, which can run, go out as a
/// `cadence://workout` link or be sent to a unit; Use Now puts it straight into Set Workout.
struct WorkoutBuilderButton: View {
    /// Loads the workout into Set Workout.
    let onUse: (WorkoutSpec) -> Void

    @State private var showBuilder = false

    var body: some View {
        Button {
            showBuilder = true
        } label: {
            Label("Build a Workout", systemImage: "wand.and.stars")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(CadenceSecondaryButtonStyle())
        .sheet(isPresented: $showBuilder) {
            WorkoutBuilderView { spec in
                showBuilder = false
                onUse(spec)
            }
        }
    }
}

struct WorkoutBuilderView: View {
    let onUse: (WorkoutSpec) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Organization.name) private var organizations: [Organization]
    /// The choices, kept between visits (not the seed or maxes).
    @AppStorage("workoutBuilderRequest") private var storedRequest = ""

    @State private var request = WorkoutRequest()
    @State private var spec: WorkoutSpec?
    @State private var rows: [WorkoutOutlineRow] = []
    @State private var changes: [String: [WorkoutMoveChange]] = [:]
    @State private var title = ""
    @State private var issue: String?
    @State private var saved: SavedWorkout?
    @State private var organizerUnits: [WorkoutUnit] = []
    @State private var openRow: WorkoutOutlineRow?
    @State private var started = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CadenceTheme.standardSpacing) {
                    WorkoutBuilderInputs(request: $request)
                    workoutCard
                    actions
                }
                .padding(20)
            }
            .navigationTitle("Build a Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                }
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .task { start() }
            .onChange(of: request) { _, _ in rebuild() }
            .sheet(item: $openRow) { row in
                moveSheet(for: row)
            }
        }
    }

    // MARK: - Workout

    private var workoutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            CadenceTheme.sectionLabel("Workout")
            if let issue {
                Text(issue)
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
            } else {
                TextField("Title", text: $title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .disabled(saved != nil)
                Text(estimateText)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                ForEach(rows) { row in
                    WorkoutBuilderRow(row: row) { openRow = row }
                }
            }
            Button {
                request.seed &+= 1
            } label: {
                Label("Regenerate", systemImage: "arrow.triangle.2.circlepath")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            .padding(.top, 6)
        }
        .padding(12)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous))
    }

    private var estimateText: String {
        let seconds = spec.map { WorkoutTimeEstimate.seconds($0) } ?? 0
        return "≈ \(Int((Double(seconds) / 60).rounded())) min"
    }

    @ViewBuilder
    private var actions: some View {
        if spec != nil {
            Button(saved == nil ? "Save" : "Saved") { save() }
                .buttonStyle(CadencePrimaryButtonStyle())
                .frame(maxWidth: .infinity)
                .disabled(saved != nil)
            Button {
                use()
            } label: {
                Label("Use Now", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
            if let saved {
                ShareToCadenceLink(workout: saved)
                if !organizerUnits.isEmpty {
                    SendToUnitSection(workout: saved, units: organizerUnits)
                }
            }
        }
    }

    private func moveSheet(for row: WorkoutOutlineRow) -> some View {
        // The row at that place now, so the sheet follows its own changes.
        let current = currentRow(at: row.path) ?? row
        return WorkoutMoveSheet(
            row: current,
            move: ExerciseCatalog.exercise(current.exerciseID),
            available: changes[current.id] ?? []
        ) { change in
            apply(change, at: current)
        }
    }

    private func currentRow(at path: [Int]) -> WorkoutOutlineRow? {
        rows.first { $0.path == path && !$0.isHeader }
    }

    // MARK: - Building

    private func start() {
        guard !started else { return }
        started = true
        var loaded = WorkoutRequest.stored(storedRequest) ?? WorkoutRequest()
        loaded.seed = WorkoutRequest.daySeed(for: .now)
        loaded.maxes = WorkoutBuilderMaxes.recent(in: modelContext)
        request = loaded
        rebuild()
        organizerUnits = WorkoutUnit.mine(in: modelContext, organizations: organizations).filter(\.isOrganizer)
    }

    private func rebuild() {
        storedRequest = request.storedJSON ?? storedRequest
        saved = nil
        switch WorkoutGenerator.generate(request) {
        case .success(let built):
            show(built)
            title = built.title
            issue = nil
        case .failure(let problem):
            spec = nil
            rows = []
            issue = problem.message
        }
    }

    private func show(_ built: WorkoutSpec) {
        spec = built
        rows = built.outlineRows()
        changes = built.availableChanges(within: request)
    }

    private func apply(_ change: WorkoutMoveChange, at row: WorkoutOutlineRow) {
        guard let changed = spec?.changingMove(at: row.path, change, within: request) else { return }
        show(changed)
        saved = nil
    }

    /// The workout as shown, with the title as edited.
    private var finished: WorkoutSpec? {
        guard var spec else { return nil }
        let edited = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !edited.isEmpty {
            spec.title = WorkoutLimits.text(edited)
        }
        return spec
    }

    private func save() {
        guard let workout = finished, let json = workout.encodedJSON() else { return }
        let author = WorkoutUnit.senderName(in: modelContext, fallback: "You")
        let row = SavedWorkout(title: workout.title, authorDisplayName: author, mode: .hiit, configJSON: json)
        modelContext.insert(row)
        try? modelContext.save()
        saved = row
    }

    private func use() {
        guard let workout = finished else { return }
        onUse(workout)
    }
}

/// One line of the workout. A line with a catalog move opens its sheet (cue, easier, harder, swap) from the gold ⓘ.
struct WorkoutBuilderRow: View {
    let row: WorkoutOutlineRow
    let onOpen: () -> Void

    var body: some View {
        Group {
            if row.exerciseID != nil {
                Button(action: onOpen) { line }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows how to do it and lets you change it")
            } else {
                line
            }
        }
        .padding(.leading, CGFloat(row.depth) * 16)
        .padding(.top, row.startsBlock ? 8 : 0)
    }

    private var line: some View {
        HStack(spacing: 8) {
            Text(row.text)
                .font(row.isHeader ? .subheadline.weight(.bold) : .subheadline)
                .foregroundStyle(row.isHeader ? CadenceTheme.gold : .white)
                .frame(maxWidth: .infinity, alignment: .leading)
            if row.exerciseID != nil {
                Image(systemName: "info.circle")
                    .foregroundStyle(CadenceTheme.gold)
            }
        }
        .contentShape(Rectangle())
    }
}

/// A move's cue, and Easier / Harder / Swap when there's something to change it to.
struct WorkoutMoveSheet: View {
    let row: WorkoutOutlineRow
    let move: CatalogExercise?
    let available: [WorkoutMoveChange]
    let onChange: (WorkoutMoveChange) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text(row.text)
                    .font(.headline)
                    .foregroundStyle(.white)
                if let move {
                    Text(move.cue)
                        .font(.body)
                        .foregroundStyle(CadenceTheme.mutedText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !available.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(WorkoutMoveChange.allCases) { change in
                            Button(change.displayName) { onChange(change) }
                                .buttonStyle(CadenceSecondaryButtonStyle())
                                .disabled(!available.contains(change))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle(move?.name ?? "Move")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
