import Foundation

/// Bridges workout format v2 and the original HIIT template (`HIITSegment` × rounds): old saves still open, and the
/// Set Workout HIIT editor can show any single block of plain timed or rep steps.
enum HIITFormat: String, CaseIterable, Identifiable {
    case rounds, amrap, emom, forTime

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rounds: return "Rounds"
        case .amrap: return "AMRAP"
        case .emom: return "EMOM"
        case .forTime: return "For Time"
        }
    }
}

/// What the Set Workout HIIT editor holds.
struct HIITEditorForm: Equatable {
    static let defaultCapSeconds = 12 * 60
    static let defaultEverySeconds = 60

    var format: HIITFormat
    var segments: [HIITSegment]
    var rounds: Int
    var capSeconds: Int
    var everySeconds: Int

    /// Rounds run on the segment engine, so there's no block for them.
    func block(_ steps: [WorkoutStep]) -> WorkoutBlock? {
        switch format {
        case .rounds: return nil
        case .amrap: return .amrap(capSeconds: capSeconds, steps: steps)
        case .emom: return .emom(everySeconds: everySeconds, rounds: rounds, steps: steps)
        case .forTime: return .forTime(rounds: rounds, capSeconds: capSeconds > 0 ? capSeconds : nil, steps: steps)
        }
    }
}

extension WorkoutStep {
    /// Same rule as `RunTracker.isRestSegment`: rest can't be skipped.
    private static let restTitles: Set<String> = ["rest", "recovery"]
    /// Keeps Apple Health's running / strength split right for converted steps.
    private static let runWords = ["run", "jog", "walk", "pace", "sprint", "stride"]

    init(segment: HIITSegment) {
        let lower = segment.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let seconds = WorkoutTarget.seconds(Int(segment.durationSeconds.rounded()))
        if Self.restTitles.contains(lower) {
            self.init(kind: .rest, title: segment.title, target: seconds)
        } else if segment.kind == .reps {
            self.init(kind: .exercise, title: segment.title, target: .reps(segment.repCount))
        } else {
            let isRun = Self.runWords.contains { lower.contains($0) }
            self.init(kind: isRun ? .run : .exercise, title: segment.title, target: seconds)
        }
    }

    /// The editor row this step becomes, or nil when it has no row form (max reps, distance, open…).
    var segment: HIITSegment? {
        switch target {
        case .seconds(let n):
            return HIITSegment(title: title, kind: .interval, durationSeconds: TimeInterval(n), isCustom: isCustomInEditor)
        case .reps(let n):
            return HIITSegment(title: title, kind: .reps, repCount: n, isCustom: isCustomInEditor)
        case .maxReps, .maxHold, .meters, .open:
            return nil
        }
    }

    /// The editor's built-in Run and Rest rows can't be renamed or deleted; everything else can.
    private var isCustomInEditor: Bool {
        !(title == "Run" || title == "Rest")
    }
}

extension WorkoutSpec {
    init(template: HIITWorkoutTemplate, title: String) {
        let steps = template.segments.map(WorkoutStep.init(segment:))
        self.init(title: title, tags: [.hiit], blocks: [.repeatRounds(rounds: template.rounds, blocks: [.steps(steps)])])
    }

    /// The editor form for one block of plain timed or rep steps; nil for ladders, max sets, several blocks…
    var editorForm: HIITEditorForm? {
        guard blocks.count == 1 else { return nil }
        return blocks.first?.editorForm
    }

    /// The spec the editor's AMRAP / EMOM / For Time formats run; nil for plain rounds (segment engine).
    static func fromEditor(_ form: HIITEditorForm, title: String) -> WorkoutSpec? {
        let steps = form.segments.map(WorkoutStep.init(segment:))
        guard !steps.isEmpty, let block = form.block(steps) else { return nil }
        return WorkoutSpec(title: title, tags: [.hiit], source: WorkoutSource(kind: .user), blocks: [block])
    }
}

extension WorkoutBlock {
    var editorForm: HIITEditorForm? {
        switch self {
        case .repeatRounds(let rounds, let blocks):
            guard blocks.count == 1, case .steps(let steps)? = blocks.first else { return nil }
            return Self.form(.rounds, steps, rounds: rounds)
        case .steps(let steps):
            return Self.form(.rounds, steps, rounds: 1)
        case .amrap(let cap, let steps):
            return Self.form(.amrap, steps, cap: cap)
        case .emom(let every, let rounds, let steps):
            return Self.form(.emom, steps, rounds: rounds, every: every)
        case .forTime(let rounds, let cap, let steps):
            return Self.form(.forTime, steps, rounds: rounds, cap: cap ?? 0)
        case .ladder, .maxSets, .setsUntilMissed:
            return nil
        }
    }

    private static func form(
        _ format: HIITFormat,
        _ steps: [WorkoutStep],
        rounds: Int = 8,
        cap: Int = HIITEditorForm.defaultCapSeconds,
        every: Int = HIITEditorForm.defaultEverySeconds
    ) -> HIITEditorForm? {
        let segments = steps.compactMap(\.segment)
        guard !segments.isEmpty, segments.count == steps.count else { return nil }
        return HIITEditorForm(format: format, segments: segments, rounds: rounds, capSeconds: cap, everySeconds: every)
    }
}
