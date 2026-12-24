import Foundation

// MARK: - Symptom check-in
//
// A short list of warning signs, asked after a run only when the Exertion log warrants it: a
// sharp change from this runner's normal on this run, or a steady rise over recent runs that
// hasn't come back down. The answers sharpen the heat horizon (warning signs count double;
// emergency signs make it High at any temperature, since exertional heat illness also happens in
// cool weather) and decide what the runner is told to do right away.
//
// Signs and actions follow CDC heat-illness guidance and the Army Public Health Center heat
// illness fact sheet (12-005-0316): heat exhaustion (dizziness, headache, nausea, weakness,
// unsteady walk, cramps) and heat stroke (confusion, passing out, vomiting, chills, convulsions).
// Sweating doesn't rule heat stroke out, so it isn't asked. Not a diagnosis.

enum CheckInSeverity: Int, Comparable {
    case warning = 1
    case urgent
    case emergency

    static func < (lhs: CheckInSeverity, rhs: CheckInSeverity) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum CheckInSymptom: String, Codable, CaseIterable, Identifiable {
    case dizzy
    case headache
    case nauseous
    case cramps
    case weakOrUnsteady
    case vomited
    case chillsInHeat
    case confused
    case passedOut
    case severeMusclePainOrDarkUrine

    var id: String { rawValue }

    var label: String {
        switch self {
        case .dizzy: return "Dizzy or light-headed"
        case .headache: return "Headache"
        case .nauseous: return "Nauseous"
        case .cramps: return "Muscle cramps"
        case .weakOrUnsteady: return "Weak or unsteady"
        case .vomited: return "Vomited"
        case .chillsInHeat: return "Chills or goosebumps in the heat"
        case .confused: return "Confused or not thinking clearly"
        case .passedOut: return "Passed out"
        case .severeMusclePainOrDarkUrine: return "Severe muscle pain or dark urine"
        }
    }

    var severity: CheckInSeverity {
        switch self {
        case .dizzy, .headache, .nauseous, .cramps, .weakOrUnsteady: return .warning
        case .severeMusclePainOrDarkUrine: return .urgent
        case .vomited, .chillsInHeat, .confused, .passedOut: return .emergency
        }
    }
}

extension CheckInSymptom {
    /// Saved raw values back to symptoms (unknown values from a newer version are dropped).
    static func decode(_ raw: [String]?) -> Set<CheckInSymptom> {
        Set((raw ?? []).compactMap(CheckInSymptom.init(rawValue:)))
    }

    /// Labels in list order, for one line of text.
    static func line(_ symptoms: Set<CheckInSymptom>, separator: String = " · ") -> String {
        allCases.filter(symptoms.contains).map(\.label).joined(separator: separator)
    }
}

enum CheckInReason: String, Codable {
    case sharpChange       // this run jumped well above the runner's normal
    case steadyElevation   // recent runs have stayed elevated without coming back down
}

/// What to tell the runner straight away, from the most severe sign they ticked.
struct CheckInResponse: Equatable {
    var severity: CheckInSeverity
    var title: String
    var text: String
    var offersEmergencyCall: Bool
}

enum ExertionCheckIn {

    /// Steady-elevation check-ins wait this long after one that found nothing.
    static let steadyCooldownHours = 72.0

    static func response(for symptoms: Set<CheckInSymptom>) -> CheckInResponse? {
        guard let worst = symptoms.map(\.severity).max() else { return nil }
        switch worst {
        case .emergency:
            return CheckInResponse(
                severity: .emergency,
                title: "Get help now",
                text: "Confusion, passing out, vomiting or chills after hard exercise can be heat stroke or a dangerous salt imbalance. "
                    + "Call 911 or a medic and cool down right away: shade, strip extra layers, ice or cold water. "
                    + "Don't drink large amounts of water. If it has passed, still get checked today.",
                offersEmergencyCall: true
            )
        case .urgent:
            return CheckInResponse(
                severity: .urgent,
                title: "Get checked today",
                text: "Severe muscle pain or dark urine after hard exercise needs a medical check today. Don't train until you're cleared.",
                offersEmergencyCall: false
            )
        case .warning:
            return CheckInResponse(
                severity: .warning,
                title: "Cool down and rest",
                text: "Rest somewhere cool, loosen clothing and sip water. Get medical help if you vomit, or if it isn't better within 30 minutes or gets worse.",
                offersEmergencyCall: false
            )
        }
    }

    /// Whether this run warrants the check-in, and why. Judged from the Exertion log and the
    /// runner's own history only, before any symptoms are known.
    static func reason(
        sharpChange: Bool,
        steadyElevation: Bool,
        runDate: Date,
        lastCheckIn: Date?,
        lastCheckInFoundSigns: Bool
    ) -> CheckInReason? {
        if sharpChange { return .sharpChange }
        guard steadyElevation else { return nil }
        if let last = lastCheckIn, !lastCheckInFoundSigns,
           runDate.timeIntervalSince(last) < steadyCooldownHours * 3600 {
            return nil
        }
        return .steadyElevation
    }
}
