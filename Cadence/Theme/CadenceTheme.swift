import SwiftUI

/// Cadence design tokens.
///
/// Skins: colors resolve from the CADENCE brand skin or `ServiceBranchStore.current` via `BranchTheme`.
/// Hierarchy: **accent acts · metal ranks · ground grounds**. HIG still wins.
enum CadenceTheme {
    // MARK: - Active skin

    /// The service whose colors are showing; nil while the CADENCE skin is on.
    static var skinBranch: ServiceBranch? {
        CadenceSkinStore.current == .cadence ? nil : ServiceBranchStore.current
    }

    private static var branch: BranchTheme {
        skinBranch.map(BranchTheme.theme(for:)) ?? BranchTheme.cadence
    }

    // MARK: - Palette (dynamic — recompute each access after branch change)

    /// Primary action / fill color (branch-aware).
    static var scarlet: Color { branch.primaryAction }
    static var deepScarlet: Color { branch.deepAccent }
    static var navy: Color { branch.ground }
    static var navyLight: Color { branch.groundLight }
    /// Rank / sparse accent metal (Army Gold only sparingly, etc.).
    static var gold: Color { branch.metal }
    static var dressGold: Color { branch.dressMetal }
    static var charcoal: Color { branch.charcoal }
    static var surface: Color { branch.surface }
    /// Body secondary text (Army uses Gray 02 #D5D5D7).
    static var mutedText: Color { branch.bodyText }
    /// Bezel / icon ring / glow stroke.
    static var borderAccent: Color { branch.borderAccent }
    /// Text, icons, chart lines, selection marks and system controls on the ground: the border accent,
    /// which reads on every skin's dark ground (Army green or Space Force navy fills would vanish).
    /// `scarlet` stays for fills, with `onPrimaryActionText` on them.
    static var tint: Color { branch.borderAccent }
    /// Glow behind the seal and primary buttons: the border accent; CADENCE keeps onboarding's scarlet.
    static var glow: Color { skinBranch == nil ? scarlet : borderAccent }
    static let danger = Color(red: 0.86, green: 0.15, blue: 0.15)
    static let success = Color(red: 0.25, green: 0.72, blue: 0.38)

    static var markImageName: String { branch.markImageName }
    static var markSystemImage: String { branch.markSystemImage }

    // Fixed per-branch colors used in this file, parsed once.
    fileprivate static let armyGray02 = Color(cadenceHex: "D5D5D7")
    fileprivate static let navyInk = Color(cadenceHex: "0A1628")
    fileprivate static let silverChipInk = Color(cadenceHex: "0A0C10")

    /// Primary readable text on cards/fields. Every skin sits on a dark ground.
    static var primaryText: Color {
        skinBranch == .army ? armyGray02 : .white
    }

    /// Icons / seal rings / glow that track the skin's metal.
    static var iconAccent: Color { gold }

    /// Field / menu fill for form chrome.
    static var fieldFill: Color { Color.white.opacity(0.08) }

    /// Text on fieldFill.
    static var fieldText: Color { .white }

    /// Label color on solid `scarlet` / primary-action fills (badges, primary buttons): navy ink on
    /// Navy's gold, white on every other skin's fill.
    static var onPrimaryActionText: Color {
        skinBranch == .navy ? navyInk : .white
    }

    /// High-visibility badge chip fill (inbox / profile alert) — uses border metal/accent.
    static var badgeFill: Color { borderAccent }

    /// Text/icon on `badgeFill`.
    static var onBadgeText: Color {
        switch skinBranch {
        case .navy?, .army?: return navyInk // gold chip
        case .airForce?, .spaceForce?: return silverChipInk // silver chip
        case nil: return OnboardingTheme.charcoal // CADENCE sand chip
        default: return .white // scarlet / orange chips
        }
    }

    // MARK: - Route path (always Marine Corps scarlet / gold — never branch-swaps)

