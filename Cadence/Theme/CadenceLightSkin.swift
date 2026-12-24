import SwiftUI

/// The Default (CADENCE) skin's light look on the four tabs: Apple's light map in grayscale, pushed to
/// charcoal water and line work, then washed toward space white so the Run button draws the eye.
/// Glass goes charcoal and text that sits on the map goes charcoal. Sheets keep their dark look.
/// Service skins keep the dark map and never reach this file's light branches.
enum CadenceLightSkin {
    /// True while the CADENCE skin ("Default") is on.
    static var isOn: Bool { CadenceTheme.skinBranch == nil }

    /// Space-white layer over the map (0 = crisp line work, 1 = blank white).
    static let mapWash: Double = 0.45

    /// Ground under the map while it loads, and behind the status bar.
    static var mapGround: Color { isOn ? OnboardingTheme.spaceWhite : CadenceTheme.navy }

    /// Text drawn straight on the map: headings, the ticker.
    static var onMapText: Color { isOn ? OnboardingTheme.charcoal : .white }

    /// Quieter text on the map.
    static var onMapSecondaryText: Color { isOn ? OnboardingTheme.charcoal.opacity(0.8) : Color.white.opacity(0.75) }

    /// Subtitle under a page title on the map.
    static var onMapSubtitle: Color { isOn ? OnboardingTheme.charcoal.opacity(0.8) : Color.white.opacity(0.85) }

    /// Menu and info icons on the map.
    static var onMapIcon: Color { isOn ? OnboardingTheme.charcoal.opacity(0.8) : CadenceTheme.mutedText }

    /// Black dim that News and Records lay over the map; the space-white wash replaces it under Default.
    static var feedDim: Color { isOn ? .clear : Color.black.opacity(0.45) }

    /// Section label color: charcoal on the light map (steel blue is too faint there), the skin's metal elsewhere.
    static func labelColor(overMap: Bool) -> Color {
        isOn && overMap ? OnboardingTheme.charcoal : CadenceTheme.gold
    }

    /// Section subtitle color, as `labelColor`.
    static func subtitleColor(overMap: Bool) -> Color {
        isOn && overMap ? OnboardingTheme.charcoal.opacity(0.7) : CadenceTheme.mutedText
    }

    /// Tint for a plain bordered button on the map: charcoal under Default, the skin's tint otherwise.
    static var onMapTint: Color { isOn ? OnboardingTheme.charcoal : CadenceTheme.tint }

    /// Opaque base under translucent banners and rows, so the light map doesn't show through them.
    static var panelBase: Color { isOn ? OnboardingTheme.charcoal : .clear }

    /// The loading screen's rank color. Default keeps its original sand there; steel blue is for the tabs.
    static var splashRank: Color { isOn ? OnboardingTheme.sand : CadenceTheme.tint }

    /// The place name in the map's corner.
    static var placeLabel: Color { isOn ? OnboardingTheme.charcoal.opacity(0.3) : Color.white.opacity(0.18) }

    /// The window's appearance. Light under Default while the tabs show turns the status bar black
    /// over the light map; views keep `content`, the App Settings theme, through the environment.
    /// The splash, onboarding and sign-in stay on `content`, since they are dark.
    static func windowScheme(content: ColorScheme, tabsShowing: Bool) -> ColorScheme {
        isOn && tabsShowing ? .light : content
    }

    /// Glass for chips and round buttons: charcoal under Default so it reads on the light map.
    @available(iOS 26.0, *)
    static var glass: Glass {
        isOn ? .regular.tint(OnboardingTheme.charcoal.opacity(0.75)).interactive() : .regular.interactive()
    }
}

/// Keeps a dark full-screen view (active run, run analysis, route planner) on the App Settings
/// theme, so its status bar stays white while the window is light under Default.
private struct CadenceFullScreenScheme: ViewModifier {
    @AppStorage("appAppearanceRaw") private var appearanceRaw = AppAppearance.dark.rawValue

    func body(content: Content) -> some View {
        content.preferredColorScheme(AppAppearance(rawValue: appearanceRaw) == .light ? .light : .dark)
    }
}

extension EnvironmentValues {
    /// True for content laid straight on the shared map (Records' sections), so headers can go charcoal.
    @Entry var cadenceOverMap = false
}

extension View {
    /// Apply to the root of a full-screen cover's content.
    func cadenceFullScreenScheme() -> some View {
        modifier(CadenceFullScreenScheme())
    }

    /// System controls (segmented pickers, search fields) on the light map draw in light appearance.
    @ViewBuilder
    func cadenceOverMapChrome(_ active: Bool = true) -> some View {
        if CadenceLightSkin.isOn && active {
            environment(\.colorScheme, .light)
        } else {
            self
        }
    }

    /// The shared background map: light, gray and washed-ready under Default; dark otherwise.
    @ViewBuilder
    func cadenceSkinMap() -> some View {
        if CadenceLightSkin.isOn {
            colorScheme(.light)
                .saturation(0)
                .brightness(-0.36)
                .contrast(6)
                .brightness(0.1)
                .colorMultiply(OnboardingTheme.spaceWhite)
        } else {
            colorScheme(.dark)
        }
    }
}

/// A tab's background that has no map under service skins: the washed map under Default,
/// the dark gradient and vignette otherwise.
struct CadenceTabBackground: View {
    let page: PagerPage

    var body: some View {
        if CadenceLightSkin.isOn {
            SharedMapBackgroundView(page: page)
        } else {
            ZStack {
                CadenceTheme.backgroundGradient
                CadenceTheme.subtleVignette(width: 400, opacity: 0.3)
            }
        }
    }
}

/// Fill behind `CadenceSecondaryButtonStyle`: frosted glass, darkened to charcoal under Default
/// so white labels still read where the button sits on the light map.
struct CadenceSecondaryCapsule: View {
    var body: some View {
        ZStack {
            Capsule().fill(.ultraThinMaterial)
            if CadenceLightSkin.isOn {
                Capsule().fill(OnboardingTheme.charcoal.opacity(0.75))
            }
        }
    }
}

/// The ⋯ menu icon beside a section header on the map.
struct OnMapMenuIcon: View {
    var body: some View {
        Image(systemName: "ellipsis.circle")
            .font(.body)
            .foregroundStyle(CadenceLightSkin.onMapIcon)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}

/// The layer over the shared map: a space-white wash under Default; the dark fade and vignette otherwise.
struct CadenceMapScrim: View {
    let width: CGFloat

    var body: some View {
        if CadenceLightSkin.isOn {
            OnboardingTheme.spaceWhite.opacity(CadenceLightSkin.mapWash)
        } else {
            ZStack {
                LinearGradient(
                    colors: [
                        Color.black.opacity(0.45),
                        Color.black.opacity(0.15),
                        Color.black.opacity(0.55)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                CadenceTheme.subtleVignette(width: min(width, 500), opacity: 0.38)
            }
        }
    }
}
