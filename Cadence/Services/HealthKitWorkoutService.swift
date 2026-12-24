import Foundation
import HealthKit
import OSLog
import UIKit

// MARK: - HealthKitWorkoutService
//
// Authorize once after account create / re-login (not every workout).
// Live HR during runs; profile metrics + session energy for exertion; optional workout write.
// Soft-fails when entitlement missing or user denies. Whoop/Oura/etc. appear only if those
// apps write into Apple Health and the user grants Cadence read access.

struct HealthKitSessionMetrics: Codable, Equatable {
    var restingHeartRateBPM: Double?
    var activeEnergyKcal: Double?
    var bodyMassKg: Double?
    var vo2Max: Double?
    var maxHeartRateBPM: Double?
    var averageHeartRateBPM: Double?
}

enum HealthKitConnectionStatus: Equatable {
    case unavailable
    case notDetermined
    case authorized
    case deniedOrRestricted
    case entitlementMissing

    var settingsLabel: String {
        switch self {
        case .unavailable: return "Health not available on this device"
        case .notDetermined: return "Not connected"
        case .authorized: return "Connected"
        case .deniedOrRestricted: return "Access limited or off — open Health settings"
        case .entitlementMissing: return "Unavailable (signing)"
        }
    }
}

@MainActor
final class HealthKitWorkoutService: ObservableObject {
    static let shared = HealthKitWorkoutService()

    @Published private(set) var heartRate: Int?
    @Published private(set) var isConnected = false
    @Published private(set) var restingHeartRateBPM: Double?
    @Published private(set) var bodyMassKg: Double?
    @Published private(set) var vo2Max: Double?
    @Published private(set) var activeEnergyKcal: Double?
    @Published private(set) var connectionStatus: HealthKitConnectionStatus = .notDetermined
    @Published private(set) var lastAuthorizationError: String?

    private var healthStore: HKHealthStore?
    private var hrQuery: HKAnchoredObjectQuery?
    private var authInFlight = false
    private var workoutStart: Date?
    private var maxBPM: Double = 0
    private var bpmSum: Double = 0
    private var bpmCount: Int = 0
    /// iOS 26 live session; nil on older OS or if session start fails (post-hoc builder still used).
    private var liveBridge: AnyObject?
    private var liveSessionOpen = false

    private static var entitlementMissing = false
    private static let log = Logger(subsystem: "com.cadence.app", category: "HealthKit")
    private static let didPromptKey = "healthKit.didPromptSystemAuth"

    private init() {
        refreshConnectionStatus()
    }

    var displayValue: String {
        guard let heartRate else { return "—" }
        return "\(heartRate)"
    }

    var sessionMetrics: HealthKitSessionMetrics {
        HealthKitSessionMetrics(
            restingHeartRateBPM: restingHeartRateBPM,
            activeEnergyKcal: activeEnergyKcal,
            bodyMassKg: bodyMassKg,
            vo2Max: vo2Max,
            maxHeartRateBPM: maxBPM > 0 ? maxBPM : nil,
            averageHeartRateBPM: bpmCount > 0 ? bpmSum / Double(bpmCount) : nil
        )
    }

    var canWriteWorkouts: Bool {
        guard let store = healthStore ?? (HKHealthStore.isHealthDataAvailable() ? HKHealthStore() : nil),
              let workout = HKObjectType.workoutType() as HKSampleType? else { return false }
        return store.authorizationStatus(for: workout) == .sharingAuthorized
    }

    // MARK: - Auth (once after account / re-login)

    /// Call after account creation or successful sign-in — **not** on every workout.
    /// Invokes system authorization on each account session; iOS only shows the sheet when needed
    /// (first time or when new types are requested).
    func ensureAuthorizedForAccountSession() async {
        guard !Self.entitlementMissing else {
            connectionStatus = .entitlementMissing
            return
        }
        guard HKHealthStore.isHealthDataAvailable() else {
            connectionStatus = .unavailable
            return
        }

        let store = healthStore ?? HKHealthStore()
        healthStore = store
        await requestSystemAuthorization(store: store)
    }

    /// Settings: user tapped Connect or turned on Save to Health.
    func requestAuthorizationFromSettings() async {
        guard !Self.entitlementMissing else {
            connectionStatus = .entitlementMissing
            return
        }
        guard HKHealthStore.isHealthDataAvailable() else {
            connectionStatus = .unavailable
            return
        }
        let store = healthStore ?? HKHealthStore()
        healthStore = store
        await requestSystemAuthorization(store: store)
    }

