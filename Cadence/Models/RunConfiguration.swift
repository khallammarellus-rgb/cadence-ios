import Foundation
import CoreLocation

struct HIITSegment: Identifiable, Equatable, Codable {
    var id = UUID()
    var title: String
    var kind: HIITSegmentKind = .interval
    var durationSeconds: TimeInterval = 60
    var repCount: Int = 10
    var autoAdvanceOnComplete: Bool = false
    var isCustom: Bool = false

    static func defaultRun(seconds: TimeInterval = 120) -> HIITSegment {
        HIITSegment(title: "Run", kind: .interval, durationSeconds: seconds, isCustom: false)
    }

    static func defaultRest(seconds: TimeInterval = 60) -> HIITSegment {
        HIITSegment(title: "Rest", kind: .interval, durationSeconds: seconds, isCustom: false)
    }
}

/// Planned HIIT template for recycle / share — **not** what the user completed mid-run.
/// Encoded into `RunSession.workoutConfigJSON` and `SavedWorkout.configJSON`.
struct HIITWorkoutTemplate: Codable, Equatable {
    var segments: [HIITSegment]
    var rounds: Int

    init(segments: [HIITSegment], rounds: Int) {
        self.segments = segments
        self.rounds = max(1, rounds)
    }

    init(from configuration: RunConfiguration) {
        self.segments = configuration.hiitSegments
        self.rounds = max(1, configuration.hiitRounds ?? 8)
    }

    /// Encode as JSON string. Prefer this over a bare segment array.
    func encodeJSON() -> String? {
        RunSession.encodeJSON(self)
    }

    /// Decode new template format, or legacy bare `[HIITSegment]` array.
    static func decode(from json: String?) -> HIITWorkoutTemplate? {
        guard let json, !json.isEmpty else { return nil }
        if let template: HIITWorkoutTemplate = RunSession.decodeJSON(json) {
            return template
        }
        if let segments: [HIITSegment] = RunSession.decodeJSON(json) {
            return HIITWorkoutTemplate(segments: segments, rounds: 8)
        }
        return nil
    }

    func planLines() -> [String] {
        var lines: [String] = []
        if rounds > 1 {
            lines.append("Rounds: \(rounds)")
        }
        for (i, segment) in segments.enumerated() {
            switch segment.kind {
            case .interval:
                let m = Int(segment.durationSeconds) / 60
                let s = Int(segment.durationSeconds) % 60
                lines.append(String(format: "%d. %@ — %d:%02d", i + 1, segment.title, m, s))
            case .reps:
                lines.append("\(i + 1). \(segment.title) — \(segment.repCount) reps")
            }
        }
        return lines
    }
}

/// Small labeled examples for Set Workout. Not a licensed catalog. Heavy demo stays in Cadence Delta.
/// Cadence-written, using general training structures only.
struct ExampleWorkout: Identifiable, Equatable {
    let id: String
    let title: String
    let summary: String
    let spec: WorkoutSpec
}

enum ExampleWorkoutCatalog {
    static let workouts: [ExampleWorkout] = roundExamples + formatExamples

    private static let roundExamples: [ExampleWorkout] = [
        ExampleWorkout(
            id: "example-30-30",
            title: "30/30 Intervals",
            summary: "Hard 30s · easy 30s · 8 rounds",
            spec: WorkoutSpec(
                template: HIITWorkoutTemplate(
                    segments: [
                        HIITSegment(title: "Warm-up", kind: .interval, durationSeconds: 120),
                        HIITSegment(title: "Hard Effort", kind: .interval, durationSeconds: 30),
                        HIITSegment(title: "Easy Jog", kind: .interval, durationSeconds: 30),
                        HIITSegment(title: "Cool-down", kind: .interval, durationSeconds: 90)
                    ],
                    rounds: 8
                ),
                title: "30/30 Intervals"
            )
        ),
        ExampleWorkout(
            id: "example-walk-run-20",
            title: "Walk-Run 20",
            summary: "Beginner walk/jog · 20 minutes",
            spec: WorkoutSpec(
                template: HIITWorkoutTemplate(
                    segments: [
                        HIITSegment(title: "Walk", kind: .interval, durationSeconds: 90),
                        HIITSegment(title: "Jog", kind: .interval, durationSeconds: 60)
                    ],
                    rounds: 8
                ),
                title: "Walk-Run 20"
            )
        ),
        ExampleWorkout(
            id: "example-run-rest",
            title: "Run / Rest",
            summary: "2 min run · 1 min rest · 8 rounds",
            spec: WorkoutSpec(
                template: HIITWorkoutTemplate(
                    segments: [
                        HIITSegment.defaultRun(seconds: 120),
                        HIITSegment.defaultRest(seconds: 60)
                    ],
                    rounds: 8
                ),
                title: "Run / Rest"
            )
        )
    ]

