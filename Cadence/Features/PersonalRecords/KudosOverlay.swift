import SwiftUI

struct KudosOverlay: View {
    let onFinished: () -> Void

    @State private var opacity: Double = 0
    @State private var scale: CGFloat = 0.92

    var body: some View {
        ZStack {
            Color.black.opacity(0.72 * opacity)
                .ignoresSafeArea()

            VStack(spacing: 14) {
                Image(systemName: "hands.clap.fill")
                    .font(.system(size: 56))
                    .foregroundStyle(CadenceTheme.gold)

                Text("Great Work!")
                    .font(.largeTitle.weight(.bold))
                    .foregroundStyle(.white)

                Text("Run complete")
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .scaleEffect(scale)
            .opacity(opacity)
        }
        .onAppear {
            withAnimation(.easeOut(duration: 0.35)) {
                opacity = 1
                scale = 1
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.easeIn(duration: 0.45)) {
                    opacity = 0
                    scale = 1.04
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    onFinished()
                }
            }
        }
    }
}