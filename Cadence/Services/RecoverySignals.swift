import Foundation

// Optional recovery context from Apple Health: heart-rate variability (HRV) and sleep, for runners
// whose watch or ring writes them. Without either, the Exertion model works exactly as before.
//
// Neither raises a pattern on its own: one short night is a one-off. They only add weight to a
// rise the overtraining trend already shows (ExertionPipeline.resolveTier), and the rating sheet
// says why. Values stay on this iPhone: a log keeps two yes/no flags, and the history backup and
// CloudKit leave them out.
//
// HRV follows the HRV-guided training literature (Plews et al. 2012; Kiviniemi et al. 2007): the
// 7-day average of ln HRV against the runner's own normal, with half a standard deviation as the
// smallest change worth noticing. Apple Health stores HRV as SDNN.

struct RecoveryContext: Equatable {
    /// The last 7 days of HRV averaged below this runner's normal band.
    var hrvLow: Bool?
    /// At least two of the last 3 nights under 85% of this runner's usual sleep.
    var sleepShort: Bool?

    static let none = RecoveryContext(hrvLow: nil, sleepShort: nil)

    var anyLow: Bool { hrvLow == true || sleepShort == true }
}

enum RecoverySignals {
    static let hrvRecentDays = 7
    static let hrvWindowDays = 60
    static let hrvMinNormalDays = 14
    static let hrvMinRecentDays = 3
    static let hrvBandSD = 0.5

    static let sleepRecentNights = 3
    static let sleepWindowNights = 30
    static let sleepMinUsualNights = 10
    static let sleepMinRecentNights = 2
    static let sleepShortFraction = 0.85

    /// `daily`: one HRV value (ms) per calendar day, from readings taken before the run.
    /// Recent = the run's day and the 6 before; normal = the 53 days before that.
    static func hrvLow(daily: [Date: Double], runDate: Date, calendar: Calendar = .current) -> Bool? {
        let today = calendar.startOfDay(for: runDate)
        var recent: [Double] = [], normal: [Double] = []
        for (day, ms) in daily where ms > 0 && ms.isFinite {
            guard let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: today).day else { continue }
            if age >= 0 && age < hrvRecentDays {
                recent.append(log(ms))
            } else if age >= hrvRecentDays && age < hrvWindowDays {
                normal.append(log(ms))
            }
        }
        guard recent.count >= hrvMinRecentDays, normal.count >= hrvMinNormalDays else { return nil }
        let mean = normal.reduce(0, +) / Double(normal.count)
        let sd = sqrt(normal.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(normal.count - 1))
        guard sd > 0 else { return nil }
        return recent.reduce(0, +) / Double(recent.count) < mean - hrvBandSD * sd
    }

    /// `nights`: hours asleep keyed by the day the sleep ended (see `nightKey`).
    /// Recent = the middle of the 3 nights before the run, so one bad night alone doesn't count;
    /// usual = the median of the 30 before those.
    static func sleepShort(nights: [Date: Double], runDate: Date, calendar: Calendar = .current) -> Bool? {
        let today = calendar.startOfDay(for: runDate)
        var recent: [Double] = [], usual: [Double] = []
        for (night, hours) in nights where hours > 0 && hours.isFinite {
            guard let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: night), to: today).day else { continue }
            if age >= 0 && age < sleepRecentNights {
                recent.append(hours)
            } else if age >= sleepRecentNights && age < sleepRecentNights + sleepWindowNights {
                usual.append(hours)
            }
        }
        guard recent.count >= sleepMinRecentNights, usual.count >= sleepMinUsualNights else { return nil }
        let usualSorted = usual.sorted(), recentSorted = recent.sorted()
        return recentSorted[recentSorted.count / 2] < sleepShortFraction * usualSorted[usualSorted.count / 2]
    }

    /// The night a stretch of sleep belongs to: the day it ended, shifted 6 hours so a late-evening
    /// doze counts toward the next morning.
    static func nightKey(end: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: end.addingTimeInterval(6 * 3600))
    }

    /// Hours asleep per night from possibly overlapping intervals (a phone and a watch can both
    /// record the same night), so overlaps count once.
    static func hoursPerNight(_ intervals: [DateInterval], calendar: Calendar = .current) -> [Date: Double] {
        var merged: [DateInterval] = []
        for i in intervals.sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, i.start <= last.end {
                merged[merged.count - 1] = DateInterval(start: last.start, end: max(last.end, i.end))
            } else {
                merged.append(i)
            }
        }
        var out: [Date: Double] = [:]
        for i in merged {
            out[nightKey(end: i.end, calendar: calendar), default: 0] += i.duration / 3600
        }
        return out
    }

    /// The sentence the rating sheet shows when recovery adds weight to a pattern.
    static func note(_ c: RecoveryContext) -> String? {
        switch (c.hrvLow == true, c.sleepShort == true) {
        case (true, true): "Your heart-rate variability has been below your normal this week, and you've slept less than usual."
        case (true, false): "Your heart-rate variability has been below your normal this week."
        case (false, true): "You've slept less than usual the last few nights."
        default: nil
        }
    }
}
