import Foundation

/// Fitness tests for the non-USMC skins (Army AFT, Navy PRT, Air Force PFA, Space Force HPA,
/// Coast Guard PFT). USMC PFT/CFT keep their own tables in `PFTCFTScoring`.
///
/// Same in-app model as the USMC tables: each event is linear between the minimum passing
/// standard (`minPoints`) and the 100%-of-event standard (`maxPoints`) for an age band and sex.
/// Below the minimum the event scores 0. Anchors come from published 2025–26 charts (Army
/// scoring scales Jun 2025, Navy Guide-5A Dec 2025, AFPC PFRA charts Mar 2026, Space Force HPA
/// 2026, Coast Guard servicewide minimums 2026); cells marked `est.` were not in any source and
/// are interpolated. A training estimate, not an official score.
enum BranchFitnessScoring {

    enum Measure {
        /// Higher is better, whole numbers.
        case reps
        case pounds
        /// Higher is better (plank hold).
        case holdSeconds
        /// Lower is better (runs, sprint-drag-carry).
        case timedSeconds
        /// Waist-to-height ratio; lower is better.
        case waistToHeight
        /// Done / not done (underwater swims, treading water). Required, but not in the score.
        case passFail
    }

    struct Anchor {
        /// Earns `maxPoints`.
        let best: Double
        /// Earns `minPoints`; worse than this scores 0.
        let minimum: Double
    }

    struct EventSpec {
        /// Stable key: stored in log JSON and goal event points, and shown as the label.
        let key: String
        let measure: Measure
        let maxPoints: Double
        let minPoints: Double
        /// Indexed by the test's age band.
        let male: [Anchor]
        let female: [Anchor]
        /// False when missing the minimum doesn't fail the test (Air Force WHtR).
        var minimumRequired = true
        /// Run distance when this is the test's run event (drives the exertion baseline).
        var runMiles: Double?

        /// Counts toward the score and gets goal points (pass/fail events are only required).
        var isScored: Bool { measure != .passFail }
    }

    enum Aggregation {
        case sum
        /// Navy PRT: overall score is the average of the event scores.
        case average
    }

    struct TestSpec {
        let id: ServiceFitnessTestID
        /// Lower age bound of each band, ascending.
        let bandLowerAges: [Int]
        let events: [EventSpec]
        let aggregation: Aggregation
        let rate: (_ total: Double, _ failedEvent: Bool) -> String

        var scoredEvents: [EventSpec] { events.filter(\.isScored) }

        var maxTotal: Double {
            switch aggregation {
            case .sum: scoredEvents.reduce(0) { $0 + $1.maxPoints }
            case .average: scoredEvents.map(\.maxPoints).max() ?? 0
            }
        }

        var runEvent: EventSpec? { events.first { $0.runMiles != nil } }

        func band(forAge age: Int) -> Int {
            bandLowerAges.lastIndex { age >= $0 } ?? 0
        }
    }

    // MARK: - Public API

    /// nil for USMC PFT/CFT (scored by `PFTCFTScoring`).
    static func spec(for test: ServiceFitnessTestID) -> TestSpec? {
        switch test {
        case .pft, .cft: nil
        case .aft: aft
        case .prt: prt
        case .pfa: airForcePFA
        case .hpa: spaceForceHPA
        case .cgpft: coastGuardPFT
        default: specialtySpec(for: test)
        }
    }

    static func score(
        _ test: ServiceFitnessTestID,
        values: [String: Double],
        gender: Gender,
        birthYear: Int
    ) -> FitnessTestResult? {
        guard let spec = spec(for: test) else { return nil }
        let band = spec.band(forAge: PFTCFTScoring.age(from: birthYear))
        var eventScores: [String: Int] = [:]
        var points: [Double] = []
        var failedEvent = false
        for event in spec.events {
            guard event.isScored else {
                if (values[event.key] ?? 0) < 1 { failedEvent = true }
                continue
            }
            let p = values[event.key].map { eventPoints(event, value: $0, gender: gender, band: band) } ?? 0
            if event.minimumRequired, p < event.minPoints { failedEvent = true }
            points.append(p)
            eventScores[event.key] = Int(p.rounded())
        }
        let total = aggregate(points, spec.aggregation)
        let rating = spec.rate(total, failedEvent)
        return FitnessTestResult(
            totalScore: Int(total.rounded()),
            // USMC classes don't apply; only "failed" is meaningful for shared color logic.
            classification: failedEvent ? .unqualified : .second,
            eventScores: eventScores,
            rating: rating
        )
    }

