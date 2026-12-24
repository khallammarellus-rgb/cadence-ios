import Foundation
import SwiftData

struct LapSplitRecord: Codable, Identifiable {
    var id: Int { lapNumber }
    let lapNumber: Int
    /// Full precision (includes fractional seconds / ms for lap mode).
    let durationSeconds: TimeInterval
    let distanceMeters: Double
}

struct RouteCoordinate: Codable {
    let latitude: Double
    let longitude: Double
    let timestamp: Date?
    let speedMetersPerSecond: Double?

    init(
        latitude: Double,
        longitude: Double,
        timestamp: Date? = nil,
        speedMetersPerSecond: Double? = nil
    ) {
        self.latitude = latitude
        self.longitude = longitude
        self.timestamp = timestamp
        self.speedMetersPerSecond = speedMetersPerSecond
    }
}

struct HeartRateSample: Codable, Identifiable, Hashable {
    var id: TimeInterval { offsetSeconds }
    /// Seconds from workout start
    let offsetSeconds: TimeInterval
    let bpm: Double
}

struct IntervalEvent: Codable, Identifiable, Hashable {
    var id: Int { segmentIndex }
    let segmentIndex: Int
    let title: String
    let kindRaw: String
    /// Seconds from workout start when this segment began
    let startedAtOffset: TimeInterval
}

struct EffortRatingInputs: Codable, Hashable {
    var effortGiven: Int      // 1…5
    var shortnessOfBreath: Int
    var muscleFatigue: Int
    var computedScore: Double?
    /// Average BPM captured for this Effort Log (nil if no HR samples).
    var averageHeartRateBPM: Int?
    /// 0…1 Karvonen intensity used in score (nil if no HR).
    var hrIntensityFraction: Double?
    /// Feels-like °F used when scoring (nil if weather unavailable).
    var feelsLikeF: Double? = nil
    /// Relative humidity % used when scoring.
    var humidity: Int? = nil
    /// Institutional Objective Baseline (286-standard synthetic) at log time.
    var objectiveBaseline: Double? = nil
    /// Personal baseline (median of recent scores) at log time, if available.
    var personalBaseline: Double? = nil
    /// Cost / output indices for Phase 2 drift (optional; decode-default nil).
    var costIndex: Double? = nil
    var outputIndex: Double? = nil
    var heatMultiplier: Double? = nil
    /// Residual cost vs expected (cost − â − b̂·output − ĉ·heat) after this log.
    var costResidual: Double? = nil
    /// Combined strain tier raw value (`CombinedStrainTier`).
    var strainTierRaw: String? = nil
    /// Plain-language pattern note for the individual (no diagnosis names).
    var strainPlainLanguage: String? = nil
    /// Phase 3: costIndex − objectiveCostReference (same-day OEI residual).
    var objectiveResidual: Double? = nil
    /// Alias stored for clarity / charts (same value as residual in v1).
    var objectiveEfficiencyIndex: Double? = nil
    /// Recovery / easy session — scored, but left out of the personal baseline and both trend tracks.
    var isRecoverySession: Bool = false
    /// When false, score may still be shown once but is not kept in exertion history / drift.
    var countsTowardExertionHistory: Bool = true
    /// Apple Weather UV index and daylight when the log was saved (nil without weather or before v2).
    var uvIndex: Int? = nil
    var isDaylight: Bool? = nil
    /// False when heart rate was filled in or estimated rather than measured on this run.
    var heartRateMeasured: Bool? = nil
    /// Heat horizon level (`HeatHorizonLevel.rawValue`) and its factors (`HeatHorizonFactor` raw values).
    var heatHorizonLevel: Int? = nil
    var heatHorizonFactors: [String]? = nil
    var heatPlainLanguage: String? = nil
    /// `OvertrainingPattern.rawValue` when the pattern was Watch or Risk.
    var overtrainingPatternRaw: String? = nil
    var easyRunFeltHard: Bool? = nil
    var unusualEffort: Bool? = nil
    /// Symptom check-in: why it was shown (`CheckInReason.rawValue`; nil when not shown) and the
    /// answers (`CheckInSymptom` raw values; nil when skipped, empty when none applied).
    var checkInReason: String? = nil
    var symptoms: [String]? = nil
    /// Heat horizon from conditions and recent days only, before the run (tracked, not shown).
    var preRunHeatLevel: Int? = nil
    var preRunHeatFactors: [String]? = nil
    var preRunFeelsLikeF: Double? = nil
    /// Saved so a history replay never has to decode the run's samples or interval events.
    var peakHeartRateBPM: Double? = nil
    var workDensity: Double? = nil
    /// Exertion model that wrote this log (2 = two-lane heat + overtraining model; nil = first engine).
    var modelVersion: Int? = nil
    /// Recovery context at the run (RecoverySignals), only for runners whose tracker writes HRV or sleep.
    /// Kept on this iPhone: the backup and CloudKit leave both out.
    var recoveryHRVLow: Bool? = nil
    var recoverySleepShort: Bool? = nil
}

