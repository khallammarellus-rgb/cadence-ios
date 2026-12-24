import Foundation
import SwiftData

// MARK: - Enums

enum UserGoalStatus: String, Codable, CaseIterable, Identifiable {
    case active
    case achieved
    case abandoned

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .active: "Active"
        case .achieved: "Achieved"
        case .abandoned: "Abandoned"
        }
    }
}

enum UserGoalKind: String, Codable, CaseIterable, Identifiable {
    case fitnessTest
    case personalPace
    case personalDistance
    case personalTime

    var id: String { rawValue }

    var isPersonal: Bool {
        switch self {
        case .personalPace, .personalDistance, .personalTime: true
        case .fitnessTest: false
        }
    }

    var displayName: String {
        switch self {
        case .fitnessTest: "Fitness Test"
        case .personalPace: "Pace"
        case .personalDistance: "Distance"
        case .personalTime: "Time"
        }
    }
}

/// Branch fitness-test identifiers used by Goals (not only USMC).
enum ServiceFitnessTestID: String, Codable, CaseIterable, Identifiable {
    case pft
    case cft
    case aft
    /// Air Force PFA.
    case pfa
    case prt
    /// Space Force Human Performance Assessment.
    case hpa
    /// Coast Guard servicewide Physical Fitness Test.
    case cgpft

    // Specialty selection / screening tests (`SpecialtyFitnessTests`).
    case marsoc
    case recon
    case rpfa
    case rasp
    case sfas
    case sealPST
    case swccPST
    case eodPST
    case airrPST
    case pjIFT
    case swIFT
    case cgAST

    var id: String { rawValue }

    var shortName: String { Self.names[self]?.short ?? rawValue.uppercased() }

    var fullName: String { Self.names[self]?.full ?? rawValue.uppercased() }

    private static let names: [ServiceFitnessTestID: (short: String, full: String)] = [
        .pft: ("PFT", "Physical Fitness Test"),
        .cft: ("CFT", "Combat Fitness Test"),
        .aft: ("AFT", "Army Fitness Test"),
        .pfa: ("PFA", "Physical Fitness Assessment"),
        .prt: ("PRT", "Physical Readiness Test"),
        .hpa: ("HPA", "Human Performance Assessment"),
        .cgpft: ("PFT", "Physical Fitness Test"),
        .marsoc: ("MARSOC", "MARSOC (Raider) Screening"),
        .recon: ("Recon", "Recon Screening (RTAP entry)"),
        .rpfa: ("RPFA", "Ranger School Physical Fitness Assessment"),
        .rasp: ("RASP", "Ranger Assessment and Selection (75th)"),
        .sfas: ("SFAS", "Special Forces (SFAS) Prep Benchmarks"),
        .sealPST: ("SEAL PST", "SEAL Physical Screening Test"),
        .swccPST: ("SWCC PST", "SWCC Physical Screening Test"),
        .eodPST: ("EOD/Diver PST", "EOD / Navy Diver Physical Screening Test"),
        .airrPST: ("AIRR PST", "Aircrew Rescue Swimmer Physical Screening Test"),
        .pjIFT: ("PJ IFT", "Pararescue Initial Fitness Test"),
        .swIFT: ("SW IFT", "Special Warfare IFT (CCT / TACP / SR)"),
        .cgAST: ("AST", "Rescue Swimmer (AST) Entry PT")
    ]

    /// Selection / screening test rather than the service's own fitness test.
    var isSpecialty: Bool {
        switch self {
        case .pft, .cft, .aft, .pfa, .prt, .hpa, .cgpft: false
        default: true
        }
    }

    /// Fitness log type recorded for this test (progress reads the latest matching log).
    /// Raw values match `FitnessTestType`.
    var logType: FitnessTestType {
        FitnessTestType(rawValue: rawValue) ?? .pft
    }
}

// MARK: - Milestone / JSON helpers

struct GoalMilestone: Codable, Equatable, Identifiable {
    var id: UUID
    var weekOffset: Int
    var metric: String
    var target: String
    var note: String

