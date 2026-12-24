import Foundation

// Builds the exertion model's view of saved runs (ExertionRunRecord) from RunSession and its
// Exertion log. App-only: the simulation harness builds records directly.
//
// Heart rate counts as measured only when it came from Apple Health or live samples for that
// run. Logs written before the two-lane model could store a filled-in average; those are
// recognisable (no Health average and no samples) and are not trusted as measured.

/// Weather captured when the Exertion log is saved.
struct ExertionWeather: Equatable {
    var feelsLikeF: Double?
    var uvIndex: Int?
    var isDaylight: Bool?
}

/// Ratings being edited on the sheet (they override the saved log for the run being logged).
struct ExertionRatings: Equatable {
    var effort: Int
    var breath: Int
    var fatigue: Int
    var isRecovery: Bool
}

extension ExertionRunRecord {
    init(session: RunSession, rating: EffortRatingInputs?, ratings: ExertionRatings? = nil, weather: ExertionWeather? = nil, includeDrift: Bool = false) {
        let hk = session.healthKitMetrics
        // Per-sample JSON is most of a run's size: decode it only for the run being logged and for
        // older logs that saved neither a measured average nor a peak.
        let savedAverage = rating?.heartRateMeasured == true ? rating?.averageHeartRateBPM.map(Double.init) : nil
        let average = hk?.averageHeartRateBPM ?? savedAverage
        let peak = hk?.maxHeartRateBPM ?? rating?.peakHeartRateBPM
        let samples = includeDrift || average == nil || peak == nil ? session.heartRateSamples : []
        self.init(
            startedAt: session.startedAt,
            durationSeconds: session.durationSeconds,
            distanceMeters: session.distanceMeters,
            paceSecondsPerMile: session.averagePaceSecondsPerMile,
            effort: ratings?.effort ?? rating?.effortGiven,
            breath: ratings?.breath ?? rating?.shortnessOfBreath,
            fatigue: ratings?.fatigue ?? rating?.muscleFatigue,
            averageHeartRateBPM: average ?? ExertionScoreCalculator.averageBPM(from: samples),
            peakHeartRateBPM: peak ?? samples.map(\.bpm).max(),
            restingHeartRateBPM: hk?.restingHeartRateBPM,
            heartRateDrift: includeDrift ? ExertionHistory.heartRateDrift(session, samples: samples) : nil,
            feelsLikeF: weather?.feelsLikeF ?? rating?.feelsLikeF,
            uvIndex: weather?.uvIndex ?? rating?.uvIndex,
            isDaylight: weather?.isDaylight ?? rating?.isDaylight,
            isRecovery: ratings?.isRecovery ?? rating?.isRecoverySession ?? false,
            workDensity: rating?.workDensity ?? ExertionScoreCalculator.workDensity(session: session),
            activeEnergyKcal: hk?.activeEnergyKcal,
            symptoms: rating?.symptoms.map { CheckInSymptom.decode($0) },
            checkInShown: rating?.checkInReason != nil,
            hrvLow: rating?.recoveryHRVLow,
            sleepShort: rating?.recoverySleepShort
        )
    }
}

extension ExertionWeather {
    /// The weather the ticker last read, if it has one.
    init?(snapshot: TickerSnapshot) {
        guard snapshot.hasWeatherReading else { return nil }
        self.init(feelsLikeF: snapshot.feelsLikeF, uvIndex: snapshot.uvIndex, isDaylight: snapshot.isDaylight)
    }
}

enum ExertionHistory {

    static func profile(_ p: UserProfile?) -> ExertionProfile {
        ExertionProfile(ageYears: p?.ageYears, gender: p?.gender ?? .male, branch: p?.serviceBranch ?? ServiceBranchStore.current)
    }

    /// One runner's runs, oldest → newest, leaving out workouts excluded from exertion history.
    /// Runs without a log still count as heat exposure when they carry weather.
    static func records(from sessions: [RunSession], excluding excludedID: UUID?, ownerID: UUID?) -> [ExertionRunRecord] {
        sessions
            .filter { $0.id != excludedID && $0.endedAt != nil }
            .filter { s in ownerID == nil || s.ownerUserID == nil || s.ownerUserID == ownerID }
            .compactMap { s -> ExertionRunRecord? in
                let rating = s.effortRating
                if rating?.countsTowardExertionHistory == false { return nil }
                return ExertionRunRecord(session: s, rating: rating)
            }
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// Late-run vs early-run heart rate (after a 5-minute warm-up) when pace held within 5 %.
    /// Needs live samples and a timed route; nil otherwise.
    static func heartRateDrift(_ session: RunSession, samples: [HeartRateSample]) -> Double? {
        let duration = session.durationSeconds
        guard duration >= 20 * 60, samples.count >= 30 else { return nil }
        let warmUp = 5.0 * 60
        let third = (duration - warmUp) / 3
        let early = (warmUp, warmUp + third), late = (duration - third, duration)
        func meanHR(_ w: (Double, Double)) -> Double? {
            let v = samples.filter { $0.offsetSeconds >= w.0 && $0.offsetSeconds < w.1 }.map(\.bpm)
            return v.count >= 5 ? v.reduce(0, +) / Double(v.count) : nil
        }
        guard let hrEarly = meanHR(early), let hrLate = meanHR(late), hrEarly > 0,
              let speedEarly = meanSpeed(session, window: early),
              let speedLate = meanSpeed(session, window: late),
              abs(speedLate / speedEarly - 1) <= 0.05 else { return nil }
        return hrLate / hrEarly - 1
    }

    private static func meanSpeed(_ session: RunSession, window: (Double, Double)) -> Double? {
        let speeds = session.route.compactMap { c -> Double? in
            guard let t = c.timestamp, let v = c.speedMetersPerSecond, v > 0.5 else { return nil }
            let offset = t.timeIntervalSince(session.startedAt)
            return offset >= window.0 && offset < window.1 ? v : nil
        }
        return speeds.count >= 5 ? speeds.reduce(0, +) / Double(speeds.count) : nil
    }
}