    /// Points for one event value (linear between minimum and best; 0 below minimum).
    static func eventPoints(_ event: EventSpec, value: Double, gender: Gender, band: Int) -> Double {
        guard event.isScored else { return value >= 1 ? event.maxPoints : 0 }
        let a = anchor(event, gender: gender, band: band)
        let span = a.best - a.minimum
        guard span != 0 else { return value == a.best ? event.maxPoints : 0 }
        let t = (value - a.minimum) / span
        if t < 0 { return 0 }
        if t >= 1 { return event.maxPoints }
        return event.minPoints + t * (event.maxPoints - event.minPoints)
    }

    /// Event value that earns `points` (nil below the minimum standard).
    static func eventValue(_ event: EventSpec, points: Double, gender: Gender, band: Int) -> Double? {
        guard event.isScored else { return 1 }
        let a = anchor(event, gender: gender, band: band)
        guard points >= event.minPoints else { return nil }
        let range = event.maxPoints - event.minPoints
        let t = range > 0 ? min(1, (points - event.minPoints) / range) : 1
        let raw = a.minimum + t * (a.best - a.minimum)
        switch event.measure {
        case .reps, .holdSeconds: return raw.rounded(.up)
        case .pounds: return (raw / 10).rounded(.up) * 10
        case .timedSeconds: return raw.rounded(.down)
        case .waistToHeight: return (raw * 100).rounded(.down) / 100
        case .passFail: return 1
        }
    }

    /// Starting values for the calculator / log: ~70% of the way from minimum to max points.
    static func defaultValues(_ test: ServiceFitnessTestID, gender: Gender, birthYear: Int) -> [String: Double] {
        guard let spec = spec(for: test) else { return [:] }
        let band = spec.band(forAge: PFTCFTScoring.age(from: birthYear))
        var values: [String: Double] = [:]
        for event in spec.events {
            let points = event.minPoints + 0.7 * (event.maxPoints - event.minPoints)
            values[event.key] = eventValue(event, points: points, gender: gender, band: band)
        }
        return values
    }

    /// One-line summary of logged event values in event order.
    static func summary(_ test: ServiceFitnessTestID, values: [String: Double]) -> String {
        guard let spec = spec(for: test) else { return "" }
        return spec.events.map { event in
            guard let value = values[event.key] else { return "— \(event.key)" }
            return "\(format(value, measure: event.measure)) \(event.key)"
        }.joined(separator: " · ")
    }

    /// Split a goal total across events in proportion to each event's max (largest remainder).
    /// Navy (average) gives every event the target itself.
    static func equalEventPoints(_ test: ServiceFitnessTestID, totalScore: Int) -> [String: Int] {
        guard let spec = spec(for: test) else { return [:] }
        let target = Double(max(0, min(totalScore, Int(spec.maxTotal))))
        let events = spec.scoredEvents
        if spec.aggregation == .average {
            return Dictionary(uniqueKeysWithValues: events.map { ($0.key, Int(target)) })
        }
        let shares = events.map { target * $0.maxPoints / spec.maxTotal }
        var parts = shares.map { Int($0.rounded(.down)) }
        var remainder = Int(target) - parts.reduce(0, +)
        let byFraction = shares.indices.sorted { shares[$0] - Double(parts[$0]) > shares[$1] - Double(parts[$1]) }
        for i in byFraction where remainder > 0 && Double(parts[i]) < events[i].maxPoints {
            parts[i] += 1
            remainder -= 1
        }
        return Dictionary(uniqueKeysWithValues: zip(events.map(\.key), parts))
    }

    /// Goal total from edited event points (sum, or average for Navy).
    static func totalFromEventPoints(_ test: ServiceFitnessTestID, points: [String: Int]) -> Int {
        guard let spec = spec(for: test) else { return PFTCFTScoring.totalFromEventPoints(points) }
        let values = spec.scoredEvents.map { Double(points[$0.key] ?? 0) }
        return Int(aggregate(values, spec.aggregation).rounded())
    }

    /// Human-readable physical target per event for goal event points.
    static func eventTargetLabels(
        _ test: ServiceFitnessTestID,
        points: [String: Int],
        gender: Gender,
        birthYear: Int
    ) -> [String: String] {
        guard let spec = spec(for: test) else { return [:] }
        let band = spec.band(forAge: PFTCFTScoring.age(from: birthYear))
        var labels: [String: String] = [:]
        for event in spec.events {
            let p = event.isScored ? Double(points[event.key] ?? 0) : event.maxPoints
            guard let value = eventValue(event, points: p, gender: gender, band: band) else {
                labels[event.key] = "Below minimum"
                continue
            }
            labels[event.key] = format(value, measure: event.measure)
        }
        return labels
    }

