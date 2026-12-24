import SwiftUI

/// Small flame overlay for **organization** roster and leaderboard avatars only.
/// empty = no data · yellow = normal · red = elevated · black = risk
struct StrainFlameBadge: View {
    let kind: StrainFlameKind
    var size: CGFloat = 14

    var body: some View {
        Image(systemName: kind == .empty ? "flame" : "flame.fill")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .accessibilityLabel(accessibilityLabel)
    }

    private var color: Color {
        switch kind {
        case .empty: return CadenceTheme.mutedText.opacity(0.55)
        case .normal: return Color(cadenceHex: "F5C518") // yellow
        case .elevated: return CadenceTheme.danger
        case .risk: return Color.black
        }
    }

    private var accessibilityLabel: String {
        switch kind {
        case .empty: return "No data"
        case .normal: return "Normal"
        case .elevated: return "Elevated"
        case .risk: return "Risk"
        }
    }
}

extension View {
    /// Places a flame at the top-trailing corner of an avatar.
    func orgStrainFlameOverlay(_ kind: StrainFlameKind, avatarSize: CGFloat) -> some View {
        overlay(alignment: .topTrailing) {
            StrainFlameBadge(kind: kind, size: max(11, avatarSize * 0.32))
                .offset(x: 2, y: -2)
                .shadow(color: .black.opacity(0.45), radius: 1, x: 0, y: 0.5)
        }
    }
}
