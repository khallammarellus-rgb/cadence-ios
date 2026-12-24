import SwiftUI

/// Per-service color tokens. Application chrome structure stays the same; only tokens swap.
struct BranchTheme: Equatable {
    var accent: Color
    var deepAccent: Color
    var ground: Color
    var groundLight: Color
    var metal: Color
    var dressMetal: Color
    var charcoal: Color
    var surface: Color
    /// Primary button / chip / window fill.
    var primaryAction: Color
    /// Secondary body text.
    var bodyText: Color
    /// Border / icon-ring / button glow.
    var borderAccent: Color
    /// Diagonal splash on loading / LA (Marine scarlet; branch accent otherwise).
    var splashAccent: Color
    var markImageName: String
    var markSystemImage: String

    var backgroundGradient: LinearGradient {
        LinearGradient(
            colors: [ground, charcoal, Color.black],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Marine-style diagonal ground + splash (used on loading for every branch).
    var loadingGradient: LinearGradient {
        LinearGradient(
            colors: [
                ground,
                groundLight,
                splashAccent.opacity(0.55),
                charcoal
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var liveActivityGradient: LinearGradient {
        loadingGradient
    }

    static func theme(for branch: ServiceBranch) -> BranchTheme {
        switch branch {
        case .marineCorps: return Built.marineCorps
        case .navy: return Built.navy
        case .army: return Built.army
        case .airForce: return Built.airForce
        case .spaceForce: return Built.spaceForce
        case .coastGuard: return Built.coastGuard
        }
    }

    /// The CADENCE brand skin: the onboarding palette (`OnboardingTheme`) carried into the app.
    /// Steel blue ranks, scarlet acts; no service marks. The light map look lives in `CadenceLightSkin`.
    static let cadence = BranchTheme(
        accent: OnboardingTheme.scarlet,
        deepAccent: Color(cadenceHex: "8A1A28"),
        ground: OnboardingTheme.charcoal,
        groundLight: OnboardingTheme.panel,
        metal: OnboardingTheme.steelBlue,
        dressMetal: OnboardingTheme.muted,
        charcoal: Color(cadenceHex: "111213"),
        surface: OnboardingTheme.panel,
        primaryAction: OnboardingTheme.scarlet,
        bodyText: OnboardingTheme.muted,
        borderAccent: OnboardingTheme.steelBlue,
        splashAccent: OnboardingTheme.scarlet,
        markImageName: "CadenceLogo",
        markSystemImage: "c.circle"
    )

    /// Each branch's tokens, built on first use. Every `CadenceTheme` color reads a theme on every
    /// render, and building one parses ~15 hex colors.
    private enum Built {
        static let marineCorps = make(for: .marineCorps)
        static let navy = make(for: .navy)
        static let army = make(for: .army)
        static let airForce = make(for: .airForce)
        static let spaceForce = make(for: .spaceForce)
        static let coastGuard = make(for: .coastGuard)
    }

    private static func make(for branch: ServiceBranch) -> BranchTheme {
        switch branch {
        case .marineCorps:
            return BranchTheme(
                accent: Color(cadenceHex: "CE1126"),
                deepAccent: Color(cadenceHex: "940000"),
                ground: Color(cadenceHex: "001E2E"),
                groundLight: Color(red: 0.06, green: 0.16, blue: 0.24),
                metal: Color(red: 0.93, green: 0.75, blue: 0.18),
                dressMetal: Color(red: 0.52, green: 0.46, blue: 0.31),
                charcoal: Color(red: 0.06, green: 0.06, blue: 0.08),
                surface: Color(red: 0.08, green: 0.12, blue: 0.16),
                primaryAction: Color(cadenceHex: "CE1126"),
                bodyText: Color.white.opacity(0.72),
                // Marine bezels stay scarlet (not gold).
                borderAccent: Color(cadenceHex: "CE1126"),
                splashAccent: Color(cadenceHex: "CE1126"),
                markImageName: branch.loadingMarkImageName,
                markSystemImage: branch.markSystemImage
            )

        case .navy:
            // Gold CTAs on navy: keep metal bright; body text higher contrast for readability.
            return BranchTheme(
                accent: Color(cadenceHex: "003B5C"),
                deepAccent: Color(cadenceHex: "00263D"),
                ground: Color(cadenceHex: "0A1628"),
                groundLight: Color(cadenceHex: "1B2A41"),
                metal: Color(cadenceHex: "FFD54A"), // slightly brighter gold for rank labels
                dressMetal: Color(cadenceHex: "C5CCD3"),
                charcoal: Color(cadenceHex: "121417"),
                surface: Color(cadenceHex: "1A2332"),
                primaryAction: Color(cadenceHex: "FFCC33"), // gold fill → dark label in button style
                bodyText: Color.white.opacity(0.88),
                borderAccent: Color(cadenceHex: "FFCC33"),
                splashAccent: Color(cadenceHex: "FFCC33"),
                markImageName: branch.loadingMarkImageName,
                markSystemImage: branch.markSystemImage
            )

        case .army:
            // Fills: Army Black #221F20 + Army Green #2F372F.
            // Text: Gray 02 #D5D5D7. Gold #FFCC01 sparingly + button glow.
            return BranchTheme(
                accent: Color(cadenceHex: "2F372F"),
                deepAccent: Color(cadenceHex: "221F20"),
                ground: Color(cadenceHex: "221F20"),
                groundLight: Color(cadenceHex: "2F372F"),
                metal: Color(cadenceHex: "FFCC01"),
                dressMetal: Color(cadenceHex: "D5D5D7"),
                charcoal: Color(cadenceHex: "141212"),
                surface: Color(cadenceHex: "2F372F"),       // window fill green
                primaryAction: Color(cadenceHex: "2F372F"), // button fill green
                bodyText: Color(cadenceHex: "D5D5D7"),
                borderAccent: Color(cadenceHex: "FFCC01"),  // gold glow on buttons
                splashAccent: Color(cadenceHex: "2F372F"),
                markImageName: branch.loadingMarkImageName,
                markSystemImage: branch.markSystemImage
            )

        case .airForce:
            // Restored AF blue styling (pre–aircraft-grey pass).
            return BranchTheme(
                accent: Color(cadenceHex: "00308F"),
                deepAccent: Color(cadenceHex: "001F5B"),
                ground: Color(cadenceHex: "0B1426"),
                groundLight: Color(cadenceHex: "1A2744"),
                metal: Color(cadenceHex: "A7B1B8"),
                dressMetal: Color(cadenceHex: "C5A572"),
                charcoal: Color(cadenceHex: "0A0C10"),
                surface: Color(cadenceHex: "121A2A"),
                primaryAction: Color(cadenceHex: "00308F"),
                bodyText: Color.white.opacity(0.78),
                borderAccent: Color(cadenceHex: "A7B1B8"),  // glow
                splashAccent: Color(cadenceHex: "00308F"),
                markImageName: branch.loadingMarkImageName,
                markSystemImage: branch.markSystemImage
            )

        case .spaceForce:
            // Dark Blue #000A14 for button + window fills. Silver #C0C0C0 border/glow.
            return BranchTheme(
                accent: Color(cadenceHex: "000A14"),
                deepAccent: Color(cadenceHex: "00060C"),
                ground: Color(cadenceHex: "000A14"),
                groundLight: Color(cadenceHex: "0A1520"),
                metal: Color(cadenceHex: "C0C0C0"),
                dressMetal: Color(cadenceHex: "A0A0A0"),
                charcoal: Color(cadenceHex: "000000"),
                surface: Color(cadenceHex: "000A14"),       // window fill
                primaryAction: Color(cadenceHex: "000A14"), // button fill
                bodyText: Color.white.opacity(0.85),
                borderAccent: Color(cadenceHex: "C0C0C0"),
                splashAccent: Color(cadenceHex: "C0C0C0"),
                markImageName: branch.loadingMarkImageName,
                markSystemImage: branch.markSystemImage
            )

        case .coastGuard:
            // On the shared dark surfaces like every other skin: CG orange acts (white label passes
            // 4.5:1 on #C4452F), a lighter CG blue ranks. The light white-glass cards are gone.
            return BranchTheme(
                accent: Color(cadenceHex: "C4452F"),
                deepAccent: Color(cadenceHex: "0072AF"),
                ground: Color(cadenceHex: "0A1620"),
                groundLight: Color(cadenceHex: "123040"),
                metal: Color(cadenceHex: "4FA6DC"),
                dressMetal: Color(cadenceHex: "4FA6DC").opacity(0.85),
                charcoal: Color(cadenceHex: "060A0E"),
                surface: Color(cadenceHex: "13222D"),
                primaryAction: Color(cadenceHex: "C4452F"),
                bodyText: Color.white.opacity(0.78),
                borderAccent: Color(cadenceHex: "CF4E38"),  // orange bezels / glows
                splashAccent: Color(cadenceHex: "CF4E38"),  // diagonal CG red/orange wash
                markImageName: branch.loadingMarkImageName,
                markSystemImage: branch.markSystemImage
            )
        }
    }
}

// MARK: - Skin (service colors or the CADENCE brand)

/// What the app wears: the member's service colors, or the CADENCE brand skin.
enum CadenceSkin: String, CaseIterable, Identifiable {
    case service
    case cadence

    var id: String { rawValue }
}

/// The skin for this iPhone (UserDefaults only, never CloudKit). Civilians start in CADENCE;
/// a choice made in Settings wins from then on.
enum CadenceSkinStore {
    /// Settings choice. Absent until someone picks, so the default can follow the user type.
    static let choiceKey = "cadenceSkinChoice"
    /// The profile's user type, mirrored so the theme resolves without a SwiftData fetch.
    static let civilianKey = "cadenceSkinProfileIsCivilian"

    static var current: CadenceSkin {
        let defaults = UserDefaults.standard
        if let raw = defaults.string(forKey: choiceKey), let skin = CadenceSkin(rawValue: raw) {
            return skin
        }
        return defaults.bool(forKey: civilianKey) ? .cadence : .service
    }

    static func choose(_ skin: CadenceSkin) {
        let before = current
        UserDefaults.standard.set(skin.rawValue, forKey: choiceKey)
        postIfChanged(from: before)
    }

    /// Keeps the user-type default current; RootView calls it on appear and when the type changes.
    static func syncUserType(_ userType: UserType) {
        let isCivilian = userType == .civilian
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: civilianKey) as? Bool != isCivilian else { return }
        let before = current
        defaults.set(isCivilian, forKey: civilianKey)
        postIfChanged(from: before)
    }

    /// Same contract as `.serviceBranchDidChange`: post only on a real change (RootView remounts on it).
    private static func postIfChanged(from before: CadenceSkin) {
        let after = current
        guard after != before else { return }
        NotificationCenter.default.post(name: .cadenceSkinDidChange, object: after)
    }
}

extension Notification.Name {
    static let cadenceSkinDidChange = Notification.Name("com.cadence.skinDidChange")
}

// MARK: - Onboarding shell (service-agnostic)

/// Cadence brand chrome for sign-in and onboarding (palette from `Branding/CADENCE.thmx`).
/// Never branch-skinned: the chosen service's colors take over only after setup finishes.
/// Sand ranks (step counter, selection, icons); scarlet acts (one primary button per screen).
enum OnboardingTheme {
    /// Charcoal #1A1B1C — ground for every step.
    static let charcoal = Color(cadenceHex: "1A1B1C")
    /// Card and field surface.
    static let panel = Color(cadenceHex: "232426")
    /// Card hairline.
    static let hairline = Color(cadenceHex: "333436")
    /// Empty progress segment / field stroke.
    static let track = Color(cadenceHex: "3A3B3C")
    /// Stencil sand #C2B280 from the app icon.
    static let sand = Color(cadenceHex: "C2B280")
    /// Steel blue #669BBC (CADENCE.thmx accent3). Ranks in the Default skin, in place of sand.
    static let steelBlue = Color(cadenceHex: "669BBC")
    /// Scarlet #B32134 — the primary action only.
    static let scarlet = Color(cadenceHex: "B32134")
    /// Lighter scarlet for the primary button's stroke.
    static let scarletStroke = Color(cadenceHex: "D0384B")
    /// Validation text: scarlet lifted so small type stays legible on charcoal.
    static let alert = Color(cadenceHex: "E0707E")
    /// Space white #F8FBF2 — primary text.
    static let spaceWhite = Color(cadenceHex: "F8FBF2")
    /// Secondary text, about 8:1 on charcoal.
    static let muted = Color(cadenceHex: "A9ACA4")

    static let cornerRadius: CGFloat = 12

    /// Obrazec, the theme's heading face.
    static func title(size: CGFloat = 32) -> Font {
        CadenceBrand.displayFont(size: size)
    }
}

/// "STEP 02 / 06" over one segment per step; sand marks the steps reached.
struct OnboardingStepHeader: View {
    /// 1-based.
    let step: Int
    let total: Int
    var isOptional = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label)
                .font(OnboardingTheme.title(size: 15))
                .tracking(3)
                .foregroundStyle(OnboardingTheme.sand)
            HStack(spacing: 6) {
                ForEach(1...max(total, 1), id: \.self) { index in
                    Capsule()
                        .fill(index <= step ? OnboardingTheme.sand : OnboardingTheme.track)
                        .frame(height: 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step) of \(total)\(isOptional ? ", optional" : "")")
    }

    private var label: String {
        let base = String(format: "STEP %02d / %02d", step, total)
        return isOptional ? base + "  ·  OPTIONAL" : base
    }
}

/// Step title (Obrazec) and one short line of context. Replaces `SectionHeader` in onboarding.
struct OnboardingTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(OnboardingTheme.title())
                .foregroundStyle(OnboardingTheme.spaceWhite)
                .accessibilityAddTraits(.isHeader)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(OnboardingTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }
}

struct OnboardingCardStyle: ViewModifier {
    var isSelected = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: OnboardingTheme.cornerRadius, style: .continuous)
        return content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(OnboardingTheme.panel)
                if isSelected {
                    shape.fill(OnboardingTheme.sand.opacity(0.10))
                }
            }
            .overlay(
                shape.strokeBorder(
                    isSelected ? OnboardingTheme.sand : OnboardingTheme.hairline,
                    lineWidth: isSelected ? 2 : 1
                )
            )
    }
}

