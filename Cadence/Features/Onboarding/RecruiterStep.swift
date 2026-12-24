import SwiftUI

struct RecruiterStep: View {
    @Binding var recruiterInterest: RecruiterInterest

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                OnboardingTitle(title: "Connect with a recruiter?")
                .padding(.bottom, 8)

                ForEach(RecruiterInterest.allCases) { option in
                    OnboardingChoiceRow(
                        title: option.displayName,
                        isSelected: recruiterInterest == option
                    ) {
                        recruiterInterest = option
                    }
                }

                if recruiterInterest == .yes {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Recruiter contact coming in v1.1", systemImage: "info.circle")
                            .font(.subheadline)
                            .foregroundStyle(OnboardingTheme.sand)
                    }
                    .onboardingCard()
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }
}