    private static let formatExamples: [ExampleWorkout] = [
        ExampleWorkout(
            id: "example-amrap-12",
            title: "AMRAP 12",
            summary: "12 min · push-ups, squats, sit-ups, burpees",
            spec: WorkoutSpec(
                title: "AMRAP 12",
                tags: [.hiit, .calisthenics],
                source: WorkoutSource(kind: .cadence),
                blocks: [.amrap(capSeconds: 720, steps: [
                    WorkoutStep(kind: .exercise, title: "Push-ups", target: .reps(10)),
                    WorkoutStep(kind: .exercise, title: "Air Squats", target: .reps(15)),
                    WorkoutStep(kind: .exercise, title: "Sit-ups", target: .reps(15)),
                    WorkoutStep(kind: .exercise, title: "Burpees", target: .reps(5))
                ])]
            )
        ),
        ExampleWorkout(
            id: "example-emom-10",
            title: "EMOM 10",
            summary: "10 min · push-ups and squats each minute",
            spec: WorkoutSpec(
                title: "EMOM 10",
                tags: [.hiit, .calisthenics],
                source: WorkoutSource(kind: .cadence),
                blocks: [.emom(everySeconds: 60, rounds: 10, steps: [
                    WorkoutStep(kind: .exercise, title: "Push-ups", target: .reps(10)),
                    WorkoutStep(kind: .exercise, title: "Air Squats", target: .reps(10))
                ])]
            )
        ),
        ExampleWorkout(
            id: "example-push-up-max-sets",
            title: "Push-up Max Sets",
            summary: "5 max sets · 1:30 rest",
            spec: WorkoutSpec(
                title: "Push-up Max Sets",
                tags: [.calisthenics, .strength],
                source: WorkoutSource(kind: .cadence),
                blocks: [.maxSets(exercise: "Push-ups", sets: 5, restSeconds: 90)]
            )
        ),
        ExampleWorkout(
            id: "example-pull-up-ladder",
            title: "Pull-up Ladder",
            summary: "1, 2, 3… until missed · 10 s rest per rep",
            spec: WorkoutSpec(
                title: "Pull-up Ladder",
                tags: [.calisthenics, .strength],
                source: WorkoutSource(kind: .cadence),
                blocks: [.ladder(exercise: "Pull-ups", start: 1, step: 1, end: nil, rest: .perRep(seconds: 10))]
            )
        )
    ]
}

struct RunConfiguration: Equatable {
    var mode: RunMode = .distance
    var gpsEnabled: Bool = true
    var treadmillMode: Bool = false

    var targetDistanceMeters: Double? = 5000
    var targetDurationSeconds: TimeInterval? = 1800

    var lapDetection: LapDetection = .geoFence
    var lapStartCoordinate: CLLocationCoordinate2D?
    var targetLaps: Int? = 5

    var paceTargetEnabled: Bool = false
    var paceTargetSecondsPerUnit: TimeInterval?
    var paceTargetUnit: PaceTargetUnit?

