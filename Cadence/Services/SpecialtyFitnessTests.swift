import Foundation

/// Selection / screening tests for specialty pipelines (MARSOC, Recon, Ranger, SEAL, Special
/// Warfare, rescue swimmers…). Sex- and age-neutral. Logged from Personal Records and scored in
/// the calculator; not part of Goals or exertion.
///
/// These are pass/fail screens, so each scored event runs from the published **minimum (60)** to
/// a **competitive** mark (100); the test score is the event average. 100 marks come from the
/// service's own competitive / elevated tables where published (Navy SEAL elevated PST), else
/// the service test's max (USMC PFT, Army AFT) or a commonly cited target; `est.` = no published
/// source. Minimums: MARSOC candidate letter, Recon RTAP entry, Ranger School RPFA (Apr 2025),
/// GoArmy RASP, MILPERSMAN 1220-410, AFSPECWAR IFT worksheet (Nov 2021), Coast Guard AST.
/// Training estimates — check the current instruction before a screening.
extension BranchFitnessScoring {

    static func specialtySpec(for test: ServiceFitnessTestID) -> TestSpec? {
        switch test {
        case .marsoc: marsocScreening
        case .recon: reconScreening
        case .rpfa: rangerSchoolRPFA
        case .rasp: rangerRASP
        case .sfas: sfasPrep
        case .sealPST: navyPST(.sealPST, swim: 750, pullUps: 10, run: 630)
        case .swccPST: navyPST(.swccPST, swim: 780, pullUps: 6, run: 720)
        case .eodPST: navyPST(.eodPST, swim: 750, pullUps: 6, run: 750)
        case .airrPST: navyPST(.airrPST, swim: 720, pullUps: 4, run: 720, pushUps: 42)
        case .pjIFT: specialWarfareIFT(.pjIFT, pullUps: 10, pushUps: 52, sitUps: 54, run: 610)
        case .swIFT: specialWarfareIFT(.swIFT, pullUps: 8, pushUps: 40, sitUps: 50, run: 620)
        case .cgAST: coastGuardAST
        default: nil
        }
    }

    // MARK: - Shared

    /// Same mark for every age band and sex.
    private static func neutral(
        _ key: String,
        _ measure: Measure,
        best: Double,
        minimum: Double
    ) -> EventSpec {
        let row = [a(best, minimum)]
        return EventSpec(key: key, measure: measure, maxPoints: 100, minPoints: 60, male: row, female: row)
    }

    private static func requiredEvent(_ key: String) -> EventSpec {
        EventSpec(key: key, measure: .passFail, maxPoints: 0, minPoints: 0, male: [a(1, 1)], female: [a(1, 1)])
    }

    private static func screening(_ id: ServiceFitnessTestID, _ events: [EventSpec]) -> TestSpec {
        TestSpec(id: id, bandLowerAges: [17], events: events, aggregation: .average, rate: { total, failed in
            if failed { return "Below minimum" }
            return total >= 90 ? "Competitive" : "Meets minimums"
        })
    }

    // MARK: - Marine Corps

    /// MARSOC (Raider) screening: letter-to-candidate PFT minimums, 300 m utility swim, 11-min tread.
    /// 100 marks = USMC PFT max (17–26 male); swim 100 mark est.
    private static let marsocScreening = screening(.marsoc, [
        neutral("Pull-Ups", .reps, best: 23, minimum: 6),
        neutral("Plank", .holdSeconds, best: 225, minimum: 70),
        neutral("3-Mile Run", .timedSeconds, best: 1080, minimum: 1491),
        neutral("300 m Utility Swim", .timedSeconds, best: 480, minimum: 780),
        requiredEvent("Tread Water 11:00")
    ])

    /// Recon (RTAP entry): 8 pull-ups, 3 mi ≤ 22:30, 500 m swim ≤ 15:00. Swim 100 mark est.
    private static let reconScreening = screening(.recon, [
        neutral("Pull-Ups", .reps, best: 23, minimum: 8),
        neutral("3-Mile Run", .timedSeconds, best: 1080, minimum: 1350),
        neutral("500 m Swim", .timedSeconds, best: 600, minimum: 900)
    ])

    // MARK: - Army

