import SwiftUI

/// First onboarding step. Letter codes stand in for service insignia (none are shown in onboarding);
/// the branch skin itself applies once setup finishes.
struct ServiceBranchStep: View {
    @Binding var serviceBranch: ServiceBranch

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                OnboardingTitle(title: "Your service")
                .padding(.bottom, 10)

                ForEach(ServiceBranch.allCases) { branch in
                    OnboardingChoiceRow(
                        title: branch.displayName,
                        subtitle: branch.shortName,
                        glyph: .monogram(monogram(for: branch)),
                        isSelected: serviceBranch == branch
                    ) {
                        serviceBranch = branch
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private func monogram(for branch: ServiceBranch) -> String {
        switch branch {
        case .marineCorps: "MC"
        case .navy: "N"
        case .army: "A"
        case .airForce: "AF"
        case .spaceForce: "SF"
        case .coastGuard: "CG"
        }
    }
}