    var workoutCountdown: WorkoutCountdown = .three
    var hiitSegments: [HIITSegment] = RunConfiguration.defaultHIITSegments()
    var hiitRounds: Int? = 8
    var hiitAutoRestAfterRounds: Bool = true
    /// Workout format v2 loaded from an example, a save or a share (ladders, max sets, several blocks…).
    /// Runs through `WorkoutExecutor`; nil when the HIIT editor's steps are the workout.
    var workoutSpec: WorkoutSpec?
    /// How the HIIT editor's steps repeat: rounds (segment engine), AMRAP, EMOM or for time.
    var hiitFormat: HIITFormat = .rounds
    var hiitCapSeconds: Int = HIITEditorForm.defaultCapSeconds
    var hiitEverySeconds: Int = HIITEditorForm.defaultEverySeconds

    var fartlekAtPaceCount: Int = 3
    var fartlekAtPaceDurationSeconds: TimeInterval = 120
    var fartlekRecoveryDurationSeconds: TimeInterval = 90
    var fartlekWarmUpEnabled: Bool = false
    var fartlekWarmUpDurationSeconds: TimeInterval = 180
    var fartlekCoolDownEnabled: Bool = false
    var fartlekCoolDownDurationSeconds: TimeInterval = 180

    var workoutTitle: String?
    var selectedPodcastID: UUID?
    var coachedWorkoutID: UUID?
    var runWithPodcast: Bool = false

    // Legacy accessors used by older saved state
    var hiitRunSeconds: TimeInterval? {
        get { hiitSegments.first(where: { $0.title == "Run" })?.durationSeconds }
        set {
            guard let value = newValue else { return }
            if let index = hiitSegments.firstIndex(where: { $0.title == "Run" && !$0.isCustom }) {
                hiitSegments[index].durationSeconds = value
            }
        }
    }

    var hiitRestSeconds: TimeInterval? {
        get { hiitSegments.first(where: { $0.title == "Rest" })?.durationSeconds }
        set {
            guard let value = newValue else { return }
            if let index = hiitSegments.firstIndex(where: { $0.title == "Rest" && !$0.isCustom }) {
                hiitSegments[index].durationSeconds = value
            }
        }
    }

    var usesGPSTracking: Bool {
        gpsEnabled && !treadmillMode
    }

    static func defaultHIITSegments() -> [HIITSegment] {
        [.defaultRun(), .defaultRest()]
    }

    /// Recoveries between N pace intervals (no bookend recoveries).
    static func fartlekRecoveryCount(atPaceIntervals: Int) -> Int {
        max(0, atPaceIntervals - 1)
    }

    static func fartlekTotalDuration(
        atPaceCount: Int,
        atPaceDuration: TimeInterval,
        recoveryDuration: TimeInterval,
        warmUpDuration: TimeInterval = 0,
        coolDownDuration: TimeInterval = 0
    ) -> TimeInterval {
        let recoveries = fartlekRecoveryCount(atPaceIntervals: atPaceCount)
        return warmUpDuration
            + TimeInterval(atPaceCount) * atPaceDuration
            + TimeInterval(recoveries) * recoveryDuration
            + coolDownDuration
    }

    /// Pattern: [Warm Up?] Pace (Recovery Pace)×(N−1) [Cool Down?]
    /// No automatic recovery at start or end.
    static func buildFartlekSegments(
        atPaceCount: Int,
        atPaceDuration: TimeInterval,
        recoveryDuration: TimeInterval,
        warmUpEnabled: Bool = false,
        warmUpDuration: TimeInterval = 180,
        coolDownEnabled: Bool = false,
        coolDownDuration: TimeInterval = 180
    ) -> [HIITSegment] {
        // Each segment must get a unique UUID — reusing one template struct made every
        // Recovery / Pace share an id, so the UI marked all of them complete together.
        func recoverySegment() -> HIITSegment {
            HIITSegment(id: UUID(), title: "Recovery", kind: .interval, durationSeconds: recoveryDuration, isCustom: false)
        }
        func paceSegment() -> HIITSegment {
            HIITSegment(id: UUID(), title: "Pace", kind: .interval, durationSeconds: atPaceDuration, isCustom: false)
        }

        var segments: [HIITSegment] = []
        let n = max(1, atPaceCount)

        if warmUpEnabled, warmUpDuration > 0 {
            segments.append(HIITSegment(
                id: UUID(),
                title: "Warm Up",
                kind: .interval,
                durationSeconds: warmUpDuration,
                isCustom: false
            ))
        }

        for i in 0..<n {
            segments.append(paceSegment())
            if i < n - 1 {
                segments.append(recoverySegment())
            }
        }

        if coolDownEnabled, coolDownDuration > 0 {
            segments.append(HIITSegment(
                id: UUID(),
                title: "Cool Down",
                kind: .interval,
                durationSeconds: coolDownDuration,
                isCustom: false
            ))
        }

        return segments
    }