    init(
        id: UUID = UUID(),
        weekOffset: Int,
        metric: String,
        target: String,
        note: String
    ) {
        self.id = id
        self.weekOffset = weekOffset
        self.metric = metric
        self.target = target
        self.note = note
    }
}

// MARK: - Model

@Model
final class UserGoal: Identifiable {
    var id: UUID
    var createdAt: Date
    var updatedAt: Date
    var statusRaw: String
    var kindRaw: String

    // Fitness test
    var serviceBranchRaw: String?
    var fitnessTestTypeRaw: String?
    /// Last score for the selected goal test (nil if unknown).
    var lastScore: Int?
    /// Sibling lasts e.g. `{"pft":240,"cft":250}` for USMC dual-test context.
    var lastSiblingScoresJSON: String?
    var targetTotalScore: Int?
    /// Event points e.g. `{"Pull-Ups":87,"Plank":87,"3-Mile Run":86}`
    var eventPointsJSON: String?
    /// Derived physical targets JSON (human-readable values).
    var eventTargetsJSON: String?
    var linkedLatestLogId: UUID?

    // Personal
    var targetPaceSecondsPerMile: TimeInterval?
    var targetDistanceMeters: Double?
    var targetDurationSeconds: TimeInterval?

    // Dates & forecast
    var userTargetDate: Date?
    var cadenceExpectedDate: Date?
    var forecastAssumptionsJSON: String?
    var milestonesJSON: String?
    var aggressiveMode: Bool

    // Capability snapshot at set/recompute (nil-safe; never invent 286/first-class)
    var baselineFastestMileSeconds: TimeInterval?
    var baselineMaxDistanceMeters: Double?
    var baselineMaxDistancePaceSecondsPerMile: TimeInterval?

    init(
        id: UUID = UUID(),
        createdAt: Date = .now,
        updatedAt: Date = .now,
        status: UserGoalStatus = .active,
        kind: UserGoalKind,
        serviceBranch: ServiceBranch? = nil,
        fitnessTestType: ServiceFitnessTestID? = nil,
        lastScore: Int? = nil,
        lastSiblingScoresJSON: String? = nil,
        targetTotalScore: Int? = nil,
        eventPointsJSON: String? = nil,
        eventTargetsJSON: String? = nil,
        linkedLatestLogId: UUID? = nil,
        targetPaceSecondsPerMile: TimeInterval? = nil,
        targetDistanceMeters: Double? = nil,
        targetDurationSeconds: TimeInterval? = nil,
        userTargetDate: Date? = nil,
        cadenceExpectedDate: Date? = nil,
        forecastAssumptionsJSON: String? = nil,
        milestonesJSON: String? = nil,
        aggressiveMode: Bool = false,
        baselineFastestMileSeconds: TimeInterval? = nil,
        baselineMaxDistanceMeters: Double? = nil,
        baselineMaxDistancePaceSecondsPerMile: TimeInterval? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.statusRaw = status.rawValue
        self.kindRaw = kind.rawValue
        self.serviceBranchRaw = serviceBranch?.rawValue
        self.fitnessTestTypeRaw = fitnessTestType?.rawValue
        self.lastScore = lastScore
        self.lastSiblingScoresJSON = lastSiblingScoresJSON
        self.targetTotalScore = targetTotalScore
        self.eventPointsJSON = eventPointsJSON
        self.eventTargetsJSON = eventTargetsJSON
        self.linkedLatestLogId = linkedLatestLogId
        self.targetPaceSecondsPerMile = targetPaceSecondsPerMile
        self.targetDistanceMeters = targetDistanceMeters
        self.targetDurationSeconds = targetDurationSeconds
        self.userTargetDate = userTargetDate
        self.cadenceExpectedDate = cadenceExpectedDate
        self.forecastAssumptionsJSON = forecastAssumptionsJSON
        self.milestonesJSON = milestonesJSON
        self.aggressiveMode = aggressiveMode
        self.baselineFastestMileSeconds = baselineFastestMileSeconds
        self.baselineMaxDistanceMeters = baselineMaxDistanceMeters
        self.baselineMaxDistancePaceSecondsPerMile = baselineMaxDistancePaceSecondsPerMile
    }

