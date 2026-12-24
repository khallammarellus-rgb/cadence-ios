import AppIntents
import Foundation

// Siri only speaks a `dialog` when `perform()` also returns `ProvidesDialog`. Only Start Run does: PaceCoach
// already voices pause, resume, end, laps, HIIT steps and stats, and a Siri reply would talk over it.

struct StartRunIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Run"
    static var description = IntentDescription("Starts a workout in Cadence using your current run configuration.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try RunActionCoordinator.shared.startRun()
        return .result(dialog: "Starting your run.")
    }
}

struct PauseRunIntent: AppIntent {
    static var title: LocalizedStringResource = "Pause Run"
    static var description = IntentDescription("Pauses the active Cadence workout.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try RunActionCoordinator.shared.pauseRun()
        return .result(dialog: "Run paused.")
    }
}

struct ResumeRunIntent: AppIntent {
    static var title: LocalizedStringResource = "Resume Run"
    static var description = IntentDescription("Resumes a paused Cadence workout.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try RunActionCoordinator.shared.resumeRun()
        return .result(dialog: "Run resumed.")
    }
}

struct EndRunIntent: AppIntent {
    static var title: LocalizedStringResource = "End Run"
    static var description = IntentDescription("Ends the active Cadence workout after you confirm.")
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        try RunActionCoordinator.shared.requireActiveRun()
        // Same check as the Live Activity's stop button. Cancelling throws, so the run keeps going.
        if #available(iOS 18.0, *) {
            try await requestConfirmation(actionName: .continue, dialog: "End your run?")
        } else {
            try await requestConfirmation()
        }
        try RunActionCoordinator.shared.endRun()
        return .result(dialog: "Run ended.")
    }
}

struct MarkLapIntent: AppIntent {
    static var title: LocalizedStringResource = "Mark Lap"
    static var description = IntentDescription("Marks a lap during an active lap workout.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try RunActionCoordinator.shared.markLap()
        return .result(dialog: "Lap marked.")
    }
}

struct CompleteHIITStepAppIntent: AppIntent {
    static var title: LocalizedStringResource = "Complete HIIT Step"
    static var description = IntentDescription("Marks the current HIIT step complete and advances the workout.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try RunActionCoordinator.shared.completeHIITStep()
        return .result(dialog: "Step complete.")
    }
}

/// Primary Action Button target: ~1s deliberate action then pause/resume (or mark lap / HIIT next).
struct WorkoutHoldActionIntent: AppIntent {
    static var title: LocalizedStringResource = "Workout Hold Action"
    static var description = IntentDescription(
        "After a one-second confirmation, pauses or resumes the run, marks a manual lap, or advances a HIIT step."
    )
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try await RunActionCoordinator.shared.performHardwareHoldAction()
        return .result(dialog: "Workout action complete.")
    }
}

/// On-demand Distance / Time / Pace wherever you are (not HIIT).
struct AnnounceWorkoutStatsIntent: AppIntent {
    static var title: LocalizedStringResource = "Announce Workout Stats"
    static var description = IntentDescription(
        "Speaks current distance, time, and pace during a non-HIIT Cadence workout."
    )
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        try RunActionCoordinator.shared.announceOnDemandStats()
        return .result(dialog: "Announcing workout stats.")
    }
}

struct CadenceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartRunIntent(),
            phrases: [
                "Start a run in \(.applicationName)",
                "Start my run with \(.applicationName)",
                "Begin workout in \(.applicationName)"
            ],
            shortTitle: "Start Run",
            systemImageName: "figure.run"
        )

        AppShortcut(
            intent: PauseRunIntent(),
            phrases: [
                "Pause my run in \(.applicationName)",
                "Pause workout in \(.applicationName)"
            ],
            shortTitle: "Pause Run",
            systemImageName: "pause.circle"
        )

        AppShortcut(
            intent: ResumeRunIntent(),
            phrases: [
                "Resume my run in \(.applicationName)",
                "Resume workout in \(.applicationName)"
            ],
            shortTitle: "Resume Run",
            systemImageName: "play.circle"
        )

        AppShortcut(
            intent: EndRunIntent(),
            phrases: [
                "End my run in \(.applicationName)",
                "Stop workout in \(.applicationName)",
                "Finish my run in \(.applicationName)"
            ],
            shortTitle: "End Run",
            systemImageName: "stop.circle"
        )

        AppShortcut(
            intent: MarkLapIntent(),
            phrases: [
                "Mark a lap in \(.applicationName)",
                "Mark lap in \(.applicationName)"
            ],
            shortTitle: "Mark Lap",
            systemImageName: "arrow.triangle.2.circlepath"
        )

        AppShortcut(
            intent: CompleteHIITStepAppIntent(),
            phrases: [
                "Complete HIIT step in \(.applicationName)",
                "Finish HIIT step in \(.applicationName)"
            ],
            shortTitle: "Complete HIIT Step",
            systemImageName: "checkmark.circle"
        )

        AppShortcut(
            intent: WorkoutHoldActionIntent(),
            phrases: [
                "Hold pause or resume in \(.applicationName)",
                "Workout button action in \(.applicationName)",
                "Pause or resume workout in \(.applicationName)"
            ],
            shortTitle: "Hold Pause/Resume",
            systemImageName: "button.programmable"
        )

        AppShortcut(
            intent: AnnounceWorkoutStatsIntent(),
            phrases: [
                "Workout stats in \(.applicationName)",
                "Announce my stats in \(.applicationName)",
                "How far have I run in \(.applicationName)"
            ],
            shortTitle: "Announce Stats",
            systemImageName: "speaker.wave.2"
        )
    }
}