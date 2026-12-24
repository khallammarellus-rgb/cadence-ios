import CloudKit
import CoreLocation
import CoreMotion
import UIKit

/// Everything a run uses is asked for once, right after onboarding (or the first sign-in on this
/// iPhone), one prompt after another, so no system prompt lands on a run or the Exertion Log.
/// The in-context requests elsewhere stay as fallbacks; iOS shows each prompt only once.
/// Photos are never asked: the profile picture picker runs outside the app and needs no access.
@MainActor
enum StartupPermissions {
    private static let askedKey = "startupPermissions.askedV1"
    /// One sequence at a time, not tied to a view: a remount must not cancel or repeat it.
    private static var running: Task<Bool, Never>?
    /// Held while a prompt is up: a location or motion prompt closes if its manager goes away.
    private static var locationManager: CLLocationManager?
    private static var motionManager: CMMotionActivityManager?

    /// The first time: location (While Using, then Always), Motion & Fitness, Apple Health, Apple
    /// Music, then an iCloud check. Later launches only repeat HealthKit's per-session check (iOS
    /// shows its sheet only for types added since). Returns true when iCloud is off for Cadence.
    static func requestIfNeeded() async -> Bool {
        if let running { return await running.value }
        let task = Task { await runSequence() }
        running = task
        let iCloudOff = await task.value
        running = nil
        return iCloudOff
    }

    private static func runSequence() async -> Bool {
        guard !UserDefaults.standard.bool(forKey: askedKey) else {
            await HealthKitWorkoutService.shared.ensureAuthorizedForAccountSession()
            return false
        }
        await waitUntilActive()
        await requestLocation()
        await requestMotion()
        await HealthKitWorkoutService.shared.ensureAuthorizedForAccountSession()
        await AppleMusicPlayerService.shared.requestAuthorization()
        // Set last: if the app is closed partway, the unanswered prompts come up next launch.
        UserDefaults.standard.set(true, forKey: askedKey)
        return await iCloudIsOff()
    }

    private static func requestLocation() async {
        let manager = CLLocationManager()
        locationManager = manager
        defer { locationManager = nil }
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
            await waitForSystemAlert()
        }
        // Runs keep tracking with the screen locked either way; Always is the more reliable.
        if manager.authorizationStatus == .authorizedWhenInUse {
            manager.requestAlwaysAuthorization()
            await waitForSystemAlert()
        }
    }

    private static func requestMotion() async {
        guard CMMotionActivityManager.isActivityAvailable(),
              CMMotionActivityManager.authorizationStatus() == .notDetermined else { return }
        let manager = CMMotionActivityManager()
        motionManager = manager
        defer { motionManager = nil }
        // A query is what raises the Motion & Fitness prompt; the result itself isn't used.
        manager.queryActivityStarting(from: .now, to: .now, to: .main) { _, _ in }
        await waitForSystemAlert()
    }

    private static func iCloudIsOff() async -> Bool {
        let container = CKContainer(identifier: CloudKitCommunityBackend.containerIdentifier)
        guard let status = try? await container.accountStatus() else { return false }
        return status == .noAccount || status == .restricted
    }

    /// System prompts make the app inactive while they show. Waits up to 2 s for one to appear,
    /// then until it closes; returns at once when none appears (already answered).
    private static func waitForSystemAlert() async {
        let appeared = await withTaskGroup(of: Bool.self) { group in
            group.addTask { await nextNotification(UIApplication.willResignActiveNotification) }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if appeared || UIApplication.shared.applicationState != .active {
            await waitUntilActive()
        }
    }

    private static func waitUntilActive() async {
        guard UIApplication.shared.applicationState != .active else { return }
        _ = await nextNotification(UIApplication.didBecomeActiveNotification)
    }

    /// True once `name` is posted; false when the wait is cancelled first.
    private static func nextNotification(_ name: Notification.Name) async -> Bool {
        for await _ in NotificationCenter.default.notifications(named: name) { return true }
        return false
    }
}