@Model
final class RunSession: Identifiable {
    var id: UUID
    var startedAt: Date
    var endedAt: Date?
    var distanceMeters: Double
    var durationSeconds: TimeInterval
    var averagePaceSecondsPerMile: TimeInterval?
    var runModeRaw: String
    var gpsEnabled: Bool
    var treadmillMode: Bool
    var routeJSON: String?
    var lapSplitsJSON: String?
    var hiitRoundsCompleted: Int?
    /// Optional telemetry (lightweight JSON) — nil for older sessions.
    var heartRateSamplesJSON: String?
    var intervalEventsJSON: String?
    var workoutConfigJSON: String?
    var effortRatingJSON: String?
    /// True when GPS polyline was scrambled for OCONUS privacy (local only).
    var routeObfuscated: Bool = false
    /// Local `UserProfile.id` of the runner who completed this session (multi-user / org risk).
    var ownerUserID: UUID? = nil
    /// Optional HealthKit profile/session metrics for exertion (resting HR, energy, VO₂, mass).
    var healthKitMetricsJSON: String? = nil
    /// True after this run was written to Apple Health on this iPhone.
    var savedToAppleHealth: Bool = false
    /// Brought back from the history backup. Never uploaded or posted to friends or units again:
    /// the summary went out when the run was recorded, and a backup is not a trusted source.
    var restoredFromBackup: Bool = false
    /// What was done in a format-v2 workout (`WorkoutResult`: AMRAP rounds, reps per set…); nil for other runs.
    var workoutResultJSON: String? = nil

    init(
        id: UUID = UUID(),
        startedAt: Date = .now,
        endedAt: Date? = nil,
        distanceMeters: Double = 0,
        durationSeconds: TimeInterval = 0,
        averagePaceSecondsPerMile: TimeInterval? = nil,
        runMode: RunMode,
        gpsEnabled: Bool,
        treadmillMode: Bool,
        route: [RouteCoordinate] = [],
        lapSplits: [LapSplitRecord] = [],
        hiitRoundsCompleted: Int? = nil,
        heartRateSamples: [HeartRateSample] = [],
        intervalEvents: [IntervalEvent] = [],
        workoutConfigJSON: String? = nil,
        effortRating: EffortRatingInputs? = nil,
        routeObfuscated: Bool = false,
        ownerUserID: UUID? = nil,
        healthKitMetrics: HealthKitSessionMetrics? = nil,
        savedToAppleHealth: Bool = false,
        workoutResultJSON: String? = nil
    ) {
        self.id = id
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.averagePaceSecondsPerMile = averagePaceSecondsPerMile
        self.runModeRaw = runMode.rawValue
        self.gpsEnabled = gpsEnabled
        self.treadmillMode = treadmillMode
        self.hiitRoundsCompleted = hiitRoundsCompleted
        self.routeJSON = Self.encodeRoute(route)
        self.lapSplitsJSON = Self.encodeLapSplits(lapSplits)
        self.heartRateSamplesJSON = Self.encodeJSON(heartRateSamples)
        self.intervalEventsJSON = Self.encodeJSON(intervalEvents)
        self.workoutConfigJSON = workoutConfigJSON
        self.effortRatingJSON = effortRating.flatMap { Self.encodeJSON($0) }
        self.routeObfuscated = routeObfuscated
        self.ownerUserID = ownerUserID
        self.healthKitMetricsJSON = healthKitMetrics.flatMap { Self.encodeJSON($0) }
        self.savedToAppleHealth = savedToAppleHealth
        self.workoutResultJSON = workoutResultJSON
    }

