import Foundation
import SwiftData

enum FitnessTestType: String, Codable, CaseIterable, Identifiable {
    case pft
    case cft
    case aft
    case prt
    case pfa
    case hpa
    case cgpft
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

    var displayName: String { serviceTest.shortName }

    /// Raw values match `ServiceFitnessTestID`.
    var serviceTest: ServiceFitnessTestID {
        ServiceFitnessTestID(rawValue: rawValue) ?? .pft
    }

    /// USMC PFT/CFT keep dedicated fields; the other services store `eventValues`.
    var isUSMC: Bool { self == .pft || self == .cft }
}

enum FitnessClass: String, Codable {
    case first = "1st Class"
    case second = "2nd Class"
    case third = "3rd Class"
    case unqualified = "Unqualified"

    var colorName: String {
        switch self {
        case .first: "gold"
        case .second: "scarlet"
        case .third: "muted"
        case .unqualified: "danger"
        }
    }
}

@Model
final class FitnessTestLog: Identifiable {
    var id: UUID
    var testTypeRaw: String
    var testedAt: Date
    var editedAt: Date?
    var totalScore: Int
    var classificationRaw: String
    var notes: String

    // PFT
    var pullUps: Int?
    var plankSeconds: TimeInterval?
    var threeMileRunSeconds: TimeInterval?

    // CFT
    var movementToContactSeconds: TimeInterval?
    var ammoCanLifts: Int?
    var maneuverUnderFireSeconds: TimeInterval?

    // Army / Navy / Air Force / Space Force / Coast Guard: event key → raw value
    // (reps, lb, seconds, or waist-to-height), keys from `BranchFitnessScoring`.
    var eventValuesJSON: String? = nil

    init(
        id: UUID = UUID(),
        testType: FitnessTestType,
        testedAt: Date = .now,
        editedAt: Date? = nil,
        totalScore: Int,
        classification: FitnessClass,
        notes: String = "",
        pullUps: Int? = nil,
        plankSeconds: TimeInterval? = nil,
        threeMileRunSeconds: TimeInterval? = nil,
        movementToContactSeconds: TimeInterval? = nil,
        ammoCanLifts: Int? = nil,
        maneuverUnderFireSeconds: TimeInterval? = nil,
        eventValues: [String: Double] = [:]
    ) {
        self.id = id
        self.testTypeRaw = testType.rawValue
        self.testedAt = testedAt
        self.editedAt = editedAt
        self.totalScore = totalScore
        self.classificationRaw = classification.rawValue
        self.notes = notes
        self.pullUps = pullUps
        self.plankSeconds = plankSeconds
        self.threeMileRunSeconds = threeMileRunSeconds
        self.movementToContactSeconds = movementToContactSeconds
        self.ammoCanLifts = ammoCanLifts
        self.maneuverUnderFireSeconds = maneuverUnderFireSeconds
        self.eventValuesJSON = Self.encodeEventValues(eventValues)
    }

    var eventValues: [String: Double] {
        get {
            guard let data = eventValuesJSON?.data(using: .utf8) else { return [:] }
            return (try? Self.jsonDecoder.decode([String: Double].self, from: data)) ?? [:]
        }
        set { eventValuesJSON = Self.encodeEventValues(newValue) }
    }

    private static let jsonDecoder = JSONDecoder()
    private static let jsonEncoder = JSONEncoder()

    private static func encodeEventValues(_ values: [String: Double]) -> String? {
        guard !values.isEmpty, let data = try? jsonEncoder.encode(values) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Rating shown for the log (USMC class or the service's own label).
    var ratingLabel: String { classificationRaw }

    var testType: FitnessTestType {
        FitnessTestType(rawValue: testTypeRaw) ?? .pft
    }

    var classification: FitnessClass {
        FitnessClass(rawValue: classificationRaw) ?? .unqualified
    }
}