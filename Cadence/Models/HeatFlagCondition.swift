import SwiftUI

enum HeatFlagCondition: String {
    case green
    case yellow
    case red
    case black

    /// Approximates WBGT flag conditions from feels-like temperature (°F).
    /// Production should use installed WBGT readings when available.
    static func from(feelsLikeFahrenheit: Double) -> HeatFlagCondition {
        switch feelsLikeFahrenheit {
        case ..<80: .green
        case 80..<85: .yellow
        case 85..<88: .red
        default: .black
        }
    }

    var displayName: String {
        switch self {
        case .green: "Green"
        case .yellow: "Yellow"
        case .red: "Red"
        case .black: "Black"
        }
    }

    /// Fixed: a flag is a safety signal, so it never takes the skin's colors.
    var color: Color {
        switch self {
        case .green: Color(red: 0.2, green: 0.65, blue: 0.3)
        case .yellow: Color(red: 0.9, green: 0.75, blue: 0.1)
        case .red: Color(red: 1.0, green: 0.27, blue: 0.23)
        case .black: Color(red: 0.15, green: 0.15, blue: 0.15)
        }
    }
}