    private func requestSystemAuthorization(store: HKHealthStore) async {
        guard !authInFlight else { return }
        authInFlight = true
        lastAuthorizationError = nil
        defer { authInFlight = false }

        do {
            try await store.requestAuthorization(toShare: Self.shareTypes, read: Self.readTypes)
            UserDefaults.standard.set(true, forKey: Self.didPromptKey)
            refreshConnectionStatus()
            if connectionStatus == .authorized || connectionStatus == .deniedOrRestricted {
                // Prefetch even on partial; reads may still work for some types.
                prefetchProfileMetrics()
            }
            Self.log.notice("HealthKit auth completed status=\(String(describing: self.connectionStatus))")
        } catch {
            if Self.isMissingEntitlement(error) {
                Self.entitlementMissing = true
                connectionStatus = .entitlementMissing
                healthStore = nil
                Self.log.warning("HealthKit unavailable (missing entitlement)")
                return
            }
            lastAuthorizationError = error.localizedDescription
            Self.log.warning("HealthKit auth failed: \(error.localizedDescription, privacy: .public)")
            refreshConnectionStatus()
        }
    }

    func refreshConnectionStatus() {
        if Self.entitlementMissing {
            connectionStatus = .entitlementMissing
            return
        }
        guard HKHealthStore.isHealthDataAvailable() else {
            connectionStatus = .unavailable
            return
        }
        let store = healthStore ?? HKHealthStore()
        healthStore = store
        guard let hr = HKQuantityType.quantityType(forIdentifier: .heartRate) else {
            connectionStatus = .unavailable
            return
        }
        // Read auth is not fully queryable; sharing status + didPrompt is our best signal.
        let share = store.authorizationStatus(for: HKObjectType.workoutType())
        if !UserDefaults.standard.bool(forKey: Self.didPromptKey) {
            connectionStatus = .notDetermined
        } else if share == .sharingDenied {
            connectionStatus = .deniedOrRestricted
        } else {
            // Prompted: treat as authorized for UX (reads may still be limited by user).
            connectionStatus = .authorized
        }
        _ = hr
    }

    func openSystemHealthSettings() {
        // Health app privacy is under Settings → Health → Data Access.
        if let url = URL(string: "x-apple-health://"), UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    // MARK: - Workout session (no auth sheet)

    /// Begin live tracking for an active run. Does **not** present the system auth dialog
    /// unless this device has never been prompted (local-only / first workout).
    /// Skips the Health workout session when saving workouts isn't allowed.
    func startWorkoutSession(activityType: HKWorkoutActivityType = .running, isIndoor: Bool = false) {
        guard !Self.entitlementMissing else { return }
        guard HKHealthStore.isHealthDataAvailable() else { return }

        let store = healthStore ?? HKHealthStore()
        healthStore = store
        workoutStart = Date()
        maxBPM = 0
        bpmSum = 0
        bpmCount = 0
        activeEnergyKcal = nil
        heartRate = nil

        // If never prompted (edge: local-only demo), request once here as last resort.
        if !UserDefaults.standard.bool(forKey: Self.didPromptKey) {
            Task {
                await requestSystemAuthorization(store: store)
                self.beginLiveTracking(store: store, activityType: activityType, isIndoor: isIndoor)
            }
            return
        }

        beginLiveTracking(store: store, activityType: activityType, isIndoor: isIndoor)
    }

    func pauseLiveSession() {
        if #available(iOS 26.0, *) {
            (liveBridge as? LiveWorkoutBridge)?.session?.pause()
        }
    }

