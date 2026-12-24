import SwiftUI

struct UserTypeStep: View {
    @Binding var userType: UserType

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                OnboardingTitle(title: "Who are you?")
                .padding(.bottom, 8)

                ForEach(UserType.allCases) { type in
                    OnboardingChoiceRow(
                        title: type.displayName,
                        glyph: .symbol(icon(for: type)),
                        isSelected: userType == type
                    ) {
                        userType = type
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }

    private func icon(for type: UserType) -> String {
        switch type {
        case .civilian: "person.2"
        case .recruit: "star"
        case .marine: "checkmark.shield"
        }
    }
}