    /// Exertion Objective Baseline for non-USMC skins: the run that scores 85% of the run
    /// event's max points for age/sex, as seconds per mile (nil when the test has no run).
    static let objectiveScoreFraction = 0.85

    static func objectiveRunPaceSecondsPerMile(_ test: ServiceFitnessTestID, ageYears: Int, gender: Gender) -> TimeInterval? {
        guard let spec = spec(for: test), let run = spec.runEvent, let miles = run.runMiles else { return nil }
        let points = run.maxPoints * objectiveScoreFraction
        guard let seconds = eventValue(run, points: points, gender: gender, band: spec.band(forAge: ageYears)) else {
            return nil
        }
        return seconds / miles
    }

    static func format(_ value: Double, measure: Measure) -> String {
        switch measure {
        case .reps: return "\(Int(value)) reps"
        case .pounds: return "\(Int(value)) lb"
        case .holdSeconds, .timedSeconds:
            let total = Int(value.rounded())
            return String(format: "%d:%02d", total / 60, total % 60)
        case .waistToHeight: return String(format: "%.2f WHtR", value)
        case .passFail: return value >= 1 ? "Complete" : "Not done"
        }
    }

    // MARK: - Helpers

    private static func anchor(_ event: EventSpec, gender: Gender, band: Int) -> Anchor {
        let rows = gender == .female ? event.female : event.male
        return rows[min(max(0, band), rows.count - 1)]
    }

    private static func aggregate(_ points: [Double], _ aggregation: Aggregation) -> Double {
        let sum = points.reduce(0, +)
        switch aggregation {
        case .sum: return sum
        case .average: return points.isEmpty ? 0 : sum / Double(points.count)
        }
    }

    static func a(_ best: Double, _ minimum: Double) -> Anchor {
        Anchor(best: best, minimum: minimum)
    }

    // MARK: - Army Fitness Test (Jun 2025). Bands: 17–21, 22–31, 32–41, 42+.
    // Men = sex-neutral combat column; women = general column. 60 pts/event, 300 total to pass.

    private static let aft = TestSpec(
        id: .aft,
        bandLowerAges: [17, 22, 32, 42],
        events: [
            EventSpec(key: "Deadlift", measure: .pounds, maxPoints: 100, minPoints: 60,
                      male: [a(340, 150), a(350, 150), a(350, 140), a(340, 140)],
                      female: [a(220, 120), a(240, 120), a(220, 120), a(200, 120)]),
            EventSpec(key: "Hand-Release Push-Ups", measure: .reps, maxPoints: 100, minPoints: 60,
                      male: [a(58, 15), a(61, 14), a(59, 12), a(55, 11)],
                      female: [a(53, 11), a(48, 11), a(43, 10), a(38, 10)]),
            EventSpec(key: "Sprint-Drag-Carry", measure: .timedSeconds, maxPoints: 100, minPoints: 60,
                      male: [a(89, 148), a(90, 151), a(96, 161), a(105, 173)],
                      female: [a(115, 195), a(115, 195), a(122, 207), a(131, 231)]),
            EventSpec(key: "Plank", measure: .holdSeconds, maxPoints: 100, minPoints: 60,
                      male: [a(220, 90), a(215, 85), a(200, 70), a(200, 70)],
                      female: [a(220, 90), a(210, 80), a(200, 70), a(200, 70)]),
            // Women's 100-pt run past 21 is est.
            EventSpec(key: "2-Mile Run", measure: .timedSeconds, maxPoints: 100, minPoints: 60,
                      male: [a(802, 1197), a(805, 1185), a(822, 1244), a(870, 1324)],
                      female: [a(960, 1375), a(960, 1365), a(980, 1379), a(1030, 1410)],
                      runMiles: 2)
        ],
        aggregation: .sum,
        rate: { total, failed in
            if failed || total < 300 { return "Fail" }
            return total >= 350 ? "Pass · combat standard" : "Pass"
        }
    )

    // MARK: - Navy PRT (Guide-5A, below 5,000 ft). Bands: 17–19, 20–24, 25–39 (est.), 40+.
    // Max = 100, Probationary = 45; overall = average of events.