    func resumeLiveSession() {
        if #available(iOS 26.0, *) {
            (liveBridge as? LiveWorkoutBridge)?.session?.resume()
        }
    }

    func stopWorkoutSession() {
        if let hrQuery, let healthStore {
            healthStore.stop(hrQuery)
        }
        hrQuery = nil
        heartRate = nil
        isConnected = false
    }

    private func beginLiveTracking(store: HKHealthStore, activityType: HKWorkoutActivityType, isIndoor: Bool) {
        prefetchProfileMetrics()
        if #available(iOS 26.0, *) {
            if startLiveWorkoutSession(store: store, activityType: activityType, isIndoor: isIndoor) {
                startHeartRateQuery()
                return
            }
        }
        startHeartRateQuery()
    }

    @available(iOS 26.0, *)
    private func startLiveWorkoutSession(store: HKHealthStore, activityType: HKWorkoutActivityType, isIndoor: Bool) -> Bool {
        discardLiveSessionIfNeeded()
        // Without workout-sharing permission Health rejects the session ("Not authorized")
        // and can pull the runner into Settings mid-run. Heart rate still comes from the query.
        guard canWriteWorkouts else {
            Self.log.notice("skipped HKWorkoutSession type=\(activityType.rawValue): workout sharing not authorized")
            return false
        }
        let config = HKWorkoutConfiguration()
        config.activityType = activityType
        config.locationType = isIndoor ? .indoor : .outdoor
        do {
            let session = try HKWorkoutSession(healthStore: store, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            let dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            if let hr = HKQuantityType.quantityType(forIdentifier: .heartRate) {
                dataSource.enableCollection(for: hr, predicate: nil)
            }
            if let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
                dataSource.enableCollection(for: energy, predicate: nil)
            }
            builder.dataSource = dataSource
            builder.shouldCollectWorkoutEvents = true
            let bridge = LiveWorkoutBridge()
            bridge.owner = self
            bridge.session = session
            bridge.builder = builder
            session.delegate = bridge
            builder.delegate = bridge
            liveBridge = bridge
            liveSessionOpen = true
            let start = workoutStart ?? Date()
            session.startActivity(with: start)
            builder.beginCollection(withStart: start) { success, error in
                if let error {
                    Task { @MainActor in
                        Self.log.warning("live beginCollection failed: \(error.localizedDescription, privacy: .public)")
                    }
                    return
                }
                if !success {
                    Task { @MainActor in
                        Self.log.warning("live beginCollection returned false")
                    }
                }
            }
            Self.log.notice("started HKWorkoutSession type=\(config.activityType.rawValue)")
            return true
        } catch {
            if Self.isMissingEntitlement(error) {
                Self.entitlementMissing = true
            }
            Self.log.warning("HKWorkoutSession start failed: \(error.localizedDescription, privacy: .public)")
            liveBridge = nil
            liveSessionOpen = false
            return false
        }
    }

    private func discardLiveSessionIfNeeded() {
        if #available(iOS 26.0, *) {
            if let bridge = liveBridge as? LiveWorkoutBridge {
                bridge.session?.stopActivity(with: Date())
                bridge.session?.end()
                bridge.builder?.discardWorkout()
            }
        }
        liveBridge = nil
        liveSessionOpen = false
    }

    /// Pull session active energy for [start, end] into metrics (call before reading sessionMetrics for save).
    func finalizeSessionEnergy(start: Date, end: Date) async {
        guard let healthStore,
              let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) else { return }

        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        do {
            let sum = try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Double?, Error>) in
                let query = HKStatisticsQuery(
                    quantityType: energyType,
                    quantitySamplePredicate: predicate,
                    options: .cumulativeSum
                ) { _, stats, error in
                    if let error {
                        cont.resume(throwing: error)
                        return
                    }
                    let kcal = stats?.sumQuantity()?.doubleValue(for: .kilocalorie())
                    cont.resume(returning: kcal)
                }
                healthStore.execute(query)
            }
            if let sum, sum > 0 {
                activeEnergyKcal = sum
            }
        } catch {
            if Self.isMissingEntitlement(error) {
                Self.entitlementMissing = true
            }
            Self.log.notice("active energy query failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Write a workout to Health (best-effort). Does not duplicate Watch HR series.
    /// Returns true only when `finishWorkout` succeeded.
    @discardableResult
    func saveWorkout(
        start: Date,
        end: Date,
        distanceMeters: Double,
        localRunID: UUID,
        saveEnabled: Bool,
        isIndoor: Bool,
        activityType: HKWorkoutActivityType,
        averageHeartRateBPM: Double?,
        maxHeartRateBPM: Double? = nil,
        events: [(type: HKWorkoutEventType, date: Date)] = [],
        intervalEvents: [IntervalEvent] = []
    ) async -> Bool {
        if liveSessionOpen {
            return await finishLiveWorkout(
                start: start,
                end: end,
                distanceMeters: distanceMeters,
                localRunID: localRunID,
                saveEnabled: saveEnabled,
                isIndoor: isIndoor,
                averageHeartRateBPM: averageHeartRateBPM,
                maxHeartRateBPM: maxHeartRateBPM,
                events: events,
                intervalEvents: intervalEvents
            )
        }

        guard saveEnabled else { return false }
        guard !Self.entitlementMissing else { return false }
        guard let healthStore else { return false }
        // Same rule as the live session: Health refuses the save, so don't attempt it.
        guard canWriteWorkouts else { return false }

        let config = HKWorkoutConfiguration()
        config.activityType = activityType
        config.locationType = isIndoor ? .indoor : .outdoor

        let builder = HKWorkoutBuilder(healthStore: healthStore, configuration: config, device: .local())

        do {
            try await builderCadenceBegin(builder, start: start)

            if distanceMeters > 0,
               let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) {
                let qty = HKQuantity(unit: .meter(), doubleValue: distanceMeters)
                let sample = HKQuantitySample(type: distanceType, quantity: qty, start: start, end: end)
                try await builderCadenceAddSamples(builder, [sample])
            }

            if let kcal = activeEnergyKcal, kcal > 0,
               let energyType = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) {
                let qty = HKQuantity(unit: .kilocalorie(), doubleValue: kcal)
                let sample = HKQuantitySample(type: energyType, quantity: qty, start: start, end: end)
                try await builderCadenceAddSamples(builder, [sample])
            }

            if let avg = averageHeartRateBPM, avg > 0,
               let hrType = HKQuantityType.quantityType(forIdentifier: .heartRate) {
                let qty = HKQuantity(unit: HKUnit.count().unitDivided(by: .minute()), doubleValue: avg)
                let sample = HKQuantitySample(type: hrType, quantity: qty, start: start, end: end)
                try? await builderCadenceAddSamples(builder, [sample])
            }

            let hkEvents = events.map { Self.cadenceWorkoutEvent(type: $0.type, at: $0.date) }
            if !hkEvents.isEmpty {
                try? await builderCadenceAddEvents(builder, hkEvents)
            }

            let activities = Self.workoutActivities(
                from: intervalEvents,
                workoutStart: start,
                workoutEnd: end,
                isIndoor: isIndoor
            )
            if !activities.isEmpty {
                try? await builderCadenceAddActivities(builder, activities)
            }

            var metadata: [String: Any] = [
                "CadenceLocalRunID": localRunID.uuidString,
                HKMetadataKeyIndoorWorkout: isIndoor
            ]
            if let maxHR = maxHeartRateBPM, maxHR > 0 {
                metadata["CadenceMaximumHeartRateBPM"] = maxHR
            }
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                builder.addMetadata(metadata) { _, error in
                    if let error {
                        let message = error.localizedDescription
                        Task { @MainActor in
                            Self.log.notice("workout metadata skipped: \(message, privacy: .public)")
                        }
                    }
                    cont.resume()
                }
            }

            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                builder.endCollection(withEnd: end) { success, error in
                    if let error { cont.resume(throwing: error); return }
                    guard success else {
                        cont.resume(throwing: NSError(domain: "Cadence.HealthKit", code: 2, userInfo: [
                            NSLocalizedDescriptionKey: "endCollection failed"
                        ]))
                        return
                    }
                    cont.resume()
                }
            }

            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                builder.finishWorkout { _, error in
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                }
            }

            Self.log.notice("saved HKWorkout type=\(config.activityType.rawValue) run \(localRunID.uuidString, privacy: .public)")
            return true
        } catch {
            if Self.isMissingEntitlement(error) {
                Self.entitlementMissing = true
            }
            Self.log.warning("save workout failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    private func finishLiveWorkout(
        start: Date,
        end: Date,
        distanceMeters: Double,
        localRunID: UUID,
        saveEnabled: Bool,
        isIndoor: Bool,
        averageHeartRateBPM: Double?,
        maxHeartRateBPM: Double?,
        events: [(type: HKWorkoutEventType, date: Date)],
        intervalEvents: [IntervalEvent]
    ) async -> Bool {
        if #available(iOS 26.0, *) {
            return await finishLiveWorkoutiOS26(
                start: start,
                end: end,
                distanceMeters: distanceMeters,
                localRunID: localRunID,
                saveEnabled: saveEnabled,
                isIndoor: isIndoor,
                averageHeartRateBPM: averageHeartRateBPM,
                maxHeartRateBPM: maxHeartRateBPM,
                events: events,
                intervalEvents: intervalEvents
            )
        }
        liveSessionOpen = false
        liveBridge = nil
        return false
    }

    @available(iOS 26.0, *)
    private func finishLiveWorkoutiOS26(
        start: Date,
        end: Date,
        distanceMeters: Double,
        localRunID: UUID,
        saveEnabled: Bool,
        isIndoor: Bool,
        averageHeartRateBPM: Double?,
        maxHeartRateBPM: Double?,
        events: [(type: HKWorkoutEventType, date: Date)],
        intervalEvents: [IntervalEvent]
    ) async -> Bool {
        guard let bridge = liveBridge as? LiveWorkoutBridge,
              let session = bridge.session,
              let builder = bridge.builder else {
            liveSessionOpen = false
            liveBridge = nil
            return false
        }

        if !saveEnabled {
            session.stopActivity(with: end)
            session.end()
            builder.discardWorkout()
            liveBridge = nil
            liveSessionOpen = false
            Self.log.notice("discarded HKWorkoutSession (save off)")
            return false
        }

        if distanceMeters > 0,
           let distanceType = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning),
           builder.statistics(for: distanceType)?.sumQuantity() == nil {
            let qty = HKQuantity(unit: .meter(), doubleValue: distanceMeters)
            let sample = HKQuantitySample(type: distanceType, quantity: qty, start: start, end: end)
            try? await builderCadenceAddSamples(builder, [sample])
        }

        var metadata: [String: Any] = [
            "CadenceLocalRunID": localRunID.uuidString,
            HKMetadataKeyIndoorWorkout: isIndoor
        ]
        if let maxHR = maxHeartRateBPM, maxHR > 0 {
            metadata["CadenceMaximumHeartRateBPM"] = maxHR
        }
        try? await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            builder.addMetadata(metadata) { _, error in
                if let error {
                    let message = error.localizedDescription
                    Task { @MainActor in
                        Self.log.notice("live metadata skipped: \(message, privacy: .public)")
                    }
                }
                cont.resume()
            }
        }

        let lapEvents = events.compactMap { item -> HKWorkoutEvent? in
            guard item.type == .lap else { return nil }
            return Self.cadenceWorkoutEvent(type: .lap, at: item.date)
        }
        if !lapEvents.isEmpty {
            try? await builderCadenceAddEvents(builder, lapEvents)
        }

        let activities = Self.workoutActivities(
            from: intervalEvents,
            workoutStart: start,
            workoutEnd: end,
            isIndoor: isIndoor
        )
        if !activities.isEmpty {
            try? await builderCadenceAddActivities(builder, activities)
        }

        let saved = await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            var resumed = false
            let resumeOnce: (Bool) -> Void = { value in
                guard !resumed else { return }
                resumed = true
                cont.resume(returning: value)
            }
            bridge.finishHandler = { success in resumeOnce(success) }
            session.stopActivity(with: end)
            session.end()
            Task {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                await MainActor.run { resumeOnce(false) }
            }
        }
        liveBridge = nil
        liveSessionOpen = false
        if saved {
            Self.log.notice("finished live HKWorkout run \(localRunID.uuidString, privacy: .public)")
        } else {
            Self.log.warning("live HKWorkout finish returned no workout")
        }
        return saved
    }

    fileprivate func ingestLiveStatistics(from builder: HKWorkoutBuilder, types: Set<HKSampleType>) {
        let bpmUnit = HKUnit.count().unitDivided(by: .minute())
        for type in types {
            guard let quantityType = type as? HKQuantityType else { continue }
            let stats = builder.statistics(for: quantityType)
            if quantityType.identifier == HKQuantityTypeIdentifier.heartRate.rawValue {
                if let latest = stats?.mostRecentQuantity()?.doubleValue(for: bpmUnit), latest > 0 {
                    heartRate = Int(latest.rounded())
                    isConnected = true
                    maxBPM = max(maxBPM, latest)
                }
                if let avg = stats?.averageQuantity()?.doubleValue(for: bpmUnit), avg > 0 {
                    bpmSum = avg
                    bpmCount = 1
                }
            } else if quantityType.identifier == HKQuantityTypeIdentifier.activeEnergyBurned.rawValue {
                if let kcal = stats?.sumQuantity()?.doubleValue(for: .kilocalorie()), kcal > 0 {
                    activeEnergyKcal = kcal
                }
            }
        }
    }

    @available(iOS 26.0, *)
    fileprivate func liveSessionDidChange(to state: HKWorkoutSessionState, date: Date) {
        guard let builder = (liveBridge as? LiveWorkoutBridge)?.builder else { return }
        switch state {
        case .ended:
            builder.endCollection(withEnd: date) { [weak self] success, error in
                Task { @MainActor in
                    await self?.completeLiveEndCollection(success: success, error: error)
                }
            }
        case .stopped:
            break
        default:
            break
        }
    }

    @available(iOS 26.0, *)
    private func completeLiveEndCollection(success: Bool, error: Error?) async {
        if let error {
            Self.log.warning("live endCollection: \(error.localizedDescription, privacy: .public)")
        }
        guard success, error == nil, let builder = (liveBridge as? LiveWorkoutBridge)?.builder else {
            (liveBridge as? LiveWorkoutBridge)?.consumeFinish(false)
            return
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            builder.finishWorkout { [weak self] workout, finishError in
                Task { @MainActor in
                    if let finishError {
                        Self.log.warning("live finishWorkout: \(finishError.localizedDescription, privacy: .public)")
                    }
                    (self?.liveBridge as? LiveWorkoutBridge)?.consumeFinish(workout != nil && finishError == nil)
                    cont.resume()
                }
            }
        }
    }

    fileprivate func liveSessionFailed(_ error: Error) {
        if Self.isMissingEntitlement(error) {
            Self.entitlementMissing = true
        }
        Self.log.warning("HKWorkoutSession failed: \(error.localizedDescription, privacy: .public)")
        if #available(iOS 26.0, *), let bridge = liveBridge as? LiveWorkoutBridge {
            bridge.consumeFinish(false)
        }
        liveSessionOpen = false
    }

    // MARK: - Private

    private static var readTypes: Set<HKObjectType> {
        var types = Set<HKObjectType>()
        if let hr = HKQuantityType.quantityType(forIdentifier: .heartRate) { types.insert(hr) }
        if let rhr = HKQuantityType.quantityType(forIdentifier: .restingHeartRate) { types.insert(rhr) }
        if let mass = HKQuantityType.quantityType(forIdentifier: .bodyMass) { types.insert(mass) }
        // Onboarding pre-fills the profile from these instead of making people type them.
        if let height = HKQuantityType.quantityType(forIdentifier: .height) { types.insert(height) }
        if let dob = HKObjectType.characteristicType(forIdentifier: .dateOfBirth) { types.insert(dob) }
        if let sex = HKObjectType.characteristicType(forIdentifier: .biologicalSex) { types.insert(sex) }
        if let vo2 = HKQuantityType.quantityType(forIdentifier: .vo2Max) { types.insert(vo2) }
        if let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) { types.insert(energy) }
        if let dist = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) { types.insert(dist) }
        // Optional recovery context for the Exertion model (RecoverySignals); read only, kept on device.
        if let hrv = HKQuantityType.quantityType(forIdentifier: .heartRateVariabilitySDNN) { types.insert(hrv) }
        if let sleep = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) { types.insert(sleep) }
        types.insert(HKObjectType.workoutType())
        return types
    }

    private static var shareTypes: Set<HKSampleType> {
        var types = Set<HKSampleType>()
        types.insert(HKObjectType.workoutType())
        if let dist = HKQuantityType.quantityType(forIdentifier: .distanceWalkingRunning) { types.insert(dist) }
        if let energy = HKQuantityType.quantityType(forIdentifier: .activeEnergyBurned) { types.insert(energy) }
        if let hr = HKQuantityType.quantityType(forIdentifier: .heartRate) { types.insert(hr) }
        return types
    }

    struct ProfileFill {
        var birthYear: Int?
        var isFemale: Bool?
        var heightCm: Double?
        var weightKg: Double?

        var isEmpty: Bool { birthYear == nil && isFemale == nil && heightCm == nil && weightKg == nil }
    }

    /// Whatever the user shared from Health for the onboarding profile; missing values stay nil.
    func readProfileFill() async -> ProfileFill {
        guard let store = healthStore else { return ProfileFill() }
        var fill = ProfileFill()
        if let dob = try? store.dateOfBirthComponents(), let year = dob.year {
            fill.birthYear = year
        }
        if let sex = try? store.biologicalSex().biologicalSex {
            switch sex {
            case .female: fill.isFemale = true
            case .male: fill.isFemale = false
            default: break
            }
        }
        fill.heightCm = await latestValue(.height, unit: .meterUnit(with: .centi))
        fill.weightKg = await latestValue(.bodyMass, unit: .gramUnit(with: .kilo))
        return fill
    }

    /// HRV and sleep before `date`, for the Exertion model. Missing data, a declined permission or
    /// no tracker: `.none`, and the model works as it does without them.
    func recoveryContext(before date: Date) async -> RecoveryContext {
        guard healthStore != nil, !Self.entitlementMissing else { return .none }
        let hrvStart = date.addingTimeInterval(-Double(RecoverySignals.hrvWindowDays + 1) * 86_400)
        let sleepStart = date.addingTimeInterval(
            -Double(RecoverySignals.sleepRecentNights + RecoverySignals.sleepWindowNights + 2) * 86_400
        )
        var daily: [Date: [Double]] = [:]
        if let type = HKQuantityType.quantityType(forIdentifier: .heartRateVariabilitySDNN) {
            let ms = HKUnit.secondUnit(with: .milli)
            for sample in await samples(of: type, from: hrvStart, to: date) {
                guard let q = sample as? HKQuantitySample else { continue }
                daily[Calendar.current.startOfDay(for: q.startDate), default: []].append(q.quantity.doubleValue(for: ms))
            }
        }
        var asleep: [DateInterval] = []
        if let type = HKCategoryType.categoryType(forIdentifier: .sleepAnalysis) {
            let asleepValues = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
            asleep = await samples(of: type, from: sleepStart, to: date)
                .compactMap { $0 as? HKCategorySample }
                .filter { asleepValues.contains($0.value) && $0.endDate > $0.startDate }
                .map { DateInterval(start: $0.startDate, end: min($0.endDate, date)) }
        }
        let hrvByDay = daily.mapValues { $0.reduce(0, +) / Double($0.count) }
        return RecoveryContext(
            hrvLow: RecoverySignals.hrvLow(daily: hrvByDay, runDate: date),
            sleepShort: RecoverySignals.sleepShort(nights: RecoverySignals.hoursPerNight(asleep), runDate: date)
        )
    }

    private func samples(of type: HKSampleType, from start: Date, to end: Date) async -> [HKSample] {
        guard let healthStore else { return [] }
        let predicate = HKQuery.predicateForSamples(withStart: start, end: end, options: .strictEndDate)
        return await withCheckedContinuation { continuation in
            let query = HKSampleQuery(sampleType: type, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, _ in
                continuation.resume(returning: samples ?? [])
            }
            healthStore.execute(query)
        }
    }

    private func latestValue(_ id: HKQuantityTypeIdentifier, unit: HKUnit) async -> Double? {
        await withCheckedContinuation { continuation in
            fetchLatest(id, unit: unit) { continuation.resume(returning: $0) }
        }
    }

    private func prefetchProfileMetrics() {
        guard healthStore != nil else { return }
        fetchLatest(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute())) { [weak self] v in
            self?.restingHeartRateBPM = v
        }
        fetchLatest(.bodyMass, unit: .gramUnit(with: .kilo)) { [weak self] v in
            self?.bodyMassKg = v
        }
        fetchLatest(.vo2Max, unit: HKUnit(from: "ml/kg*min")) { [weak self] v in
            self?.vo2Max = v
        }
    }

    private func fetchLatest(
        _ id: HKQuantityTypeIdentifier,
        unit: HKUnit,
        completion: @escaping (Double?) -> Void
    ) {
        guard let healthStore,
              let type = HKQuantityType.quantityType(forIdentifier: id) else {
            completion(nil)
            return
        }
        let sort = NSSortDescriptor(key: HKSampleSortIdentifierEndDate, ascending: false)
        let query = HKSampleQuery(sampleType: type, predicate: nil, limit: 1, sortDescriptors: [sort]) { _, samples, error in
            Task { @MainActor in
                if Self.isMissingEntitlement(error) {
                    Self.entitlementMissing = true
                    completion(nil)
                    return
                }
                guard let sample = samples?.first as? HKQuantitySample else {
                    completion(nil)
                    return
                }
                completion(sample.quantity.doubleValue(for: unit))
            }
        }
        healthStore.execute(query)
    }

    private func startHeartRateQuery() {
        guard let healthStore,
              let heartRateType = HKQuantityType.quantityType(forIdentifier: .heartRate) else { return }

        if let hrQuery {
            healthStore.stop(hrQuery)
        }

        let start = workoutStart ?? Date()
        let predicate = HKQuery.predicateForSamples(withStart: start, end: nil)

        let query = HKAnchoredObjectQuery(
            type: heartRateType,
            predicate: predicate,
            anchor: nil,
            limit: HKObjectQueryNoLimit
        ) { [weak self] _, samples, _, _, error in
            Task { @MainActor in
                self?.ingestHR(samples: samples, error: error)
            }
        }
        query.updateHandler = { [weak self] _, samples, _, _, error in
            Task { @MainActor in
                self?.ingestHR(samples: samples, error: error)
            }
        }
        hrQuery = query
        healthStore.execute(query)
    }

    private func ingestHR(samples: [HKSample]?, error: Error?) {
        if Self.isMissingEntitlement(error) {
            Self.entitlementMissing = true
            stopWorkoutSession()
            return
        }
        guard let samples else { return }
        let unit = HKUnit.count().unitDivided(by: .minute())
        for sample in samples {
            guard let qty = sample as? HKQuantitySample else { continue }
            let bpm = qty.quantity.doubleValue(for: unit)
            guard bpm > 0 else { continue }
            heartRate = Int(bpm.rounded())
            isConnected = true
            maxBPM = max(maxBPM, bpm)
            // Live session average comes from builder statistics; don't double-count samples.
            if !liveSessionOpen {
                bpmSum += bpm
                bpmCount += 1
            }
        }
    }

    private static func workoutActivities(
        from events: [IntervalEvent],
        workoutStart: Date,
        workoutEnd: Date,
        isIndoor: Bool
    ) -> [HKWorkoutActivity] {
        guard events.count >= 1 else { return [] }
        let ordered = events.sorted { $0.startedAtOffset < $1.startedAtOffset }
        var activities: [HKWorkoutActivity] = []
        for (index, event) in ordered.enumerated() {
            let start = workoutStart.addingTimeInterval(max(0, event.startedAtOffset))
            let end: Date = {
                if index + 1 < ordered.count {
                    return workoutStart.addingTimeInterval(max(0, ordered[index + 1].startedAtOffset))
                }
                return workoutEnd
            }()
            guard end > start else { continue }
            let config = HKWorkoutConfiguration()
            config.activityType = activityType(forIntervalTitle: event.title, kindRaw: event.kindRaw)
            config.locationType = isIndoor ? .indoor : .outdoor
            let activity = HKWorkoutActivity(
                workoutConfiguration: config,
                start: start,
                end: end,
                metadata: nil
            )
            activities.append(activity)
        }
        return activities
    }

    private static func activityType(forIntervalTitle title: String, kindRaw: String) -> HKWorkoutActivityType {
        if kindRaw == HIITSegmentKind.reps.rawValue {
            return .functionalStrengthTraining
        }
        let t = title.lowercased()
        if t.contains("rest") || t.contains("recover") || t.contains("walk") {
            return .preparationAndRecovery
        }
        if t.contains("cool") {
            return .cooldown
        }
        if t.contains("warm") {
            return .flexibility
        }
        return .running
    }

    private func builderCadenceBegin(_ builder: HKWorkoutBuilder, start: Date) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            builder.beginCollection(withStart: start) { success, error in
                if let error { cont.resume(throwing: error); return }
                guard success else {
                    cont.resume(throwing: NSError(domain: "Cadence.HealthKit", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "beginCollection failed"
                    ]))
                    return
                }
                cont.resume()
            }
        }
    }

    private func builderCadenceAddSamples(_ builder: HKWorkoutBuilder, _ samples: [HKSample]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            builder.add(samples) { _, error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }
    }

    private func builderCadenceAddEvents(_ builder: HKWorkoutBuilder, _ events: [HKWorkoutEvent]) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            builder.addWorkoutEvents(events) { _, error in
                if let error { cont.resume(throwing: error) } else { cont.resume() }
            }
        }
    }

    private func builderCadenceAddActivities(_ builder: HKWorkoutBuilder, _ activities: [HKWorkoutActivity]) async throws {
        for activity in activities {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                builder.addWorkoutActivity(activity) { _, error in
                    if let error { cont.resume(throwing: error) } else { cont.resume() }
                }
            }
        }
    }

    private static func cadenceWorkoutEvent(type: HKWorkoutEventType, at date: Date) -> HKWorkoutEvent {
        let interval = DateInterval(start: date, duration: 0)
        return HKWorkoutEvent(type: type, dateInterval: interval, metadata: nil)
    }

    private static func isMissingEntitlement(_ error: Error?) -> Bool {
        guard let error else { return false }
        let ns = error as NSError
        if ns.domain == "com.apple.healthkit", ns.code == 4 { return true }
        let text = error.localizedDescription.lowercased()
        return text.contains("entitlement") || text.contains("missing com.apple.developer.healthkit")
    }
}

// MARK: - iOS 26 live session bridge (HealthKit delegates are NSObject)

@available(iOS 26.0, *)
private final class LiveWorkoutBridge: NSObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate, @unchecked Sendable {
    weak var owner: HealthKitWorkoutService?
    var session: HKWorkoutSession?
    var builder: HKLiveWorkoutBuilder?
    var finishHandler: ((Bool) -> Void)?

    func consumeFinish(_ success: Bool) {
        let handler = finishHandler
        finishHandler = nil
        handler?(success)
    }

    func workoutSession(
        _ workoutSession: HKWorkoutSession,
        didChangeTo toState: HKWorkoutSessionState,
        from fromState: HKWorkoutSessionState,
        date: Date
    ) {
        Task { @MainActor in
            self.owner?.liveSessionDidChange(to: toState, date: date)
        }
    }

    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.owner?.liveSessionFailed(error)
        }
    }

    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        Task { @MainActor in
            self.owner?.ingestLiveStatistics(from: workoutBuilder, types: collectedTypes)
        }
    }

    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
}
