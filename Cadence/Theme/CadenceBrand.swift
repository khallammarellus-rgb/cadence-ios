import SwiftUI
import UIKit

/// User-facing product brand (display name Cadence; technical targets may still say Cadence).
///
/// Typography:
/// - **System (SF)** — default body, labels, buttons, menus, dialogs.
/// - **Obrazec 2.0** — page titles / section headings only (large, readable).
/// - **Ops monospaced** — rare: saved workout plans, org bulletins, org challenges.
enum CadenceBrand {
    static let displayName = "Cadence"
    static let logoImageName = "CadenceLogo"
    /// The same logo without its concrete, for the loading screen on any skin's colors.
    static let logoCutoutImageName = "CadenceLogoCutout"
    /// The logo's "C" alone, for spots too small to read the letters.
    static let markImageName = "CadenceMark"
    /// Product Space White #F8FBF2 (not Space Force silver).
    static let spaceWhite = Color(cadenceHex: "F8FBF2")
    static let spacedWordmark = "C A D E N C E" // U+2006 six-per-em

    private static let obrazecFontNames = [
        "Obrazec2.0-Bold",
        "Obrazec 2.0",
        "Obrazec2.0",
        "Obrazec-2.0"
    ]

    static var obrazecPostScriptName: String? {
        obrazecFontNames.first { UIFont(name: $0, size: 12) != nil }
    }

    // MARK: - Titles only (Obrazec)

    /// Page / screen title (Personal Records, Profile, Runner Analysis, …).
    static func pageTitle(size: CGFloat = 28) -> Font {
        if let name = obrazecPostScriptName {
            return Font.custom(name, size: size, relativeTo: .largeTitle)
        }
        return Font.system(.largeTitle, design: .default).weight(.bold).width(.condensed)
    }

    /// Section heading under a page (Friends, Challenges, …).
    static func sectionTitle(size: CGFloat = 20) -> Font {
        if let name = obrazecPostScriptName {
            return Font.custom(name, size: size, relativeTo: .title2)
        }
        return Font.system(.title2, design: .default).weight(.semibold).width(.condensed)
    }

    /// Fixed-size theme face for brand wordmarks.
    static func displayFont(size: CGFloat, weight: Font.Weight = .bold) -> Font {
        if let name = obrazecPostScriptName {
            return Font.custom(name, size: size, relativeTo: .title)
        }
        return Font.system(size: size, weight: weight, design: .default).width(.condensed)
    }

    // MARK: - Ops (monospaced) — saved workouts, bulletins, challenges only

    static func ops(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        Font.system(style, design: .monospaced).weight(weight)
    }

    static func ops(size: CGFloat, weight: Font.Weight = .regular) -> Font {
        Font.system(size: size, weight: weight, design: .monospaced)
    }

    // MARK: - Navigation bar (UIKit titles)

    /// Call once at launch so NavigationStack titles use Obrazec.
    static func configureNavigationChrome() {
        guard let ps = obrazecPostScriptName else { return }
        let large = UIFont(name: ps, size: 28) ?? .boldSystemFont(ofSize: 28)
        let inline = UIFont(name: ps, size: 17) ?? .boldSystemFont(ofSize: 17)
        let appearance = UINavigationBarAppearance()
        appearance.configureWithTransparentBackground()
        appearance.largeTitleTextAttributes = [
            .font: large,
            .foregroundColor: UIColor.white
        ]
        appearance.titleTextAttributes = [
            .font: inline,
            .foregroundColor: UIColor.white
        ]
        UINavigationBar.appearance().standardAppearance = appearance
        UINavigationBar.appearance().scrollEdgeAppearance = appearance
        UINavigationBar.appearance().compactAppearance = appearance
    }

    // MARK: - Brand views

    static var wordmarkText: some View {
        Text(spacedWordmark)
            .font(displayFont(size: 13, weight: .semibold))
            .tracking(3)
            .foregroundStyle(spaceWhite.opacity(0.28))
            .textCase(.uppercase)
            .accessibilityLabel(displayName)
    }

    static var titleWordmark: some View {
        Text(displayName)
            .font(displayFont(size: 34, weight: .bold))
            .foregroundStyle(spaceWhite)
    }
}

extension Font {
    /// Page title — Obrazec large title.
    static var cadencePageTitle: Font { CadenceBrand.pageTitle() }
    /// Section heading — Obrazec.
    static var cadenceSectionTitle: Font { CadenceBrand.sectionTitle() }
    /// Ops monospaced — saved workouts / bulletins / challenges only.
    static func cadenceOps(_ style: Font.TextStyle = .body, weight: Font.Weight = .regular) -> Font {
        CadenceBrand.ops(style, weight: weight)
    }
}