extension View {
    /// Flat charcoal panel; a sand ring marks the selected choice.
    func onboardingCard(isSelected: Bool = false) -> some View {
        modifier(OnboardingCardStyle(isSelected: isSelected))
    }
}

enum OnboardingGlyph {
    case symbol(String)
    /// Short letter code, e.g. "MC" — stands in for service insignia.
    case monogram(String)
}

/// Sand outline tile holding an SF Symbol or a letter code.
struct OnboardingIconTile: View {
    let glyph: OnboardingGlyph

    var body: some View {
        Group {
            switch glyph {
            case .symbol(let name):
                Image(systemName: name)
                    .font(.title3)
            case .monogram(let text):
                Text(text)
                    .font(OnboardingTheme.title(size: 17))
                    .tracking(1)
            }
        }
        .foregroundStyle(OnboardingTheme.sand)
        .frame(width: 44, height: 44)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(OnboardingTheme.sand.opacity(0.55), lineWidth: 1)
        )
        .accessibilityHidden(true)
    }
}

/// One choice in a single-select onboarding list.
struct OnboardingChoiceRow: View {
    let title: String
    var subtitle: String?
    var glyph: OnboardingGlyph?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let glyph {
                    OnboardingIconTile(glyph: glyph)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(OnboardingTheme.spaceWhite)
                    if let subtitle {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(OnboardingTheme.muted)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(OnboardingTheme.charcoal, OnboardingTheme.sand)
                }
            }
            .frame(minHeight: 44)
            .onboardingCard(isSelected: isSelected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Primary CTA in sign-in and onboarding: the app's glowing scarlet capsule
/// (`CadencePrimaryButtonStyle`), pinned to brand scarlet instead of the branch accent.
struct OnboardingPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(OnboardingTheme.title(size: 19))
            .tracking(2)
            .foregroundStyle(OnboardingTheme.spaceWhite)
            .padding(.horizontal, 24)
            .padding(.vertical, 15)
            .background(
                Capsule()
                    .fill(OnboardingTheme.scarlet.opacity(configuration.isPressed ? 0.85 : 1))
            )
            .overlay(
                Capsule()
                    .stroke(OnboardingTheme.scarletStroke.opacity(0.85), lineWidth: 1.5)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .shadow(
                color: OnboardingTheme.scarlet.opacity(0.55),
                radius: configuration.isPressed ? 6 : 12,
                x: 0,
                y: configuration.isPressed ? 1 : 0
            )
            .shadow(
                color: OnboardingTheme.scarlet.opacity(0.25),
                radius: configuration.isPressed ? 4 : 8,
                x: 0,
                y: configuration.isPressed ? 1 : 3
            )
    }
}

/// Secondary onboarding button (Add photo): sand outline capsule.
struct OnboardingSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(OnboardingTheme.sand)
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .overlay(
                Capsule()
                    .strokeBorder(OnboardingTheme.sand.opacity(0.55), lineWidth: 1)
            )
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
