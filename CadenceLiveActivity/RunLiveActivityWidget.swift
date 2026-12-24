import ActivityKit
import AppIntents
import SwiftUI
import UIKit
import WidgetKit

/// Colors for the Live Activity and the Home Screen widget: the member's service skin or the
/// CADENCE brand skin. Mirrors the roles of the app's `BranchTheme` (keep the hexes in sync):
/// the action color acts, rank ranks, ground grounds. The action color never sets text, and
/// nothing here carries meaning by color alone (tinted, clear and StandBy modes strip it).
struct SkinPalette {
    var ground: Color
    var groundLight: Color
    var charcoal: Color
    /// Opaque card fill (the app's `surface`).
    var panel: Color
    /// Caps labels, icons and the streak flame (the app's `metal`). At least 4.5:1 on ground and panel.
    var rank: Color
    /// Icon and stroke of the one control you can act on (the app's `borderAccent`). Never text.
    var action: Color
    /// Diagonal splash across the ground (the app's `splashAccent`). Light washes run fainter
    /// so text over them keeps its contrast.
    var wash: Color
    var washOpacity: Double
    var mark: Mark

    enum Mark {
        /// An image with a symbol fallback.
        case image(name: String, fallbackSymbol: String)
        /// The CADENCE stencil "C".
        case monogram
    }

    /// `skinRaw == "cadence"` wears the brand; otherwise the service's colors. Unknown or
    /// missing values wear CADENCE rather than any one service.
    static func resolve(branchRaw: String, skinRaw: String?) -> SkinPalette {
        if skinRaw == cadenceSkinRaw { return .cadence }
        switch branchRaw {
        case "marineCorps": return .marineCorps
        case "navy": return .navy
        case "army": return .army
        case "airForce": return .airForce
        case "spaceForce": return .spaceForce
        case "coastGuard": return .coastGuard
        default: return .cadence
        }
    }

    /// `WidgetSnapshotStore.Appearance.skinRaw` / `RunLiveActivityAttributes.skinRaw` for the brand skin.
    static let cadenceSkinRaw = "cadence"

    /// Charcoal ground, sand ranks, scarlet acts (the onboarding palette, `OnboardingTheme`).
    static let cadence = SkinPalette(
        ground: Color(skinHex: 0x1A1B1C),
        groundLight: Color(skinHex: 0x232426),
        charcoal: Color(skinHex: 0x111213),
        panel: Color(skinHex: 0x232426),
        rank: Color(skinHex: 0xC2B280),
        action: Color(skinHex: 0xD0384B),
        wash: Color(skinHex: 0xB32134),
        washOpacity: 0.36,
        mark: .monogram
    )

    static let marineCorps = SkinPalette(
        ground: Color(skinHex: 0x001E2E),
        groundLight: Color(red: 0.06, green: 0.16, blue: 0.24),
        charcoal: Color(red: 0.06, green: 0.06, blue: 0.08),
        panel: Color(red: 0.08, green: 0.12, blue: 0.16),
        rank: Color(red: 0.93, green: 0.75, blue: 0.18),
        action: Color(skinHex: 0xCE1126),
        wash: Color(skinHex: 0xCE1126),
        washOpacity: 0.42,
        mark: .monogram
    )

    /// Gold acts on navy, so the gold wash runs faint.
    static let navy = SkinPalette(
        ground: Color(skinHex: 0x0A1628),
        groundLight: Color(skinHex: 0x1B2A41),
        charcoal: Color(skinHex: 0x121417),
        panel: Color(skinHex: 0x1A2332),
        rank: Color(skinHex: 0xFFD54A),
        action: Color(skinHex: 0xFFCC33),
        wash: Color(skinHex: 0xFFCC33),
        washOpacity: 0.26,
        mark: .monogram
    )

