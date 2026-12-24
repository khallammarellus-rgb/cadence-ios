import SwiftUI

enum PanelDismissStyle {
    /// Slides the entire panel down (root overlay).
    case vertical
    /// Slides to the previous panel within a horizontal stack.
    case horizontal
}

struct SlideUpPanel<Content: View>: View {
    let title: String
    let subtitle: String?
    var dismissStyle: PanelDismissStyle = .vertical
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    @State private var panelOffset: CGFloat = 400
    @State private var backdropOpacity: Double = 0

    var body: some View {
        GeometryReader { geometry in
            // Full height including safe areas, from the window rather than the screen: iPhone apps
            // are resizable on iPad and in iPhone Mirroring.
            let windowHeight = geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom
            ZStack {
                Color.black.opacity(backdropOpacity)
                    .ignoresSafeArea()
                    .onTapGesture(perform: dismissPanel)

                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    VStack(spacing: 0) {
                        header
                        content()
                    }
                    .frame(maxHeight: windowHeight * 0.88)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(CadenceTheme.charcoal.opacity(0.96))
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .stroke(CadenceTheme.scarlet.opacity(0.35), lineWidth: 1)
                            )
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                    .offset(y: panelOffset)
                }
            }
        }
        .onAppear {
            panelOffset = 400
            backdropOpacity = 0
            withAnimation(.easeOut(duration: 0.34)) {
                panelOffset = 0
                backdropOpacity = 0.5
            }
        }
    }

    private func dismissPanel() {
        guard dismissStyle == .vertical else {
            onBack()
            return
        }
        withAnimation(.easeIn(duration: 0.28)) {
            panelOffset = 400
            backdropOpacity = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            onBack()
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: dismissPanel) {
                Image(systemName: dismissStyle == .vertical ? "chevron.down" : "chevron.left")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(CadenceTheme.tint)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial)
                    .clipShape(Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.cadenceSectionTitle)
                    .foregroundStyle(.white)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
        .padding(.bottom, 12)
    }
}

struct HorizontalPanelStack<Root: View, Detail: View>: View {
    let showsDetail: Bool
    @ViewBuilder let root: () -> Root
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            HStack(spacing: 0) {
                root()
                    .frame(width: width)
                detail()
                    .frame(width: width)
            }
            .offset(x: showsDetail ? -width : 0)
            .animation(.easeInOut(duration: 0.32), value: showsDetail)
        }
    }
}