    /// Ranger School RPFA (Apr 2025): ACU/boots circuit ≤ 14:00, 4-mile run ≤ 32:00, 6 chin-ups.
    /// 100 marks est.
    private static let rangerSchoolRPFA = screening(.rpfa, [
        neutral("Combat Circuit", .timedSeconds, best: 600, minimum: 840),
        neutral("4-Mile Run", .timedSeconds, best: 1560, minimum: 1920),
        neutral("Chin-Ups", .reps, best: 15, minimum: 6)
    ])

    /// 75th Ranger Regiment (RASP). HRP / plank 100 marks = AFT max (22–26); others est.
    private static let rangerRASP = screening(.rasp, [
        neutral("Hand-Release Push-Ups", .reps, best: 61, minimum: 41),
        neutral("Plank", .holdSeconds, best: 215, minimum: 155),
        neutral("Pull-Ups", .reps, best: 15, minimum: 6),
        neutral("5-Mile Run", .timedSeconds, best: 2100, minimum: 2400),
        neutral("12-Mile Ruck", .timedSeconds, best: 9000, minimum: 10800)
    ])

    /// Special Forces (SFAS) — no published entry standard; commonly cited prep benchmarks
    /// (6 → 20 pull-ups, 5 mi 40:00 → 6:30/mi, 12 mi ruck 3:00 → 2:45).
    private static let sfasPrep = screening(.sfas, [
        neutral("Pull-Ups", .reps, best: 20, minimum: 6),
        neutral("5-Mile Run", .timedSeconds, best: 1950, minimum: 2400),
        neutral("12-Mile Ruck", .timedSeconds, best: 9900, minimum: 10800)
    ])

    // MARK: - Navy (MILPERSMAN 1220-410 PST)

    /// 100 marks = SEAL elevated PST (9:30 swim, 70 / 70 / 15, 9:30 run); est. for SWCC, EOD, AIRR.
    private static func navyPST(
        _ id: ServiceFitnessTestID,
        swim: Double,
        pullUps: Double,
        run: Double,
        pushUps: Double = 50
    ) -> TestSpec {
        screening(id, [
            neutral("500 yd Swim", .timedSeconds, best: 570, minimum: swim),
            neutral("Push-Ups (2 min)", .reps, best: 70, minimum: pushUps),
            neutral("Curl-Ups (2 min)", .reps, best: 70, minimum: 50),
            neutral("Pull-Ups", .reps, best: 15, minimum: pullUps),
            neutral("1.5-Mile Run", .timedSeconds, best: 570, minimum: run)
        ])
    }

    // MARK: - Air Force Special Warfare IFT (PJ; CCT / TACP / SR)

    /// Run / swim 100 marks = 9:00 targets; calisthenics 100 marks est.
    private static func specialWarfareIFT(
        _ id: ServiceFitnessTestID,
        pullUps: Double,
        pushUps: Double,
        sitUps: Double,
        run: Double
    ) -> TestSpec {
        screening(id, [
            neutral("Pull-Ups (2 min)", .reps, best: 15, minimum: pullUps),
            neutral("Push-Ups (2 min)", .reps, best: 80, minimum: pushUps),
            neutral("Sit-Ups (2 min)", .reps, best: 80, minimum: sitUps),
            neutral("1.5-Mile Run", .timedSeconds, best: 540, minimum: run),
            neutral("500 m Swim", .timedSeconds, best: 540, minimum: 900),
            requiredEvent("2 × 25 m Underwater")
        ])
    }

    // MARK: - Coast Guard

    /// Aviation Survival Technician (rescue swimmer) entry PT. 100 marks est.
    private static let coastGuardAST = screening(.cgAST, [
        neutral("Push-Ups", .reps, best: 80, minimum: 50),
        neutral("Sit-Ups", .reps, best: 80, minimum: 60),
        neutral("Pull-Ups", .reps, best: 15, minimum: 5),
        neutral("Chin-Ups", .reps, best: 15, minimum: 5),
        neutral("1.5-Mile Run", .timedSeconds, best: 570, minimum: 720),
        neutral("500 m Swim", .timedSeconds, best: 570, minimum: 720),
        requiredEvent("4 × 25 m Underwater")
    ])
}
