import Foundation
import SwiftData
import SwiftUI

enum RunActionFailure: Error, CustomLocalizedStringResourceConvertible {
    case appNotReady
    case runAlreadyActive
    case noActiveRun
    case lapModeRequired
    case hiitModeRequired
    case statsNotAvailable
    case hiitStatsUnsupported

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .appNotReady:
            "Cadence is not ready yet. Open the app and try again."
        case .runAlreadyActive:
            "A workout is already in progress."
        case .noActiveRun:
            "There is no active workout."
        case .lapModeRequired:
            "Lap marking is only available during a lap workout."
        case .hiitModeRequired:
            "That command is only available during a HIIT workout."
        case .statsNotAvailable:
            "Workout stats are only available during an active run."
        case .hiitStatsUnsupported:
            "On-demand stats are not available during HIIT. Use segment cues instead."
        }
    }
}

extension Notification.Name {
    static let siriShowActiveRun = Notification.Name("com.cadence.siri.showActiveRun")
    static let siriNavigateToLanding = Notification.Name("com.cadence.siri.navigateToLanding")
    /// Live Activity stop button — present in-app end confirmation (do not end immediately).
    static let liveActivityRequestEnd = Notification.Name("com.cadence.workout.requestEnd")
}

@MainActor
final class RunActionCoordinator {
    static let shared = RunActionCoordinator()

    private weak var tracker: RunTracker?
    private weak var settings: RunSettings?
    private weak var configurationStore: RunConfigurationStore?

    private init() {}

    func register(
        tracker: RunTracker,
        settings: RunSettings,
        configurationStore: RunConfigurationStore
    ) {
        self.tracker = tracker
        self.settings = settings
        self.configurationStore = configurationStore
    }

    func startRun() throws {
        guard let tracker, let settings, let configurationStore else {
            throw RunActionFailure.appNotReady
        }
        guard !tracker.isActive else { throw RunActionFailure.runAlreadyActive }
        guard !WorkoutStartCoordinator.shared.isCountingDown else {
            throw RunActionFailure.runAlreadyActive
        }

        var config = configurationStore.configuration
        settings.apply(to: &config)
        configurationStore.configuration = config
        // Wall-clock countdown (same path as Begin button) — survives lock mid-count.
        WorkoutStartCoordinator.shared.beginRun(
            configuration: config,
            settings: settings,
            tracker: tracker
        )

        NotificationCenter.default.post(name: .siriNavigateToLanding, object: nil)
        NotificationCenter.default.post(name: .siriShowActiveRun, object: nil)
    }

    func prepareCoachedWorkout(from item: MediaItem) throws {
        guard let settings, let configurationStore else {
            throw RunActionFailure.appNotReady
        }
        configurationStore.configuration = Self.coachedConfiguration(from: item, settings: settings)
    }

    func startCoachedWorkout(from item: MediaItem) throws {
        guard let tracker, let settings, let configurationStore else {
            throw RunActionFailure.appNotReady
        }
        guard !tracker.isActive else { throw RunActionFailure.runAlreadyActive }
        guard !WorkoutStartCoordinator.shared.isCountingDown else {
            throw RunActionFailure.runAlreadyActive
        }

        try prepareCoachedWorkout(from: item)
        WorkoutStartCoordinator.shared.beginRun(
            configuration: configurationStore.configuration,
            settings: settings,
            tracker: tracker
        )

        NotificationCenter.default.post(name: .siriNavigateToLanding, object: nil)
        NotificationCenter.default.post(name: .siriShowActiveRun, object: nil)
    }

    static func coachedConfiguration(from item: MediaItem, settings: RunSettings) -> RunConfiguration {
        var config = RunConfiguration()
        config.gpsEnabled = settings.gpsEnabled
        config.treadmillMode = false
        config.workoutTitle = item.title
        config.coachedWorkoutID = item.id
        config.runWithPodcast = false
        config.selectedPodcastID = nil

        if let mode = item.coachedRunMode {
            config.mode = mode
        } else {
            config.mode = .distance
        }
        if let distance = item.coachedDistanceMeters {
            config.targetDistanceMeters = distance
        }
        if let duration = item.coachedDurationSeconds {
            config.targetDurationSeconds = duration
        }

        settings.apply(to: &config)
        return config
    }

    func pauseRun() throws {
        guard let tracker else { throw RunActionFailure.appNotReady }
        guard tracker.isActive, !tracker.isPaused else { throw RunActionFailure.noActiveRun }
        tracker.pause()
    }

    func resumeRun() throws {
        guard let tracker else { throw RunActionFailure.appNotReady }
        guard tracker.isActive, tracker.isPaused else { throw RunActionFailure.noActiveRun }
        tracker.resume()
    }

    /// Lets End Run fail before it asks for confirmation when there is nothing to end.
    func requireActiveRun() throws {
        guard let tracker else { throw RunActionFailure.appNotReady }
        guard tracker.isActive else { throw RunActionFailure.noActiveRun }
    }

    func endRun() throws {
        guard let tracker else { throw RunActionFailure.appNotReady }
        guard tracker.isActive else { throw RunActionFailure.noActiveRun }
        tracker.endRun()
    }

    func markLap() throws {
        guard let tracker, let configurationStore else { throw RunActionFailure.appNotReady }
        guard tracker.isActive else { throw RunActionFailure.noActiveRun }
        guard configurationStore.configuration.mode == .lap else {
            throw RunActionFailure.lapModeRequired
        }
        tracker.markManualLap()
    }

    func completeHIITStep() throws {
        guard let tracker, let configurationStore else { throw RunActionFailure.appNotReady }
        guard tracker.isActive else { throw RunActionFailure.noActiveRun }
        guard configurationStore.configuration.mode.usesIntervalSegments else {
            throw RunActionFailure.hiitModeRequired
        }
        tracker.completeCurrentHIITStep()
    }

    /// Action Button / Shortcuts: ~1s deliberate pause/resume (or mark lap / HIIT next).
    /// System Action Button does not expose hold duration — we wait 1s after the press is delivered.
    func performHardwareHoldAction() async throws {
        guard let tracker else { throw RunActionFailure.appNotReady }
        guard tracker.isActive else { throw RunActionFailure.noActiveRun }
        CadenceHaptics.lightTap()
        try await Task.sleep(nanoseconds: 1_000_000_000)
        guard tracker.isActive else { throw RunActionFailure.noActiveRun }
        tracker.performHardwarePrimaryAction()
        CadenceHaptics.mediumTap()
    }

    /// On-demand Distance / Time / Pace at current position (non-HIIT).
    func announceOnDemandStats() throws {
        guard let tracker else { throw RunActionFailure.appNotReady }
        guard tracker.isActive else { throw RunActionFailure.statsNotAvailable }
        if tracker.activeConfiguration.mode == .hiit {
            throw RunActionFailure.hiitStatsUnsupported
        }
        tracker.announceOnDemandStats()
    }
}