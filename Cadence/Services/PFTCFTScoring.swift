import Foundation

struct FitnessTestResult {
    let totalScore: Int
    /// USMC class. Other services' tests report their own label in `rating`.
    let classification: FitnessClass
    let eventScores: [String: Int]
    /// Display label (USMC: "1st Class"…; Army "Pass"; Navy "Excellent"…).
    let rating: String

    init(totalScore: Int, classification: FitnessClass, eventScores: [String: Int], rating: String? = nil) {
        self.totalScore = totalScore
        self.classification = classification
        self.eventScores = eventScores
        self.rating = rating ?? classification.rawValue
    }
}

enum PFTCFTScoring {
    static func age(from birthYear: Int, on date: Date = .now) -> Int {
        let year = Calendar.current.component(.year, from: date)
        return max(17, year - birthYear)
    }

    static func ageBracket(for age: Int) -> Int {
        switch age {
        case ..<27: 0
        case 27...39: 1
        case 40...45: 2
        default: 3
        }
    }

    static func scorePFT(
        pullUps: Int,
        plankSeconds: TimeInterval,
        threeMileRunSeconds: TimeInterval,
        gender: Gender,
        birthYear: Int
    ) -> FitnessTestResult {
        let age = age(from: birthYear)
        let bracket = ageBracket(for: age)

        let pullUpScore = scorePullUps(pullUps, gender: gender, bracket: bracket)
        let plankScore = scorePlank(plankSeconds)
        let runScore = scoreThreeMileRun(threeMileRunSeconds, gender: gender, bracket: bracket)

        let total = pullUpScore + plankScore + runScore
        return FitnessTestResult(
            totalScore: total,
            classification: classify(total: total, eventScores: [pullUpScore, plankScore, runScore]),
            eventScores: [
                "Pull-Ups": pullUpScore,
                "Plank": plankScore,
                "3-Mile Run": runScore
            ]
        )
    }

    static func scoreCFT(
        movementToContactSeconds: TimeInterval,
        ammoCanLifts: Int,
        maneuverUnderFireSeconds: TimeInterval,
        gender: Gender,
        birthYear: Int
    ) -> FitnessTestResult {
        let age = age(from: birthYear)
        let bracket = ageBracket(for: age)

        let mtcScore = scoreMovementToContact(movementToContactSeconds, gender: gender, bracket: bracket)
        let ammoScore = scoreAmmoCanLifts(ammoCanLifts, gender: gender, bracket: bracket)
        let mufScore = scoreManeuverUnderFire(maneuverUnderFireSeconds, gender: gender, bracket: bracket)

        let total = mtcScore + ammoScore + mufScore
        return FitnessTestResult(
            totalScore: total,
            classification: classify(total: total, eventScores: [mtcScore, ammoScore, mufScore]),
            eventScores: [
                "Movement to Contact": mtcScore,
                "Ammo Can Lifts": ammoScore,
                "Maneuver Under Fire": mufScore
            ]
        )
    }

    private static func classify(total: Int, eventScores: [Int]) -> FitnessClass {
        if eventScores.contains(where: { $0 < 40 }) { return .unqualified }
        switch total {
        case 235...: return .first
        case 200..<235: return .second
        case 150..<200: return .third
        default: return .unqualified
        }
    }

    private static func scorePullUps(_ count: Int, gender: Gender, bracket: Int) -> Int {
        let tiers: [(minimum: Int, points: Int)]
        switch (gender, bracket) {
        case (.male, 0): tiers = [(23, 100), (15, 80), (10, 70), (5, 60), (3, 40)]
        case (.male, 1): tiers = [(21, 100), (13, 80), (8, 70), (4, 60), (3, 40)]
        case (.male, 2): tiers = [(20, 100), (11, 80), (6, 70), (3, 60), (3, 40)]
        case (.male, 3): tiers = [(19, 100), (10, 80), (5, 70), (3, 60), (3, 40)]
        case (.female, 0): tiers = [(10, 100), (7, 80), (4, 70), (2, 60), (1, 40)]
        case (.female, 1): tiers = [(9, 100), (6, 80), (3, 70), (2, 60), (1, 40)]
        case (.female, 2): tiers = [(8, 100), (5, 80), (3, 70), (2, 60), (1, 40)]
        case (.female, 3): tiers = [(7, 100), (4, 80), (2, 70), (1, 60), (1, 40)]
        default: tiers = [(23, 100), (15, 80), (10, 70), (5, 60), (3, 40)]
        }
        return scoreRepetitions(count: count, tiers: tiers)
    }

