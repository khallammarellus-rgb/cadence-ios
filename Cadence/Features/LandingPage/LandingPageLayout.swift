import SwiftUI

enum LandingPageLayout {
    static let sectionSpacing: CGFloat = 10
}

/// Icon, one-line title and a down chevron: the label of a Landing chip.
struct LandingChipLabel: View {
    let systemImage: String
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
            Text(title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.white.opacity(0.6))
        }
    }
}

extension View {
    /// Landing's glass capsule chip: white label, 44 pt tall.
    func landingChip(fillsWidth: Bool = false) -> some View {
        foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: 44)
            .contentShape(Capsule())
            .cadenceGlass(in: Capsule())
    }
}
