import Foundation

/// Maps `ServiceBranch` → fitness tests available for Goals last-score / goal pickers.
enum ServiceFitnessTestCatalog {

    static func tests(for branch: ServiceBranch) -> [ServiceFitnessTestID] {
        switch branch {
        case .marineCorps:
            return [.pft, .cft]
        case .army:
            return [.aft]
        case .airForce:
            return [.pfa]
        case .spaceForce:
            return [.hpa]
        case .navy:
            return [.prt]
        case .coastGuard:
            return [.cgpft]
        }
    }

    /// Test that sets the skin's Exertion Objective Baseline run (USMC: PFT).
    static func primaryTest(for branch: ServiceBranch) -> ServiceFitnessTestID {
        defaultTest(for: branch)
    }

    /// Personal Records section title, e.g. "PFT / CFT", "AFT".
    static func sectionTitle(for branch: ServiceBranch) -> String {
        tests(for: branch).map(\.shortName).joined(separator: " / ")
    }

    /// Where the goal event targets come from (shown under Event targets).
    static func standardsSource(for test: ServiceFitnessTestID) -> String {
        switch test {
        case .pft, .cft: "MCO 6100.13A"
        case .aft: "Army AFT scoring scales"
        case .prt: "Navy PRT Guide-5A"
        case .pfa: "Air Force PFA charts"
        case .hpa: "Space Force HPA charts"
        case .cgpft: "Coast Guard PFT standards"
        default: "published screening minimums"
        }
    }

    /// Selection / screening tests for specialty pipelines under each skin. Logged and in the
    /// calculator; not in Goals or exertion (those use `tests(for:)`).
    static func specialtyTests(for branch: ServiceBranch) -> [ServiceFitnessTestID] {
        switch branch {
        case .marineCorps: [.marsoc, .recon]
        case .army: [.rpfa, .rasp, .sfas]
        case .navy: [.sealPST, .swccPST, .eodPST, .airrPST]
        case .airForce: [.pjIFT, .swIFT]
        case .spaceForce: []
        case .coastGuard: [.cgAST]
        }
    }

    /// Default selection when opening the Fitness Test Goal editor.
    static func defaultTest(for branch: ServiceBranch) -> ServiceFitnessTestID {
        tests(for: branch).first ?? .pft
    }

    /// Last-score field labels for dual-test services (show all when setting a Fitness Test Goal).
    static func lastScoreFields(for branch: ServiceBranch) -> [(id: ServiceFitnessTestID, label: String)] {
        tests(for: branch).map { test in
            (test, "Last \(test.shortName) score")
        }
    }

    static func displayName(for test: ServiceFitnessTestID, branch: ServiceBranch) -> String {
        switch (branch, test) {
        case (.army, .aft):
            return "AFT (Army Fitness Test)"
        case (.airForce, .pfa):
            return "PFA (Physical Fitness Assessment)"
        case (.spaceForce, .hpa):
            return "HPA (Human Performance Assessment)"
        case (.navy, .prt):
            return "PRT (Physical Readiness Test)"
        case (.coastGuard, .cgpft):
            return "PFT (Physical Fitness Test)"
        case (.marineCorps, .pft):
            return "PFT (Physical Fitness Test)"
        case (.marineCorps, .cft):
            return "CFT (Combat Fitness Test)"
        default:
            return "\(test.shortName) — \(test.fullName)"
        }
    }

    /// Max reasonable total for number-pad validation (service-specific).
    static func scoreUpperBound(for test: ServiceFitnessTestID) -> Int {
        if let spec = BranchFitnessScoring.spec(for: test) {
            return Int(spec.maxTotal)
        }
        return 300
    }

    // MARK: - Goal event points (every test splits a goal total across its events)

    /// Event keys in display order.
    static func eventKeys(for test: ServiceFitnessTestID) -> [String] {
        switch test {
        case .pft: return PFTCFTScoring.PFTEvent.allCases.map(\.rawValue)
        case .cft: return PFTCFTScoring.CFTEvent.allCases.map(\.rawValue)
        default: return BranchFitnessScoring.spec(for: test)?.scoredEvents.map(\.key) ?? []
        }
    }

    /// Max points for one event (slider range).
    static func eventMaxPoints(for test: ServiceFitnessTestID, key: String) -> Int {
        guard let event = BranchFitnessScoring.spec(for: test)?.events.first(where: { $0.key == key }) else {
            return 100
        }
        return Int(event.maxPoints)
    }

    static func equalEventPoints(for test: ServiceFitnessTestID, totalScore: Int) -> [String: Int] {
        switch test {
        case .pft: return PFTCFTScoring.equalPFTEventPoints(totalScore: totalScore)
        case .cft: return PFTCFTScoring.equalCFTEventPoints(totalScore: totalScore)
        default: return BranchFitnessScoring.equalEventPoints(test, totalScore: totalScore)
        }
    }

    static func totalFromEventPoints(for test: ServiceFitnessTestID, points: [String: Int]) -> Int {
        BranchFitnessScoring.totalFromEventPoints(test, points: points)
    }

    static func eventTargetLabels(
        for test: ServiceFitnessTestID,
        points: [String: Int],
        gender: Gender,
        birthYear: Int
    ) -> [String: String] {
        switch test {
        case .pft:
            return PFTCFTScoring.invertPFTEventTargets(points: points, gender: gender, birthYear: birthYear).labels
        case .cft:
            return PFTCFTScoring.invertCFTEventTargets(points: points, gender: gender, birthYear: birthYear).labels
        default:
            return BranchFitnessScoring.eventTargetLabels(test, points: points, gender: gender, birthYear: birthYear)
        }
    }
}
