import Foundation

/// Shared user-facing Exertion labels and tooltips (single source of truth).
enum ExertionCopy {
    static let yourBaselineTitle = "Your Exertion Baseline"
    static let standardBaselineTitle = "Standard Exertion Baseline"
    static let efficiencyTitle = "Efficiency vs standard"
    static let todayScoreTitle = "Exertion (Today)"

    static let recoveryPlainLanguage =
        "Recovery Exertion Ratings account for intentional recovery effort given."

    /// Matches `ExertionScoreCalculator.objectiveReferenceFeelsLikeF` / humidity.
    static func standardBaselineTooltip(for branch: ServiceBranch) -> String {
        let temp = Int(ExertionScoreCalculator.objectiveReferenceFeelsLikeF.rounded())
        let humidity = ExertionScoreCalculator.objectiveReferenceHumidity
        let basis = standardBaselineBasis(for: branch)
        return "\(basis) Workout heat index is set for \(temp) degrees and \(humidity)% humidity. Heart rate scoring for this calculation is based on your gender and age average."
    }

    /// What the skin's standard session is built from.
    private static func standardBaselineBasis(for branch: ServiceBranch) -> String {
        guard branch != .marineCorps else {
            return "Standard baseline is calculated off a 286 scored USMC PFT with maximum pull ups, maximum plank, and calculated run scored for a 286 per gender and age based on user's profile."
        }
        let test = ServiceFitnessTestCatalog.primaryTest(for: branch)
        let run = BranchFitnessScoring.spec(for: test)?.runEvent?.key.lowercased() ?? "run"
        return "Standard baseline is calculated off an 85% scored \(branch.shortName) \(test.shortName): the \(run) pace that scores 85% of the event's points per gender and age based on user's profile."
    }
}
