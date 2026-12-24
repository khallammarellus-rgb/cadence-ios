import SwiftUI

struct BeginButtonView: View {
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    let onBegin: () -> Void

    private let sealSize: CGFloat = 140

    var body: some View {
        // Frame matches the gradient's end radius (1.2 × seal) so the glow never shows a square edge.
        let glowSize = sealSize * 2.4
        let glowColor = Self.sealGlowColor

        Button(action: onBegin) {
            RunSealButtonView(mode: runConfiguration.configuration.mode)
                .frame(width: sealSize, height: sealSize)
        }
        .buttonStyle(SealButtonStyle())
        .frame(width: sealSize, height: sealSize)
        .contentShape(Circle())
        .accessibilityLabel("Begin quick run")
        .background(
            RadialGradient(
                colors: [
                    glowColor.opacity(0.5),
                    glowColor.opacity(0.18),
                    glowColor.opacity(0.04),
                    .clear
                ],
                center: .center,
                startRadius: sealSize * 0.3,
                endRadius: sealSize * 1.2
            )
            .frame(width: glowSize, height: glowSize)
            .allowsHitTesting(false)
        )
    }

    /// The skin's glow: its border accent (Army gold, Air Force and Space Force silver); CADENCE keeps scarlet.
    static var sealGlowColor: Color {
        CadenceTheme.glow
    }

    /// The skin's metal.
    static var sealRingColor: Color {
        CadenceTheme.iconAccent
    }

    /// Ground → black.
    static var sealFillColors: [Color] {
        [CadenceTheme.navy, .black]
    }
}

struct SealButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeInOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct ActiveRunSealView: View {
    let mode: RunMode
    let featuredTitle: String
    let featuredValue: String
    let featuredUnit: String
    var diameter: CGFloat = 220
    var onTap: (() -> Void)?

    private var ring: Color { BeginButtonView.sealRingColor }
    private var glow: Color { BeginButtonView.sealGlowColor }

    var body: some View {
        let glowSize = diameter * 1.35
        ZStack {
            RadialGradient(
                colors: [
                    glow.opacity(0.4),
                    glow.opacity(0.12),
                    .clear
                ],
                center: .center,
                startRadius: diameter * 0.25,
                endRadius: glowSize * 0.5
            )
            .frame(width: glowSize, height: glowSize)
            .allowsHitTesting(false)

            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: BeginButtonView.sealFillColors,
                            center: .center,
                            startRadius: 20,
                            endRadius: diameter * 0.5
                        )
                    )

                Circle()
                    .stroke(ring, lineWidth: 4)

                Circle()
                    .stroke(ring.opacity(0.35), lineWidth: 1)
                    .padding(diameter * 0.08)

                VStack(spacing: 4) {
                    Image(systemName: mode.systemImage)
                        .font(.system(size: diameter * 0.1, weight: .medium))
                        .foregroundStyle(ring.opacity(0.9))

                    Text(featuredValue)
                        .font(.system(size: diameter * 0.26, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white) // hero metric stays white on black seal
                        .minimumScaleFactor(0.45)
                        .lineLimit(1)
                        .padding(.horizontal, diameter * 0.12)

                    if !featuredUnit.isEmpty {
                        Text(featuredUnit)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CadenceTheme.dressGold)
                            .lineLimit(2)
                            .minimumScaleFactor(0.7)
                            .multilineTextAlignment(.center)
                    }

                    Text(featuredTitle.uppercased())
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(CadenceTheme.mutedText)
                        .tracking(1.2)
                }
                .padding(.horizontal, diameter * 0.1)
            }
            .frame(width: diameter, height: diameter)
            .shadow(color: glow.opacity(0.35), radius: 24)
            .shadow(color: ring.opacity(0.15), radius: 10)
        }
        .frame(width: diameter, height: diameter)
        .animation(.easeInOut(duration: 0.35), value: featuredValue)
        .contentShape(Circle())
        .onTapGesture { onTap?() }
    }
}

struct RunSealButtonView: View {
    let mode: RunMode

    private var ring: Color { BeginButtonView.sealRingColor }
    private var glow: Color { BeginButtonView.sealGlowColor }

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: BeginButtonView.sealFillColors,
                        center: .center,
                        startRadius: 10,
                        endRadius: 70
                    )
                )

            Circle()
                .stroke(ring, lineWidth: 3)

            Circle()
                .stroke(ring.opacity(0.35), lineWidth: 1)
                .padding(10)

            Image(systemName: mode.systemImage)
                .font(.system(size: 40, weight: .medium))
                .foregroundStyle(ring)
                .symbolRenderingMode(.hierarchical)
        }
        .shadow(color: glow.opacity(0.4), radius: 20)
        .shadow(color: ring.opacity(0.2), radius: 8)
        .animation(.easeInOut(duration: 0.25), value: mode)
    }
}