    var runMode: RunMode {
        RunMode(rawValue: runModeRaw) ?? .distance
    }

    var analysisTitle: String {
        if isQuickRunSession { return "Quick Run Analysis" }
        switch runMode {
        case .distance: return "Distance Run Analysis"
        case .time: return "Timed Run Analysis"
        case .lap: return "Lap Analysis"
        case .hiit: return "HIIT Analysis"
        case .fartlek: return "Fartlek Analysis"
        }
    }

    /// Open-ended Begin path (stored in workoutConfigJSON as kind=quickRun).
    var isQuickRunSession: Bool {
        guard let raw = workoutConfigJSON,
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let kind = obj["kind"] as? String else {
            return false
        }
        return kind == "quickRun"
    }

    var route: [RouteCoordinate] {
        Self.decodeRoute(routeJSON)
    }

    var lapSplits: [LapSplitRecord] {
        Self.decodeLapSplits(lapSplitsJSON)
    }

    var heartRateSamples: [HeartRateSample] {
        Self.decodeJSON(heartRateSamplesJSON) ?? []
    }

    /// Mean BPM from samples when present.
    var averageHeartRateBPM: Int? {
        let samples = heartRateSamples
        guard !samples.isEmpty else { return nil }
        let mean = samples.map(\.bpm).reduce(0, +) / Double(samples.count)
        return Int(mean.rounded())
    }

    var intervalEvents: [IntervalEvent] {
        Self.decodeJSON(intervalEventsJSON) ?? []
    }

    var effortRating: EffortRatingInputs? {
        Self.decodeJSON(effortRatingJSON)
    }

    var workoutResult: WorkoutResult? {
        WorkoutResult.decode(from: workoutResultJSON)
    }

    /// HealthKit-backed metrics captured at run end (optional).
    var healthKitMetrics: HealthKitSessionMetrics? {
        Self.decodeJSON(healthKitMetricsJSON)
    }

    static func encodeRoute(_ route: [RouteCoordinate]) -> String? {
        encodeJSON(route)
    }

    static func decodeRoute(_ json: String?) -> [RouteCoordinate] {
        decodeJSON(json) ?? []
    }

    static func encodeLapSplits(_ splits: [LapSplitRecord]) -> String? {
        encodeJSON(splits)
    }

    static func decodeLapSplits(_ json: String?) -> [LapSplitRecord] {
        decodeJSON(json) ?? []
    }

    static func encodeJSON<T: Encodable>(_ value: T) -> String? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func decodeJSON<T: Decodable>(_ json: String?) -> T? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

extension RunSession {
    /// Every stored property except the per-sample JSON (route, lap splits, heart-rate samples, interval
    /// events), which is most of a run's size: a one-hour route alone is a few hundred KB. Fetches that only
    /// need summaries pass this as `propertiesToFetch`; reading a skipped property still loads it on demand.
    static let summaryProperties: [PartialKeyPath<RunSession>] = [
        \.id, \.startedAt, \.endedAt, \.distanceMeters, \.durationSeconds, \.averagePaceSecondsPerMile,
        \.runModeRaw, \.gpsEnabled, \.treadmillMode, \.hiitRoundsCompleted, \.workoutConfigJSON,
        \.effortRatingJSON, \.routeObfuscated, \.ownerUserID, \.healthKitMetricsJSON,
        \.savedToAppleHealth, \.restoredFromBackup, \.workoutResultJSON
    ]

    /// Every run's id and nothing else, for membership checks.
    static var idsOnly: FetchDescriptor<RunSession> {
        var descriptor = FetchDescriptor<RunSession>()
        descriptor.propertiesToFetch = [\.id]
        return descriptor
    }

    /// All runs, newest first, without the per-sample JSON (see `summaryProperties`).
    static var summariesNewestFirst: FetchDescriptor<RunSession> {
        var descriptor = FetchDescriptor<RunSession>(sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        descriptor.propertiesToFetch = summaryProperties
        return descriptor
    }
}
