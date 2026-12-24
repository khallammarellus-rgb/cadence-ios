import AppIntents
import Foundation

// Live Activity intents live only in the extension target (not the app).
// App Shared/RunLiveActivityAttributes.swift holds ActivityAttributes only.
//
// IMPORTANT: These must be `LiveActivityIntent` (not plain AppIntent) so lock-screen
// buttons resolve. Keep them in this extension so WidgetKit can see them.

struct PauseWorkoutLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Pause Workout"
    static var description: IntentDescription = IntentDescription("Pauses the active Cadence workout.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        postDarwin("com.cadence.workout.pause")
        return .result()
    }
}

struct ResumeWorkoutLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Resume Workout"
    static var description: IntentDescription = IntentDescription("Resumes a paused Cadence workout.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        postDarwin("com.cadence.workout.resume")
        return .result()
    }
}

struct RequestEndWorkoutLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "End Workout"
    static var description: IntentDescription = IntentDescription("Opens Cadence to end the workout.")
    static var openAppWhenRun: Bool = true
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        postDarwin("com.cadence.workout.requestEnd")
        return .result()
    }
}

struct CompleteHIITStepIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Complete Step"
    static var description: IntentDescription = IntentDescription("Marks the current HIIT step complete.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        postDarwin("com.cadence.completeHIITStep")
        return .result()
    }
}

struct MarkLapLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Mark Lap"
    static var description: IntentDescription = IntentDescription("Marks a lap on the active lap run.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        postDarwin("com.cadence.workout.markLap")
        return .result()
    }
}

struct DialEmergencyIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Emergency Dial"
    static var description: IntentDescription = IntentDescription("Opens Cadence to dial emergency services.")
    static var openAppWhenRun: Bool = true
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        postDarwin("com.cadence.emergency.dial")
        return .result()
    }
}

private func postDarwin(_ name: String) {
    CFNotificationCenterPostNotification(
        CFNotificationCenterGetDarwinNotifyCenter(),
        CFNotificationName(name as CFString),
        nil,
        nil,
        true
    )
}