    private static func scorePlank(_ seconds: TimeInterval) -> Int {
        let s = Int(seconds)
        if s >= 225 { return 100 }
        if s >= 180 { return 90 }
        if s >= 150 { return 80 }
        if s >= 120 { return 70 }
        if s >= 90 { return 60 }
        if s >= 63 { return 40 }
        return 0
    }

    private static func scoreThreeMileRun(_ seconds: TimeInterval, gender: Gender, bracket: Int) -> Int {
        let bounds = threeMileBounds(gender: gender, bracket: bracket)
        return scoreTimedEvent(seconds: seconds, best: bounds.best, worst: bounds.worst)
    }

    /// 100-pt (best) and 40-pt (worst) 3-mile times for age/sex bracket (linear MCO-style scale used in-app).
    static func threeMileBounds(gender: Gender, bracket: Int) -> (best: TimeInterval, worst: TimeInterval) {
        switch (gender, bracket) {
        case (.male, 0): return (18 * 60, 28 * 60)
        case (.male, 1): return (19 * 60, 29 * 60)
        case (.male, 2): return (20 * 60, 30 * 60)
        case (.male, 3): return (21 * 60, 31 * 60)
        case (.female, 0): return (21 * 60, 31 * 60)
        case (.female, 1): return (22 * 60, 32 * 60)
        case (.female, 2): return (23 * 60, 33 * 60)
        case (.female, 3): return (24 * 60, 34 * 60)
        default: return (18 * 60, 28 * 60)
        }
    }

    /// Invert the linear run table: time (seconds) that earns `points` on the 3-mile event.
    /// Used for Objective Baseline: max pull-ups + max plank + run points → total 286 ⇒ run = 86.
    static func threeMileSeconds(forRunPoints points: Int, gender: Gender, ageYears: Int) -> TimeInterval {
        let bracket = ageBracket(for: ageYears)
        let bounds = threeMileBounds(gender: gender, bracket: bracket)
        let p = min(100, max(40, points))
        if p >= 100 { return bounds.best }
        if p <= 40 { return bounds.worst }
        // scoreTimedEvent: points = 100 - ratio*60, ratio = (t-best)/(worst-best)
        let ratio = (100.0 - Double(p)) / 60.0
        return bounds.best + ratio * (bounds.worst - bounds.best)
    }

    private static func scoreMovementToContact(_ seconds: TimeInterval, gender: Gender, bracket: Int) -> Int {
        let best: TimeInterval = gender == .male ? 481 : 530
        let worst: TimeInterval = gender == .male ? 601 + Double(bracket * 10) : 651 + Double(bracket * 10)
        return scoreTimedEvent(seconds: seconds, best: best, worst: worst)
    }

    private static func scoreAmmoCanLifts(_ count: Int, gender: Gender, bracket: Int) -> Int {
        let target = gender == .male ? 70 - bracket * 2 : 50 - bracket * 2
        let minimum = gender == .male ? 33 : 20
        return scoreRepetitions(count: count, tiers: [
            (target, 100),
            (target - 10, 80),
            (target - 20, 70),
            (minimum + 5, 60),
            (minimum, 40)
        ])
    }

    private static func scoreManeuverUnderFire(_ seconds: TimeInterval, gender: Gender, bracket: Int) -> Int {
        let best: TimeInterval = gender == .male ? 195 : 220
        let worst: TimeInterval = gender == .male ? 315 + Double(bracket * 10) : 345 + Double(bracket * 10)
        return scoreTimedEvent(seconds: seconds, best: best, worst: worst)
    }

    private static func scoreTimedEvent(seconds: TimeInterval, best: TimeInterval, worst: TimeInterval) -> Int {
        if seconds <= best { return 100 }
        if seconds >= worst { return 40 }
        let ratio = (seconds - best) / (worst - best)
        return max(40, Int(100 - ratio * 60))
    }

