import SwiftUI

struct SettingsIconButton: View {
    let action: () -> Void

    var body: some View {
        CadenceIconButton(
            systemName: "gearshape",
            accessibilityLabelText: "Run settings",
            action: action
        )
    }
}