    /// Army Black and Army Green fills; Gold sparingly.
    static let army = SkinPalette(
        ground: Color(skinHex: 0x221F20),
        groundLight: Color(skinHex: 0x2F372F),
        charcoal: Color(skinHex: 0x141212),
        panel: Color(skinHex: 0x2F372F),
        rank: Color(skinHex: 0xFFCC01),
        action: Color(skinHex: 0xFFCC01),
        wash: Color(skinHex: 0x2F372F),
        washOpacity: 0.42,
        mark: .monogram
    )

    static let airForce = SkinPalette(
        ground: Color(skinHex: 0x0B1426),
        groundLight: Color(skinHex: 0x1A2744),
        charcoal: Color(skinHex: 0x0A0C10),
        panel: Color(skinHex: 0x121A2A),
        rank: Color(skinHex: 0xA7B1B8),
        action: Color(skinHex: 0xA7B1B8),
        wash: Color(skinHex: 0x00308F),
        washOpacity: 0.42,
        mark: .monogram
    )

    /// Dark Blue fills, silver rank; the silver wash runs faint.
    static let spaceForce = SkinPalette(
        ground: Color(skinHex: 0x000A14),
        groundLight: Color(skinHex: 0x0A1520),
        charcoal: .black,
        panel: Color(skinHex: 0x0A1520),
        rank: Color(skinHex: 0xC0C0C0),
        action: Color(skinHex: 0xC0C0C0),
        wash: Color(skinHex: 0xC0C0C0),
        washOpacity: 0.24,
        mark: .monogram
    )

    /// CG orange acts; a lighter CG blue ranks (#0072AF is under 4:1 on the dark ground).
    static let coastGuard = SkinPalette(
        ground: Color(skinHex: 0x0A1620),
        groundLight: Color(skinHex: 0x123040),
        charcoal: Color(skinHex: 0x060A0E),
        panel: Color(skinHex: 0x13222D),
        rank: Color(skinHex: 0x4FA6DC),
        action: Color(skinHex: 0xCF4E38),
        wash: Color(skinHex: 0xCF4E38),
        washOpacity: 0.28,
        mark: .monogram
    )
}