    /// Fixed Marine scarlet for map polylines across all service skins.
    static let routeScarlet = Color(cadenceHex: "CE1126")
    /// Fixed Marine gold for route accents.
    static let routeGold = Color(red: 0.93, green: 0.75, blue: 0.18)

    /// Live Activity extension-safe defaults (Marines); extension also maps `branchRaw`.
    enum LiveActivity {
        static let scarlet = Color(red: 0.808, green: 0.067, blue: 0.149)
        static let navy = Color(red: 0.0, green: 0.118, blue: 0.180)
        static let gold = Color(red: 0.93, green: 0.75, blue: 0.18)
        static let danger = Color(red: 0.86, green: 0.15, blue: 0.15)
    }

    // MARK: - Layout

    static let cardPadding: CGFloat = 16
    static let cornerRadius: CGFloat = 16
    static let smallCornerRadius: CGFloat = 8
    static let standardSpacing: CGFloat = 16
    static let smallSpacing: CGFloat = 8
    static let sectionLabelTracking: CGFloat = 0.8
    static let iconButtonSize: CGFloat = 44

    static let strokeSubtle: CGFloat = 0.12
    static let strokeAccent: CGFloat = 0.45

    // MARK: - Mode accent (icon / selection only)

    static func modeAccent(_ mode: RunMode) -> Color {
        switch mode {
        case .distance: return gold
        case .time: return dressGold
        case .lap: return gold.opacity(0.9)
        case .hiit: return scarlet
        case .fartlek: return gold
        }
    }

    // MARK: - Gradients

    static var backgroundGradient: LinearGradient {
        branch.backgroundGradient
    }

    /// Diagonal ground + splash for the launch screen.
    static var loadingGradient: LinearGradient {
        branch.loadingGradient
    }

    static var scarletGlow: RadialGradient {
        RadialGradient(
            colors: [scarlet.opacity(0.4), .clear],
            center: .center,
            startRadius: 40,
            endRadius: 280
        )
    }

    static func subtleVignette(width: CGFloat, opacity: Double = 0.55) -> some View {
        RadialGradient(
            colors: [Color.black.opacity(opacity), .clear],
            center: .center,
            startRadius: width * 0.3,
            endRadius: width * 0.85
        )
    }

    // MARK: - Typography helpers
    // Note: historical topo map backgrounds were abandoned — they expanded layout and pushed UI off-screen.

    static func sectionLabel(_ text: String, color: Color? = nil) -> some View {
        Text(text.uppercased())
            .font(.caption.weight(.bold)) // system — not a page title
            // Metal sparingly for rank labels.
            .foregroundStyle(color ?? gold)
            .tracking(sectionLabelTracking)
    }

    static func monoStat(size: CGFloat = 17, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

// MARK: - Cards & headers

struct CadenceCardStyle: ViewModifier {
    /// When true, the hero's border accent fades slightly to the right for foreground depth.
    var bezelDepth: Bool = true
    /// The one card per screen that keeps the accent stroke and glow; every other card is flat.
    var hero: Bool = false

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if hero {
            heroBody(content)
        } else {
            flatBody(content)
        }
    }

    /// Opaque fill one step lighter than the ground, hairline top highlight, no glow.
    private func flatBody(_ content: Content) -> some View {
        content
            .padding(CadenceTheme.cardPadding)
            .background {
                shape.fill(CadenceTheme.surface)
                shape.fill(Color.white.opacity(0.05))
            }
            .clipShape(shape)
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.12), Color.white.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .center
                    ),
                    lineWidth: 0.75
                )
            }
    }

    private func heroBody(_ content: Content) -> some View {
        content
            .padding(CadenceTheme.cardPadding)
            // Solid skin surface fill (SF dark blue, Army green, etc.) under light glass.
            .background { shape.fill(CadenceTheme.surface.opacity(0.92)) }
            .background { shape.fill(.ultraThinMaterial.opacity(0.35)) }
            .clipShape(shape)
            .overlay {
                if bezelDepth {
                    shape
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    CadenceTheme.borderAccent.opacity(0.75),
                                    CadenceTheme.borderAccent.opacity(0.35),
                                    CadenceTheme.borderAccent.opacity(0.08)
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            lineWidth: 1.5
                        )
                        .shadow(color: CadenceTheme.borderAccent.opacity(0.35), radius: 8, x: 3, y: 2)
                } else {
                    shape.stroke(CadenceTheme.borderAccent.opacity(CadenceTheme.strokeSubtle), lineWidth: 1)
                }
            }
            .shadow(color: .black.opacity(0.18), radius: 10, x: 2, y: 5)
            .shadow(color: CadenceTheme.borderAccent.opacity(bezelDepth ? 0.18 : 0.06), radius: 14, x: bezelDepth ? 4 : 0, y: 6)
    }
}

