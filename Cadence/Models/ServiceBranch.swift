import Foundation
import SwiftUI

/// Military service branch for theme, news, and content filters.
/// Distinct from `UserType` (civilian / recruit / active duty identity).
enum ServiceBranch: String, Codable, CaseIterable, Identifiable, Hashable {
    case marineCorps
    case navy
    case army
    case airForce
    case spaceForce
    case coastGuard

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .marineCorps: "Marine Corps"
        case .navy: "Navy"
        case .army: "Army"
        case .airForce: "Air Force"
        case .spaceForce: "Space Force"
        case .coastGuard: "Coast Guard"
        }
    }

    var shortName: String {
        switch self {
        case .marineCorps: "USMC"
        case .navy: "USN"
        case .army: "USA"
        case .airForce: "USAF"
        case .spaceForce: "USSF"
        case .coastGuard: "USCG"
        }
    }

    /// Loading screen watermark: the Cadence logo.
    var loadingMarkImageName: String {
        CadenceBrand.logoCutoutImageName
    }

    /// Small mark on organization banners and Set Workout: the Cadence "C".
    var markImageName: String {
        CadenceBrand.markImageName
    }

    /// Fallback SF Symbol when mark asset is not yet imported.
    /// Avoid invalid names (e.g. bare "anchor" is not in the system set on all iOS versions).
    var markSystemImage: String {
        switch self {
        case .marineCorps: "seal.fill"
        case .navy: "sailboat.fill"
        case .army: "star.square.fill"
        case .airForce: "airplane"
        case .spaceForce: "sparkles"
        case .coastGuard: "lifepreserver"
        }
    }
}

// MARK: - Persistence

enum ServiceBranchStore {
    static let defaultsKey = "activeServiceBranch"

    static var current: ServiceBranch {
        get {
            if let raw = UserDefaults.standard.string(forKey: defaultsKey),
               let branch = ServiceBranch(rawValue: raw) {
                return branch
            }
            return .marineCorps
        }
        set {
            // Avoid notify-on-same-value: RootView used to remount (`.id`) on every post,
            // which cancelled LaunchScreenView's typing task and stuck the splash (any skin).
            let previous: ServiceBranch = {
                if let raw = UserDefaults.standard.string(forKey: defaultsKey),
                   let branch = ServiceBranch(rawValue: raw) {
                    return branch
                }
                return .marineCorps
            }()
            guard newValue != previous else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey)
            NotificationCenter.default.post(name: .serviceBranchDidChange, object: newValue)
        }
    }

    static func apply(_ branch: ServiceBranch, to profile: UserProfile?) {
        current = branch
        profile?.serviceBranchRaw = branch.rawValue
    }
}

extension Notification.Name {
    static let serviceBranchDidChange = Notification.Name("com.cadence.serviceBranchDidChange")
}

// MARK: - Colors

extension Color {
    /// Hex `#RRGGBB` or `RRGGBB`.
    init(cadenceHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: UInt64
        switch cleaned.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 0, 0)
        }
        self.init(
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255
        )
    }
}
