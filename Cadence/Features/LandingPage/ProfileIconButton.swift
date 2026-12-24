import SwiftUI

struct ProfileIconButton: View {
    let action: () -> Void

    var body: some View {
        CadenceIconButton(
            systemName: "person",
            accessibilityLabelText: "Profile",
            action: action
        )
    }
}