    var status: UserGoalStatus {
        get { UserGoalStatus(rawValue: statusRaw) ?? .active }
        set { statusRaw = newValue.rawValue }
    }

    var kind: UserGoalKind {
        get { UserGoalKind(rawValue: kindRaw) ?? .fitnessTest }
        set { kindRaw = newValue.rawValue }
    }

    var serviceBranch: ServiceBranch? {
        get {
            guard let raw = serviceBranchRaw else { return nil }
            return ServiceBranch(rawValue: raw)
        }
        set { serviceBranchRaw = newValue?.rawValue }
    }

    var fitnessTestType: ServiceFitnessTestID? {
        get {
            guard let raw = fitnessTestTypeRaw else { return nil }
            return ServiceFitnessTestID(rawValue: raw)
        }
        set { fitnessTestTypeRaw = newValue?.rawValue }
    }

    var milestones: [GoalMilestone] {
        get {
            guard let milestonesJSON, let data = milestonesJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([GoalMilestone].self, from: data)
            else { return [] }
            return decoded
        }
        set {
            if let data = try? JSONEncoder().encode(newValue),
               let string = String(data: data, encoding: .utf8) {
                milestonesJSON = string
            } else {
                milestonesJSON = nil
            }
        }
    }

    var eventPoints: [String: Int] {
        get { Self.decodeIntDict(eventPointsJSON) }
        set { eventPointsJSON = Self.encodeIntDict(newValue) }
    }

    var eventTargets: [String: String] {
        get { Self.decodeStringDict(eventTargetsJSON) }
        set { eventTargetsJSON = Self.encodeStringDict(newValue) }
    }

    var lastSiblingScores: [String: Int] {
        get { Self.decodeIntDict(lastSiblingScoresJSON) }
        set { lastSiblingScoresJSON = Self.encodeIntDict(newValue) }
    }

    var title: String {
        switch kind {
        case .fitnessTest:
            let test = fitnessTestType?.shortName ?? "Test"
            if let target = targetTotalScore {
                return "\(test) \(target)"
            }
            return "\(test) Goal"
        case .personalPace:
            if let pace = targetPaceSecondsPerMile {
                return "Pace \(Self.formatPace(pace))"
            }
            return "Pace Goal"
        case .personalDistance:
            if let meters = targetDistanceMeters {
                let miles = meters / 1609.34
                return String(format: "%.1f mi", miles)
            }
            return "Distance Goal"
        case .personalTime:
            if let secs = targetDurationSeconds {
                return Self.formatDuration(secs)
            }
            return "Time Goal"
        }
    }

    // MARK: - JSON helpers

    private static func decodeIntDict(_ json: String?) -> [String: Int] {
        guard let json, let data = json.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: Int].self, from: data)
        else { return [:] }
        return dict
    }

    private static func encodeIntDict(_ dict: [String: Int]) -> String? {
        guard !dict.isEmpty,
              let data = try? JSONEncoder().encode(dict),
              let string = String(data: data, encoding: .utf8)
        else { return dict.isEmpty ? nil : nil }
        return string
    }

    private static func decodeStringDict(_ json: String?) -> [String: String] {
        guard let json, let data = json.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return dict
    }

    private static func encodeStringDict(_ dict: [String: String]) -> String? {
        guard !dict.isEmpty,
              let data = try? JSONEncoder().encode(dict),
              let string = String(data: data, encoding: .utf8)
        else { return nil }
        return string
    }

    static func formatPace(_ secondsPerMile: TimeInterval) -> String {
        let total = Int(secondsPerMile.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d/mi", m, s)
    }

    static func formatDuration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        if h > 0 { return String(format: "%dh %02dm", h, m) }
        return "\(m) min"
    }
}