    /// True when segments look like a fartlek sequence (pollutes HIIT after mode switch).
    var looksLikeFartlekSegments: Bool {
        guard !hiitSegments.isEmpty else { return false }
        let titles = Set(hiitSegments.map(\.title))
        let fartlekTitles: Set<String> = ["Recovery", "Pace", "At Pace", "Warm Up", "Cool Down"]
        return titles.isSubset(of: fartlekTitles) && titles.contains("Pace")
    }

    mutating func prepareForMode(_ newMode: RunMode) {
        mode = newMode
        switch newMode {
        case .hiit:
            let pollutedByFartlek = looksLikeFartlekSegments
            if pollutedByFartlek || hiitSegments.isEmpty {
                hiitSegments = Self.defaultHIITSegments()
            }
            if pollutedByFartlek || hiitRounds == nil {
                hiitRounds = 8
            }
        case .fartlek:
            applyFartlekConfiguration()
        case .distance, .time, .lap:
            break
        }
    }

    mutating func resetHIITToDefault() {
        hiitSegments = Self.defaultHIITSegments()
        hiitRounds = 8
        hiitAutoRestAfterRounds = true
        workoutSpec = nil
        hiitFormat = .rounds
    }

    /// The HIIT editor's current contents.
    var hiitEditorForm: HIITEditorForm {
        HIITEditorForm(
            format: hiitFormat,
            segments: hiitSegments,
            rounds: hiitRounds ?? 8,
            capSeconds: hiitCapSeconds,
            everySeconds: hiitEverySeconds
        )
    }

    /// The workout `WorkoutExecutor` runs, or nil for the segment engine (plain rounds, fartlek, other modes).
    var executorSpec: WorkoutSpec? {
        guard mode == .hiit else { return nil }
        return workoutSpec ?? WorkoutSpec.fromEditor(hiitEditorForm, title: hiitFormat.displayName)
    }

    /// Puts an example, saved or shared workout into Set Workout. One block of plain steps fills the HIIT editor;
    /// anything else (ladders, max sets, several blocks) runs as loaded.
    mutating func load(_ spec: WorkoutSpec) {
        prepareForMode(.hiit)
        guard let form = spec.editorForm else {
            workoutSpec = spec
            return
        }
        workoutSpec = nil
        hiitFormat = form.format
        hiitSegments = form.segments
        hiitRounds = form.rounds
        hiitCapSeconds = form.capSeconds
        hiitEverySeconds = form.everySeconds
    }

    /// A saved workout's JSON, format v2 or the original template (kept exactly as saved). False when unreadable.
    mutating func loadSaved(json: String?) -> Bool {
        if let spec = WorkoutSpec.decode(from: json) {
            load(spec)
            return true
        }
        guard let template = HIITWorkoutTemplate.decode(from: json) else { return false }
        prepareForMode(.hiit)
        workoutSpec = nil
        hiitFormat = .rounds
        hiitSegments = template.segments
        hiitRounds = template.rounds
        return true
    }

    /// Title and JSON for "Save current HIIT": format v2 when the workout needs it, else the original template.
    func savedHIITPayload() -> (title: String, json: String)? {
        if let spec = executorSpec {
            let title = workoutSpec?.title ?? "HIIT · \(spec.headline) · \(hiitSegments.count) steps"
            return spec.encodedJSON().map { (title, $0) }
        }
        let template = HIITWorkoutTemplate(from: self)
        return template.encodeJSON().map { ("HIIT · \(template.rounds) rounds · \(template.segments.count) steps", $0) }
    }