extension Color {
    /// 0xRRGGBB, sRGB.
    init(skinHex hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// Opaque diagonal ground with the skin's wash, shared by the widget and the lock screen.
/// The charcoal base keeps the wash from letting a light Home Screen show through.
struct SkinGround: View {
    let palette: SkinPalette
    /// Always-On display: drop the wash so the ground stays dark and calm.
    var dimmed = false

    var body: some View {
        ZStack {
            palette.charcoal
            LinearGradient(
                colors: [
                    palette.ground,
                    palette.groundLight,
                    palette.wash.opacity(dimmed ? 0 : palette.washOpacity),
                    palette.charcoal
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

/// The CADENCE stencil "C" (a heavy C with a slanted bridge cut through it, as on the app icon).
struct CadenceStencilMark: View {
    var color: Color

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                Text("C")
                    .font(.system(size: side, weight: .black).width(.condensed))
                    .foregroundStyle(color)
                Rectangle()
                    .frame(width: side * 0.07, height: side * 1.1)
                    .rotationEffect(.degrees(12))
                    .offset(x: -side * 0.02)
                    .blendMode(.destinationOut)
            }
            .compositingGroup()
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// Lock Screen + Dynamic Island.
/// Mode-specific: distance/time/lap/HIIT/fartlek. No elapsed stopwatch. Pause/resume only (end in-app).
struct RunLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RunLiveActivityAttributes.self) { context in
            lockScreen(context: context)
        } dynamicIsland: { context in
            dynamicIslandContent(context: context)
        }
    }

    private func palette(_ context: ActivityViewContext<RunLiveActivityAttributes>) -> SkinPalette {
        SkinPalette.resolve(branchRaw: context.attributes.branchRaw, skinRaw: context.attributes.skinRaw)
    }

    private func dynamicIslandContent(context: ActivityViewContext<RunLiveActivityAttributes>) -> DynamicIsland {
        let p = palette(context)
        let mode = context.attributes.runModeRaw
        return DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                // Inset from the island's rounded corner, which otherwise clips the caption's first letter.
                leftColumn(context: context, mode: mode)
                    .padding(.leading, 8)
                    .padding(.top, 4)
            }
            DynamicIslandExpandedRegion(.trailing) {
                pauseResumeButton(context: context, size: 14, palette: p)
            }
            DynamicIslandExpandedRegion(.center) {
                Text(context.state.modeLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(p.rank)
                    .lineLimit(1)
            }
            DynamicIslandExpandedRegion(.bottom) {
                islandBottom(context: context, mode: mode, palette: p)
            }
        } compactLeading: {
            Image(systemName: modeSymbol(mode))
                .foregroundStyle(p.rank)
        } compactTrailing: {
            compactTrailingValue(compactValue(context: context))
        } minimal: {
            Image(systemName: modeSymbol(mode))
                .foregroundStyle(p.rank)
        }
        .keylineTint(p.rank)
    }

    /// The run's main figure, with the lap or "done" control beside it when the mode has one.
    @ViewBuilder
    private func islandBottom(
        context: ActivityViewContext<RunLiveActivityAttributes>,
        mode: String,
        palette p: SkinPalette
    ) -> some View {
        let caption = context.state.centerCaption.trimmingCharacters(in: .whitespaces)
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                if !caption.isEmpty {
                    Text(caption.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.5)
                        .foregroundStyle(.white.opacity(0.65))
                }
                Text(mode == "lap" ? context.state.lapLabel : context.state.centerDisplayValue)
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            if mode == "lap" {
                islandActionButton(intent: MarkLapLiveActivityIntent(), title: "Lap", symbol: "flag.checkered", palette: p)
                    .disabled(context.state.isPaused)
            } else if mode == "hiit",
                      LiveActivityCenterInteraction(rawValue: context.state.centerInteractionRaw) == .completeHIIT,
                      context.state.hiitCanCompleteStep {
                islandActionButton(intent: CompleteHIITStepIntent(), title: "Done", symbol: "checkmark", palette: p)
                    .disabled(context.state.isPaused)
            }
        }
        // Same inset as the leading column above, so the two captions line up.
        .padding(.leading, 8)
        .padding(.trailing, 4)
    }

    private func islandActionButton<I: AppIntent>(
        intent: I,
        title: String,
        symbol: String,
        palette p: SkinPalette
    ) -> some View {
        Button(intent: intent) {
            Label(title, systemImage: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Capsule().fill(p.panel))
                .overlay(Capsule().strokeBorder(p.action, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Lock screen

    @ViewBuilder
    private func lockScreen(context: ActivityViewContext<RunLiveActivityAttributes>) -> some View {
        let mode = context.attributes.runModeRaw
        let p = palette(context)

        ZStack {
            RunLockScreenBackdrop(palette: p)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Label(context.state.modeLabel, systemImage: modeSymbol(mode))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(p.rank)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    // State in words, not only the play/pause glyph.
                    if context.state.isPaused {
                        Text("PAUSED")
                            .font(.system(size: 10, weight: .heavy))
                            .tracking(0.8)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }

                HStack(alignment: .center, spacing: 6) {
                    leftColumn(context: context, mode: mode)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    centerColumn(context: context, mode: mode, palette: p)
                        .frame(maxWidth: .infinity)

                    pauseResumeButton(context: context, size: 22, palette: p)
                        .frame(width: 52, height: 52)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(minHeight: 64)

                // Emergency 911 only on lock-screen LA (Profile toggle). No SAPR; not on in-app Active Run.
                if context.state.showEmergencyButton {
                    Button(intent: DialEmergencyIntent()) {
                        HStack(spacing: 8) {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 14, weight: .bold))
                            Text("911")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                        .background(
                            Capsule()
                                .fill(Color(red: 0.86, green: 0.12, blue: 0.12))
                        )
                        .overlay(
                            Capsule()
                                .stroke(Color.white.opacity(0.35), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .activityBackgroundTint(p.ground)
        .activitySystemActionForegroundColor(.white)
    }

    // MARK: Columns

    @ViewBuilder
    private func leftColumn(
        context: ActivityViewContext<RunLiveActivityAttributes>,
        mode: String
    ) -> some View {
        switch mode {
        case "hiit":
            VStack(alignment: .leading, spacing: 3) {
                Text("NOW")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                Text(context.state.primaryStatValue)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let next = context.state.hiitNextSegmentTitle, !next.isEmpty {
                    Text(next)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.38))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
        case "fartlek":
            VStack(alignment: .leading, spacing: 3) {
                Text("PACE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                Text(context.state.primaryStatValue)
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        case "lap":
            VStack(alignment: .leading, spacing: 3) {
                Text("PACE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                Text(context.state.paceLabel)
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        default:
            VStack(alignment: .leading, spacing: 3) {
                Text(context.state.primaryStatLabel)
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.65))
                Text(context.state.primaryStatValue)
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
    }

    @ViewBuilder
    private func centerColumn(
        context: ActivityViewContext<RunLiveActivityAttributes>,
        mode: String,
        palette: SkinPalette
    ) -> some View {
        let interaction = LiveActivityCenterInteraction(rawValue: context.state.centerInteractionRaw) ?? .none

        switch mode {
        case "lap":
            Button(intent: MarkLapLiveActivityIntent()) {
                centerHero(
                    caption: "LAP",
                    value: context.state.lapLabel,
                    systemImage: "flag.checkered",
                    interactive: !context.state.isPaused,
                    palette: palette
                )
            }
            .buttonStyle(.plain)
            .disabled(context.state.isPaused)

        case "hiit":
            if interaction == .completeHIIT, context.state.hiitCanCompleteStep {
                Button(intent: CompleteHIITStepIntent()) {
                    centerHero(
                        caption: "DONE",
                        value: context.state.centerDisplayValue,
                        systemImage: "checkmark.circle.fill",
                        interactive: true,
                        palette: palette
                    )
                }
                .buttonStyle(.plain)
                .disabled(context.state.isPaused)
            } else {
                centerHero(
                    caption: context.state.centerCaption.isEmpty ? "LEFT" : context.state.centerCaption,
                    value: context.state.centerDisplayValue,
                    systemImage: nil,
                    interactive: false,
                    palette: palette
                )
            }

        case "fartlek":
            centerHero(
                caption: "INTERVAL",
                value: context.state.centerDisplayValue,
                systemImage: nil,
                interactive: false,
                palette: palette
            )

        default:
            centerHero(
                caption: context.state.centerCaption.isEmpty ? " " : context.state.centerCaption,
                value: context.state.centerDisplayValue,
                systemImage: nil,
                interactive: false,
                palette: palette
            )
        }
    }

    /// The run's main figure on an opaque panel (no material: it is read mid-run). Only the
    /// tappable hero (lap, HIIT "done") gets the action stroke.
    private func centerHero(
        caption: String,
        value: String,
        systemImage: String?,
        interactive: Bool,
        palette p: SkinPalette
    ) -> some View {
        VStack(spacing: 4) {
            if !caption.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(caption)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white.opacity(0.7))
                    .tracking(0.6)
            }
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(interactive ? p.action : p.rank)
                }
                Text(value)
                    .font(.system(size: 26, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .minimumScaleFactor(0.55)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(p.panel)
        )
        .overlay {
            if interactive {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(p.action, lineWidth: 1.5)
            }
        }
    }

    @ViewBuilder
    private func pauseResumeButton(
        context: ActivityViewContext<RunLiveActivityAttributes>,
        size: CGFloat,
        palette p: SkinPalette
    ) -> some View {
        let iconSize = max(size * 1.1, 20)
        let hit: CGFloat = 48
        let paused = context.state.isPaused
        let label = Image(systemName: paused ? "play.fill" : "pause.fill")
            .font(.system(size: iconSize, weight: .bold))
            .foregroundStyle(p.rank)
            .frame(width: hit, height: hit)
            .background(Circle().fill(Color.white.opacity(0.12)))
            .contentShape(Circle())
        if paused {
            Button(intent: ResumeWorkoutLiveActivityIntent()) { label }
                .buttonStyle(.plain)
                .accessibilityLabel("Resume run")
        } else {
            Button(intent: PauseWorkoutLiveActivityIntent()) { label }
                .buttonStyle(.plain)
                .accessibilityLabel("Pause run")
        }
    }

    private func modeSymbol(_ raw: String) -> String {
        switch raw {
        case "distance": return "figure.run"
        case "time": return "timer"
        case "lap": return "arrow.triangle.2.circlepath"
        case "hiit": return "bolt.heart.fill"
        case "fartlek": return "waveform.path"
        default: return "figure.run"
        }
    }

    @ViewBuilder
    private func compactTrailingValue(_ value: String) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            WidthAwareCompactValue(value: value)
        } else {
            CompactValueText(value: value)
        }
        #else
        CompactValueText(value: value)
        #endif
    }

    private func compactValue(context: ActivityViewContext<RunLiveActivityAttributes>) -> String {
        switch context.attributes.runModeRaw {
        case "time":
            return context.state.countdownLabel ?? context.state.centerDisplayValue
        case "lap":
            return context.state.lapLabel
        case "hiit", "fartlek":
            return context.state.centerDisplayValue
        default:
            return context.state.distanceDisplay
                .replacingOccurrences(of: " mi", with: "")
                .replacingOccurrences(of: " km", with: "")
        }
    }
}

/// Lock screen ground plus the skin's mark bleeding off the right edge (the CADENCE stencil "C"). The Always-On display drops the wash and mark.
private struct RunLockScreenBackdrop: View {
    let palette: SkinPalette
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        ZStack {
            SkinGround(palette: palette, dimmed: isLuminanceReduced)
            if !isLuminanceReduced {
                HStack {
                    Spacer(minLength: 0)
                    mark
                        .frame(width: 150, height: 150)
                        .opacity(0.14)
                        .offset(x: 36, y: 8)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var mark: some View {
        switch palette.mark {
        case .monogram:
            CadenceStencilMark(color: palette.rank)
        case .image(let name, let fallbackSymbol):
            if UIImage(named: name) != nil {
                Image(name)
                    .resizable()
                    .scaledToFit()
            } else {
                Image(systemName: fallbackSymbol)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(palette.rank.opacity(0.35))
            }
        }
    }
}

private struct CompactValueText: View {
    let value: String

    var body: some View {
        Text(value)
            .font(.caption2.monospacedDigit())
            .minimumScaleFactor(0.6)
            .lineLimit(1)
    }
}

// Needs the iOS 27 SDK (Xcode 27, Swift 6.4); Xcode 26 builds keep the plain text.
#if compiler(>=6.4)
/// In landscape the compact Dynamic Island can't grow, so show the shortest form of the value.
@available(iOS 27.0, *)
private struct WidthAwareCompactValue: View {
    let value: String
    @Environment(\.isDynamicIslandLimitedInWidth) private var isLimitedInWidth

    var body: some View {
        CompactValueText(value: isLimitedInWidth ? shortValue : value)
            .accessibilityLabel(value)
    }

    /// "Interval  04 : 32" → "04:32", "12 reps" → "12".
    private var shortValue: String {
        (value.components(separatedBy: "  ").last ?? value)
            .replacingOccurrences(of: " : ", with: ":")
            .replacingOccurrences(of: " reps", with: "")
    }
}
#endif
