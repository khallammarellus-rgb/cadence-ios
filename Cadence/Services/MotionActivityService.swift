import CoreMotion
import Foundation
import OSLog

// MARK: - MotionActivityService
//
// Fuses CMMotionActivity + pedometer into mid-run auto-pause / auto-resume.
// Complements GPS; can stand alone for treadmill / GPS-off Quick Runs.
// Does NOT auto-start new workouts — only senses movement while a run is active.

@MainActor
final class MotionActivityService: ObservableObject {

    enum MovementHint: String {
        /// Walking / running / cycling (confident enough to trust).
        case moving
        /// Stationary with medium/high confidence.
        case stationary
        /// In a vehicle — treat as moving for pause logic (don't freeze a "stop" in traffic incorrectly as a run stop... actually automotive while "running" is edge case).
        case automotive
        /// Unknown / low confidence / unavailable.
        case unknown
    }

    private static let log = Logger(subsystem: "com.cadence.app", category: "MotionActivity")

    private let activityManager = CMMotionActivityManager()
    private let pedometer = CMPedometer()
    private var isRunning = false

    @Published private(set) var hint: MovementHint = .unknown
    @Published private(set) var isAuthorized = false
    @Published private(set) var stepsPerMinute: Double?
    /// Last CMMotionActivity confidence (0 unknown, 1 low, 2 medium, 3 high).
    @Published private(set) var lastConfidenceRaw: Int = 0
    /// Wall-clock of last positive cadence sample (used to expire stale SPM).
    private var lastPositiveCadenceAt: Date?
    /// Cadence older than this no longer blocks auto-pause.
    private let cadenceStaleSeconds: TimeInterval = 2.5
    /// Cumulative step-based distance (m) since `start()`. RunTracker uses it as the
    /// distance source when GPS is off (treadmill, indoor track).
    var onDistanceUpdate: (@MainActor (Double) -> Void)?

    static var isActivityAvailable: Bool {
        CMMotionActivityManager.isActivityAvailable()
    }

    static var isPedometerAvailable: Bool {
        CMPedometer.isStepCountingAvailable()
    }

    /// Start activity updates for the duration of a workout.
    func start() {
        guard !isRunning else { return }
        guard Self.isActivityAvailable else {
            Self.log.notice("CMMotionActivity unavailable on this device")
            hint = .unknown
            return
        }

        isRunning = true
        lastPositiveCadenceAt = nil
        stepsPerMinute = nil

        if #available(iOS 11.0, *) {
            let auth = CMMotionActivityManager.authorizationStatus()
            isAuthorized = auth == .authorized || auth == .notDetermined
            #if DEBUG
            print("MotionActivity: authorization=\(Self.authLabel(auth)) available=\(Self.isActivityAvailable)")
            #endif
        } else {
            isAuthorized = true
        }

        activityManager.startActivityUpdates(to: .main) { [weak self] activity in
            guard let self, let activity else { return }
            Task { @MainActor in
                let next = Self.classify(activity)
                self.lastConfidenceRaw = Self.confidenceRaw(activity.confidence)
                if self.hint != next {
                    #if DEBUG
                    print("MotionActivity: hint \(self.hint.rawValue) → \(next.rawValue) conf=\(self.lastConfidenceRaw)")
                    #endif
                }
                self.hint = next
            }
        }

        if Self.isPedometerAvailable {
            pedometer.startUpdates(from: Date()) { [weak self] data, error in
                guard let self else { return }
                if let error {
                    Self.log.notice("pedometer error: \(error.localizedDescription, privacy: .public)")
                    return
                }
                guard let data else { return }
                Task { @MainActor in
                    if let meters = data.distance?.doubleValue {
                        self.onDistanceUpdate?(meters)
                    }
                    // Always apply cadence, including 0 — previously we only set when > 0,
                    // so SPM stayed high after the runner stopped and blocked auto-pause forever.
                    if let cadence = data.currentCadence?.doubleValue {
                        let spm = cadence * 60.0
                        self.stepsPerMinute = spm
                        if spm > 0 {
                            self.lastPositiveCadenceAt = .now
                        } else {
                            self.lastPositiveCadenceAt = nil
                        }
                    } else {
                        // Nil cadence while standing: clear after a short grace so a last
                        // walking sample cannot keep auto-pause armed forever.
                        if let last = self.lastPositiveCadenceAt,
                           Date().timeIntervalSince(last) >= self.cadenceStaleSeconds {
                            self.stepsPerMinute = nil
                            self.lastPositiveCadenceAt = nil
                        }
                    }
                }
            }
        }

        Self.log.notice("motion activity started")
        #if DEBUG
        print("MotionActivity: started available=\(Self.isActivityAvailable) pedometer=\(Self.isPedometerAvailable)")
        #endif
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        activityManager.stopActivityUpdates()
        if Self.isPedometerAvailable {
            pedometer.stopUpdates()
        }
        hint = .unknown
        stepsPerMinute = nil
        lastConfidenceRaw = 0
        lastPositiveCadenceAt = nil
        Self.log.notice("motion activity stopped")
    }

    /// Live SPM after expiring stale pedometer samples (standing often stops cadence updates).
    var effectiveStepsPerMinute: Double? {
        guard let spm = stepsPerMinute else { return nil }
        if spm <= 0 { return 0 }
        if let last = lastPositiveCadenceAt,
           Date().timeIntervalSince(last) >= cadenceStaleSeconds {
            return nil
        }
        return spm
    }

    /// Motion strongly indicates the runner is still moving (block auto-pause / allow auto-resume).
    var stronglyMoving: Bool {
        switch hint {
        case .moving, .automotive:
            return true
        case .stationary, .unknown:
            if let spm = effectiveStepsPerMinute, spm >= 40 {
                return true
            }
            return false
        }
    }

    /// Motion strongly indicates stillness (safe to auto-pause, especially without GPS).
    var stronglyStationary: Bool {
        hint == .stationary && !(effectiveStepsPerMinute ?? 0 >= 40)
    }

    private static func authLabel(_ status: CMAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .restricted: return "restricted"
        case .denied: return "denied"
        case .authorized: return "authorized"
        @unknown default: return "unknown"
        }
    }

    private static func confidenceRaw(_ c: CMMotionActivityConfidence) -> Int {
        switch c {
        case .low: return 1
        case .medium: return 2
        case .high: return 3
        @unknown default: return 0
        }
    }

    private static func classify(_ activity: CMMotionActivity) -> MovementHint {
        // Ignore low-confidence stationary (noisy); still trust running/walking at low conf lightly.
        let conf = activity.confidence

        if activity.running || activity.walking || activity.cycling {
            return .moving
        }
        if activity.automotive {
            return .automotive
        }
        if activity.stationary {
            // Only treat as stationary when medium/high confidence — low conf is "unknown".
            if conf == .medium || conf == .high {
                return .stationary
            }
            return .unknown
        }
        return .unknown
    }
}
