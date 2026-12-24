import Foundation
import SwiftUI

/// Owns pre-start countdown so it survives view reloads and phone lock.
/// Wall-clock deadline: if the main run loop freezes while locked, unlock (or any later tick)
/// still starts the run as soon as the deadline has passed.
@MainActor
final class WorkoutStartCoordinator: ObservableObject {
    static let shared = WorkoutStartCoordinator()

    @Published var pendingCoachedWorkout: MediaItem?
    @Published private(set) var isCountingDown = false
    /// 3 / 2 / 1 while counting; 0 = "GO" flash.
    @Published private(set) var countdownValue = 0

    private var countdownDeadline: Date?
    private var pendingConfiguration: RunConfiguration?
    private var pendingSettings: RunSettings?
    private weak var tracker: RunTracker?
    private var countdownTimer: Timer?
    /// Extra hold on "GO" after the last number.
    private let goFlashSeconds: TimeInterval = 0.7

    private init() {}

    func queueCoachedWorkout(_ item: MediaItem) {
        pendingCoachedWorkout = item
        NotificationCenter.default.post(name: .siriNavigateToLanding, object: nil)
    }

    func consumePendingWorkout() -> MediaItem? {
        defer { pendingCoachedWorkout = nil }
        return pendingCoachedWorkout
    }

    /// Arm countdown then start, or start immediately when countdown is `.none`.
    func beginRun(
        configuration: RunConfiguration,
        settings: RunSettings,
        tracker: RunTracker
    ) {
        cancelCountdown(clearPending: true)
        self.tracker = tracker

        // Warm Neural2 + GPS before GO (reduces first-start crash / silent begin cue).
        tracker.prewarmForUpcomingRun(configuration: configuration)
        // Lap line = where the user hits **Start**, not where they are at GO.
        tracker.captureLapAnchorAtStartPress(configuration: configuration)

        let countdown = configuration.workoutCountdown
        guard countdown != .none else {
            tracker.start(configuration: configuration, settings: settings)
            return
        }

        pendingConfiguration = configuration
        pendingSettings = settings
        let numberSeconds = TimeInterval(max(1, countdown.rawValue))
        countdownDeadline = Date().addingTimeInterval(numberSeconds + goFlashSeconds)
        isCountingDown = true
        countdownValue = countdown.rawValue
        startCountdownTimer()
        reconcileCountdown()
    }

    /// Call when app returns to foreground so a lock during countdown cannot strand the user.
    func reconcileCountdown() {
        guard isCountingDown, let deadline = countdownDeadline else { return }
        let remaining = deadline.timeIntervalSinceNow
        if remaining <= 0 {
            finishCountdownAndStart()
            return
        }
        if remaining <= goFlashSeconds {
            countdownValue = 0
        } else {
            countdownValue = max(1, Int(ceil(remaining - goFlashSeconds)))
        }
    }

    /// - Parameter clearPending: Drop pending config/settings.
    /// - Parameter clearLapAnchor: Only when user **aborts** countdown — never on successful GO
    ///   (that was wiping Start-press lap line before `tracker.start`).
    func cancelCountdown(clearPending: Bool = true, clearLapAnchor: Bool = true) {
        countdownTimer?.invalidate()
        countdownTimer = nil
        isCountingDown = false
        countdownValue = 0
        countdownDeadline = nil
        if clearPending {
            pendingConfiguration = nil
            pendingSettings = nil
        }
        if clearLapAnchor {
            tracker?.clearPendingLapAnchor()
        }
    }

    private func startCountdownTimer() {
        countdownTimer?.invalidate()
        // Common mode keeps ticking while scrolling; wall-clock math handles lock suspension.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.reconcileCountdown()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        countdownTimer = timer
    }

    private func finishCountdownAndStart() {
        guard isCountingDown else { return }
        let config = pendingConfiguration
        let settings = pendingSettings
        let tracker = self.tracker
        // Keep Start-press lap anchor for tracker.start — only clear config/timer.
        cancelCountdown(clearPending: true, clearLapAnchor: false)

        guard let config, let settings, let tracker else {
            tracker?.clearPendingLapAnchor()
            return
        }
        // Avoid double-start if something else already activated the tracker.
        guard !tracker.isActive else { return }
        tracker.start(configuration: config, settings: settings)
    }
}