    private static func scoreRepetitions(count: Int, tiers: [(minimum: Int, points: Int)]) -> Int {
        guard let top = tiers.first else { return 0 }
        if count >= top.minimum { return top.points }
        if count < tiers.last!.minimum { return 0 }

        for index in tiers.indices {
            let tier = tiers[index]
            if count >= tier.minimum {
                guard index > 0 else { return tier.points }
                let upper = tiers[index - 1]
                let span = Double(upper.minimum - tier.minimum)
                guard span > 0 else { return tier.points }
                let progress = Double(count - tier.minimum) / span
                return tier.points + Int(progress * Double(upper.points - tier.points))
            }
        }
        return 0
    }

    // MARK: - Goals: equal split + event invert (MCO 6100.13A tables)

    /// Event keys aligned with `FitnessTestResult.eventScores`.
    enum PFTEvent: String, CaseIterable {
        case pullUps = "Pull-Ups"
        case plank = "Plank"
        case threeMile = "3-Mile Run"
    }

    enum CFTEvent: String, CaseIterable {
        case mtc = "Movement to Contact"
        case ammo = "Ammo Can Lifts"
        case muf = "Maneuver Under Fire"
    }

    /// Split a total goal score as evenly as possible across three events (0…100 each).
    /// Remainder points go to the first events. Does not invent a 286 default — caller supplies total.
    static func equalEventSplit(totalScore: Int, eventCount: Int = 3, maxPerEvent: Int = 100) -> [Int] {
        let total = max(0, min(totalScore, maxPerEvent * eventCount))
        guard eventCount > 0 else { return [] }
        let base = total / eventCount
        var remainder = total % eventCount
        var parts = Array(repeating: base, count: eventCount)
        for i in parts.indices where remainder > 0 {
            let room = maxPerEvent - parts[i]
            let add = min(room, remainder)
            parts[i] += add
            remainder -= add
        }
        return parts.map { min(maxPerEvent, max(0, $0)) }
    }

    /// PFT equal split → event points dictionary.
    static func equalPFTEventPoints(totalScore: Int) -> [String: Int] {
        let parts = equalEventSplit(totalScore: totalScore)
        let events = PFTEvent.allCases
        var dict: [String: Int] = [:]
        for (i, event) in events.enumerated() {
            dict[event.rawValue] = i < parts.count ? parts[i] : 0
        }
        return dict
    }

    /// CFT equal split → event points dictionary.
    static func equalCFTEventPoints(totalScore: Int) -> [String: Int] {
        let parts = equalEventSplit(totalScore: totalScore)
        let events = CFTEvent.allCases
        var dict: [String: Int] = [:]
        for (i, event) in events.enumerated() {
            dict[event.rawValue] = i < parts.count ? parts[i] : 0
        }
        return dict
    }

    /// Sum of event points (live total when user edits distribution).
    static func totalFromEventPoints(_ points: [String: Int]) -> Int {
        points.values.reduce(0, +)
    }

    /// Invert MCO-style PFT event points → physical targets (human-readable strings + raw values).
    static func invertPFTEventTargets(
        points: [String: Int],
        gender: Gender,
        birthYear: Int
    ) -> (labels: [String: String], pullUps: Int?, plankSeconds: TimeInterval?, threeMileSeconds: TimeInterval?) {
        let age = age(from: birthYear)
        let bracket = ageBracket(for: age)
        let puPts = points[PFTEvent.pullUps.rawValue] ?? 0
        let plankPts = points[PFTEvent.plank.rawValue] ?? 0
        let runPts = points[PFTEvent.threeMile.rawValue] ?? 0

        let pullUps = pullUpsCount(forPoints: puPts, gender: gender, bracket: bracket)
        let plankSec = plankSeconds(forPoints: plankPts)
        let runSec = threeMileSeconds(forRunPoints: max(40, min(100, runPts)), gender: gender, ageYears: age)

        var labels: [String: String] = [:]
        labels[PFTEvent.pullUps.rawValue] = "\(pullUps) pull-ups"
        labels[PFTEvent.plank.rawValue] = formatClock(plankSec)
        labels[PFTEvent.threeMile.rawValue] = formatClock(runSec)
        return (labels, pullUps, plankSec, runSec)
    }

