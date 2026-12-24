import SwiftUI

struct LapButtonView: View {
    let onLap: () -> Void

    var body: some View {
        Button(action: onLap) {
            Text("Lap")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(CadenceTheme.onPrimaryActionText)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(CadenceTheme.scarlet)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}