    /// Open-ended free run for landing Begin — does not mutate the user's Set Workout store.
    /// Caller should apply `RunSettings` (GPS/treadmill) via `settings.apply(to:)`.
    static func quickRun(countdown: WorkoutCountdown = .three) -> RunConfiguration {
        var config = RunConfiguration()
        config.mode = .distance
        config.targetDistanceMeters = nil
        config.targetDurationSeconds = nil
        config.workoutCountdown = countdown
        // Display name for LA / Active Run / summary (not "Distance Run").
        config.workoutTitle = "Quick Run"
        return config
    }

    /// True when this is the open-ended Begin Quick Run (`quickRun()` sets workoutTitle).
    var isQuickRun: Bool {
        workoutTitle?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare("Quick Run") == .orderedSame
    }

    mutating func applyFartlekConfiguration() {
        hiitSegments = Self.buildFartlekSegments(
            atPaceCount: fartlekAtPaceCount,
            atPaceDuration: fartlekAtPaceDurationSeconds,
            recoveryDuration: fartlekRecoveryDurationSeconds,
            warmUpEnabled: fartlekWarmUpEnabled,
            warmUpDuration: fartlekWarmUpDurationSeconds,
            coolDownEnabled: fartlekCoolDownEnabled,
            coolDownDuration: fartlekCoolDownDurationSeconds
        )
        hiitRounds = 1
        targetDurationSeconds = Self.fartlekTotalDuration(
            atPaceCount: fartlekAtPaceCount,
            atPaceDuration: fartlekAtPaceDurationSeconds,
            recoveryDuration: fartlekRecoveryDurationSeconds,
            warmUpDuration: fartlekWarmUpEnabled ? fartlekWarmUpDurationSeconds : 0,
            coolDownDuration: fartlekCoolDownEnabled ? fartlekCoolDownDurationSeconds : 0
        )
    }

    static func == (lhs: RunConfiguration, rhs: RunConfiguration) -> Bool {
        lhs.mode == rhs.mode &&
        lhs.gpsEnabled == rhs.gpsEnabled &&
        lhs.treadmillMode == rhs.treadmillMode &&
        lhs.targetDistanceMeters == rhs.targetDistanceMeters &&
        lhs.targetDurationSeconds == rhs.targetDurationSeconds &&
        lhs.lapDetection == rhs.lapDetection &&
        lhs.targetLaps == rhs.targetLaps &&
        lhs.paceTargetEnabled == rhs.paceTargetEnabled &&
        lhs.paceTargetSecondsPerUnit == rhs.paceTargetSecondsPerUnit &&
        lhs.paceTargetUnit == rhs.paceTargetUnit &&
        lhs.workoutCountdown == rhs.workoutCountdown &&
        lhs.hiitSegments == rhs.hiitSegments &&
        lhs.hiitRounds == rhs.hiitRounds &&
        lhs.workoutSpec == rhs.workoutSpec &&
        lhs.hiitFormat == rhs.hiitFormat &&
        lhs.hiitCapSeconds == rhs.hiitCapSeconds &&
        lhs.hiitEverySeconds == rhs.hiitEverySeconds &&
        lhs.fartlekAtPaceCount == rhs.fartlekAtPaceCount &&
        lhs.fartlekAtPaceDurationSeconds == rhs.fartlekAtPaceDurationSeconds &&
        lhs.fartlekRecoveryDurationSeconds == rhs.fartlekRecoveryDurationSeconds &&
        lhs.workoutTitle == rhs.workoutTitle &&
        lhs.selectedPodcastID == rhs.selectedPodcastID &&
        lhs.coachedWorkoutID == rhs.coachedWorkoutID &&
        lhs.runWithPodcast == rhs.runWithPodcast
    }
}

@MainActor
final class RunConfigurationStore: ObservableObject {
    @Published var configuration = RunConfiguration()

    func syncGPSSetting(from settings: RunSettings) {
        configuration.gpsEnabled = settings.gpsEnabled
        if !configuration.usesGPSTracking && configuration.lapDetection == .geoFence {
            configuration.lapDetection = .manualButton
        }
    }
}