    static func invertCFTEventTargets(
        points: [String: Int],
        gender: Gender,
        birthYear: Int
    ) -> (labels: [String: String], mtcSeconds: TimeInterval?, ammoLifts: Int?, mufSeconds: TimeInterval?) {
        let age = age(from: birthYear)
        let bracket = ageBracket(for: age)
        let mtcPts = points[CFTEvent.mtc.rawValue] ?? 0
        let ammoPts = points[CFTEvent.ammo.rawValue] ?? 0
        let mufPts = points[CFTEvent.muf.rawValue] ?? 0

        let mtc = timedSeconds(forPoints: max(40, min(100, mtcPts)), best: gender == .male ? 481 : 530, worst: gender == .male ? 601 + Double(bracket * 10) : 651 + Double(bracket * 10))
        let ammo = ammoCanLifts(forPoints: ammoPts, gender: gender, bracket: bracket)
        let muf = timedSeconds(forPoints: max(40, min(100, mufPts)), best: gender == .male ? 195 : 220, worst: gender == .male ? 315 + Double(bracket * 10) : 345 + Double(bracket * 10))

        var labels: [String: String] = [:]
        labels[CFTEvent.mtc.rawValue] = formatClock(mtc)
        labels[CFTEvent.ammo.rawValue] = "\(ammo) lifts"
        labels[CFTEvent.muf.rawValue] = formatClock(muf)
        return (labels, mtc, ammo, muf)
    }

    /// Invert linear timed scoring used by MCO-style tables in this app.
    static func timedSeconds(forPoints points: Int, best: TimeInterval, worst: TimeInterval) -> TimeInterval {
        let p = min(100, max(40, points))
        if p >= 100 { return best }
        if p <= 40 { return worst }
        let ratio = (100.0 - Double(p)) / 60.0
        return best + ratio * (worst - best)
    }

    /// Minimum pull-ups to earn at least `points` on the existing tier table.
    static func pullUpsCount(forPoints points: Int, gender: Gender, bracket: Int) -> Int {
        let tiers = pullUpTiers(gender: gender, bracket: bracket)
        let target = max(0, min(100, points))
        if target <= 0 { return 0 }
        // Search count 0…40 for first count that scores >= target.
        for count in 0...40 {
            if scoreRepetitions(count: count, tiers: tiers) >= target {
                return count
            }
        }
        return tiers.first?.minimum ?? 23
    }

    static func plankSeconds(forPoints points: Int) -> TimeInterval {
        let p = max(0, min(100, points))
        // Invert discrete bands in scorePlank (minimum seconds for that band).
        switch p {
        case 100...: return 225
        case 90..<100: return 180
        case 80..<90: return 150
        case 70..<80: return 120
        case 60..<70: return 90
        case 40..<60: return 63
        default: return 0
        }
    }

    static func ammoCanLifts(forPoints points: Int, gender: Gender, bracket: Int) -> Int {
        let target100 = gender == .male ? 70 - bracket * 2 : 50 - bracket * 2
        let minimum = gender == .male ? 33 : 20
        let tiers: [(minimum: Int, points: Int)] = [
            (target100, 100),
            (target100 - 10, 80),
            (target100 - 20, 70),
            (minimum + 5, 60),
            (minimum, 40)
        ]
        let target = max(0, min(100, points))
        if target <= 0 { return 0 }
        for count in 0...120 {
            if scoreRepetitions(count: count, tiers: tiers) >= target {
                return count
            }
        }
        return target100
    }

    private static func pullUpTiers(gender: Gender, bracket: Int) -> [(minimum: Int, points: Int)] {
        switch (gender, bracket) {
        case (.male, 0): return [(23, 100), (15, 80), (10, 70), (5, 60), (3, 40)]
        case (.male, 1): return [(21, 100), (13, 80), (8, 70), (4, 60), (3, 40)]
        case (.male, 2): return [(20, 100), (11, 80), (6, 70), (3, 60), (3, 40)]
        case (.male, 3): return [(19, 100), (10, 80), (5, 70), (3, 60), (3, 40)]
        case (.female, 0): return [(10, 100), (7, 80), (4, 70), (2, 60), (1, 40)]
        case (.female, 1): return [(9, 100), (6, 80), (3, 70), (2, 60), (1, 40)]
        case (.female, 2): return [(8, 100), (5, 80), (3, 70), (2, 60), (1, 40)]
        case (.female, 3): return [(7, 100), (4, 80), (2, 70), (1, 60), (1, 40)]
        default: return [(23, 100), (15, 80), (10, 70), (5, 60), (3, 40)]
        }
    }

    private static func formatClock(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}