extension View {
    /// Flat card. Pass `hero: true` for the one card per screen that keeps the accent bezel;
    /// `bezelDepth: false` softens that bezel to a hairline.
    func cadenceCard(bezelDepth: Bool = true, hero: Bool = false) -> some View {
        modifier(CadenceCardStyle(bezelDepth: bezelDepth, hero: hero))
    }

    /// Liquid Glass on iOS 26+, a standard material before.
    @ViewBuilder
    func cadenceGlass<S: Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(CadenceLightSkin.glass, in: shape)
        } else {
            background(.ultraThinMaterial, in: shape)
        }
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.cadenceSectionTitle)
                .foregroundStyle(CadenceTheme.primaryText)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }
}

// MARK: - Buttons

struct CadencePrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        let labelColor = CadenceTheme.onPrimaryActionText
        // CADENCE: scarlet glow and a lighter scarlet stroke (onboarding's button), not sand.
        let isCadence = CadenceTheme.skinBranch == nil
        let glowColor = CadenceTheme.glow
        let strokeColor: Color = isCadence ? OnboardingTheme.scarletStroke : CadenceTheme.borderAccent
        return configuration.label
            .font(.headline)
            .foregroundStyle(labelColor)
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .background(
                Capsule()
                    .fill(CadenceTheme.scarlet.opacity(configuration.isPressed ? 0.85 : 1))
            )
            .overlay(
                Capsule()
                    .stroke(strokeColor.opacity(0.85), lineWidth: 1.5)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .shadow(
                color: glowColor.opacity(0.55),
                radius: configuration.isPressed ? 6 : 12,
                x: 0,
                y: configuration.isPressed ? 1 : 0
            )
            .shadow(
                color: glowColor.opacity(0.25),
                radius: configuration.isPressed ? 4 : 8,
                x: 0,
                y: configuration.isPressed ? 1 : 3
            )
    }
}

struct CadenceSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .background { CadenceSecondaryCapsule() }
            // Neutral hairline: the accent stays for the one primary action.
            .overlay(
                Capsule()
                    .stroke(Color.white.opacity(0.14), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
    }
}

/// Compact preset / filter chip — briefing-style selector.
struct CadenceChip: View {
    let title: String
    var isSelected: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.white : CadenceTheme.mutedText)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(isSelected ? CadenceTheme.scarlet.opacity(0.9) : Color.white.opacity(0.06))
                )
                .overlay(
                    Capsule()
                        .stroke(
                            isSelected ? CadenceTheme.borderAccent.opacity(0.45) : Color.white.opacity(0.12),
                            lineWidth: 1
                        )
                )
        }
        .buttonStyle(.plain)
    }
}

/// Circular glass chrome for profile / settings / music — 44pt hit target (HIG).
struct CadenceIconButton: View {
    let systemName: String
    var accessibilityLabelText: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(.white)
                .frame(width: CadenceTheme.iconButtonSize, height: CadenceTheme.iconButtonSize)
                .contentShape(Circle())
                .cadenceGlass(in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabelText)
    }
}