    private static let prt = TestSpec(
        id: .prt,
        bandLowerAges: [17, 20, 25, 40],
        events: [
            EventSpec(key: "Push-Ups", measure: .reps, maxPoints: 100, minPoints: 45,
                      male: [a(92, 42), a(87, 37), a(80, 31), a(72, 24)],
                      female: [a(51, 19), a(48, 16), a(45, 12), a(41, 7)]),
            EventSpec(key: "Forearm Plank", measure: .holdSeconds, maxPoints: 100, minPoints: 45,
                      male: [a(204, 71), a(200, 70), a(192, 68), a(184, 65)],
                      female: [a(194, 61), a(190, 60), a(183, 58), a(175, 55)]),
            EventSpec(key: "1.5-Mile Run", measure: .timedSeconds, maxPoints: 100, minPoints: 45,
                      male: [a(495, 765), a(510, 810), a(540, 870), a(570, 930)],
                      female: [a(569, 900), a(587, 930), a(622, 983), a(656, 1035)],
                      runMiles: 1.5)
        ],
        aggregation: .average,
        rate: { total, failed in
            if failed { return "Failure" }
            switch total {
            case 90...: return "Outstanding"
            case 75..<90: return "Excellent"
            case 60..<75: return "Good"
            case 50..<60: return "Satisfactory"
            default: return "Probationary"
            }
        }
    )

    // MARK: - Air Force PFA (2026: 50 cardio / 15 strength / 15 core / 20 WHtR).
    // Bands: <25, 25–34, 35–44, 45+ (45+ and most women's strength/core rows est.).

    private static let airForceRun = EventSpec(
        key: "2-Mile Run", measure: .timedSeconds, maxPoints: 50, minPoints: 35,
        male: [a(805, 1185), a(822, 1244), a(845, 1324), a(890, 1400)],
        female: [a(930, 1523), a(950, 1560), a(980, 1610), a(1030, 1680)],
        runMiles: 2
    )

    private static let airForcePushUps = EventSpec(
        key: "Push-Ups (1 min)", measure: .reps, maxPoints: 15, minPoints: 2.5,
        male: [a(67, 30), a(57, 24), a(52, 21), a(46, 18)],
        female: [a(50, 15), a(45, 13), a(40, 11), a(35, 9)]
    )

    private static let airForcePlank = EventSpec(
        key: "Forearm Plank", measure: .holdSeconds, maxPoints: 15, minPoints: 2.5,
        male: [a(215, 85), a(210, 80), a(200, 70), a(195, 65)],
        female: [a(210, 85), a(205, 80), a(195, 70), a(190, 65)]
    )

    private static let airForcePFA = TestSpec(
        id: .pfa,
        bandLowerAges: [17, 25, 35, 45],
        events: [
            airForceRun,
            airForcePushUps,
            airForcePlank,
            // 20 pts at ≤ 0.49, linear to 0 at 0.60; same for every age and sex.
            EventSpec(key: "Waist-to-Height", measure: .waistToHeight, maxPoints: 20, minPoints: 0,
                      male: [a(0.49, 0.60)], female: [a(0.49, 0.60)], minimumRequired: false)
        ],
        aggregation: .sum,
        rate: { total, failed in
            if failed || total < 75 { return "Unsatisfactory" }
            return total >= 90 ? "Excellent" : "Satisfactory"
        }
    )

    // MARK: - Space Force HPA (2026): Air Force events without WHtR — 80 pts, 60 to pass.

    private static let spaceForceHPA = TestSpec(
        id: .hpa,
        bandLowerAges: [17, 25, 35, 45],
        events: [airForceRun, airForcePushUps, airForcePlank],
        aggregation: .sum,
        rate: { total, failed in
            failed || total < 60 ? "Not ready" : "Ready"
        }
    )

    // MARK: - Coast Guard PFT (2026). Bands: <30, 30–39, 40–49, 50+.
    // 45 pts at the servicewide minimum, 100 at the Navy PRT max (plank capped at 3:24);
    // 300 total. Women's 30–59 minimums and the 50+ maxima are est.

    private static let coastGuardPFT = TestSpec(
        id: .cgpft,
        bandLowerAges: [17, 30, 40, 50],
        events: [
            EventSpec(key: "Push-Ups (1 min)", measure: .reps, maxPoints: 100, minPoints: 45,
                      male: [a(87, 29), a(80, 24), a(72, 18), a(65, 13)],
                      female: [a(48, 15), a(45, 13), a(41, 11), a(36, 9)]),
            EventSpec(key: "Forearm Plank", measure: .holdSeconds, maxPoints: 100, minPoints: 45,
                      male: [a(204, 78), a(192, 75), a(184, 72), a(175, 69)],
                      female: [a(190, 69), a(183, 66), a(175, 62), a(165, 58)]),
            EventSpec(key: "1.5-Mile Run", measure: .timedSeconds, maxPoints: 100, minPoints: 45,
                      male: [a(510, 749), a(540, 773), a(570, 830), a(610, 914)],
                      female: [a(587, 905), a(622, 960), a(656, 1050), a(700, 1150)],
                      runMiles: 1.5)
        ],
        aggregation: .sum,
        rate: { _, failed in failed ? "Fail" : "Pass" }
    )
}
