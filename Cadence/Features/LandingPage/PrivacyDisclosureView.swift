import SwiftUI

/// In-app privacy short form (Apple Guideline 5.1.1 — easily accessible).
enum CadencePrivacyDisclosure {
    /// Set when a public URL exists for App Store Connect.
    static let publicPolicyURL: URL? = nil

    static let draftBanner = "DRAFT FOR COUNSEL REVIEW."

    static let shortFormBody = """
    Cadence is a personal iOS prototype by Kurt Ebert (kurt.ebert@icloud.com). Cadence is not an official Department of War (DoW) or Department of Defense (DoD) product. This short form is for the phone. The long-form drafts in the Cadence docs folder are controlling.

    WHAT STAYS ON THIS IPHONE
    • GPS routes and workout maps (unless the user connects Strava and turns on Include GPS route)
    • HealthKit samples (heart rate and similar), if the user allows Health
    • Full run details, goals, saved workouts, local organizations

    WHAT CAN LEAVE THE DEVICE (USER ICLOUD)
    If iCloud sync is on: a profile card (name, username, self-reported branch) and run summaries (distance, time, pace, optional Exertion Ratings) in CloudKit container iCloud.com.semperrun.app. No GPS maps. That is the user's iCloud quota.

    Friends and organizations are live: accepted friends see run summaries, and organization members see each other's run activity (name, distance, duration, type and time), never routes. Friend cards and invite records (name, username, user type, invite code) sit in Cadence's public CloudKit database so invites can connect people.

    Strava is optional. If the user connects it, finished runs go to the user's Strava account. The GPS route goes only if the user turns on Include GPS route (off by default). Cadence does not keep a copy of the user's runs. Any third-party service the user links to Cadence, such as Strava, may record and keep the Cadence data it receives, under that service's own terms and privacy policy.

    A sealed history backup also goes to Cadence's private iCloud storage whenever this iPhone is signed in to iCloud: run dates, distance, time, pace, weather, exertion logs (ratings, scores, check-in answers, peak heart rate), workouts and their results, and fitness test results, so a reinstall or a new iPhone restores them. No GPS maps and no other Health data (heart-rate samples, VO₂ max, body mass, energy).

    HARDLINE
    • No selling personal data or HealthKit data
    • No advertising or analytics SDKs
    • No public activity heatmaps
    • No collection of SSN, DoD ID, CAC, duty station, UIC, or CUI/classified content

    PERMISSIONS
    Location, Health, Motion, Music, Calendar, and notifications are optional. Revoke in iOS Settings.

    DELETE VS SIGN OUT
    Sign Out ends the Apple session. Local workouts remain. Delete Account Forever wipes local Cadence data, CloudKit profile/summaries, friend and invite records, organizations the user owns (for every member), the Strava sign-in and the history backup. Sign Out keeps both the runs and the backup. If iCloud can’t be reached, Cadence says so and offers a retry. Removing Cadence from the Apple Account is a separate step in Apple’s settings; Cadence links to it after deletion. Workouts already written to Apple Health remain until the user deletes them there.

    HEALTH
    The Exertion model is an educational heuristic. Share heat alerts with my organizers is off by default. When on, each logged run's heat level goes to the user's organizers, encrypted so only they can read it; never what went into it (factors, check-in answers, ratings, heart rate or other Health data). Turning it off deletes what was shared.

    Author treats Cadence as a possible personal-health-record vendor under 16 C.F.R. Part 318. If that rule requires notice, affected users and the FTC will be notified.

    DEPARTMENT OF WAR / DEPARTMENT OF DEFENSE PERSONNEL
    • Cadence is a commercial personal prototype. No Privacy Act SORN (5 U.S.C. § 552a). No ATO. No CUI or DoDIN approval.
    • Command geolocation / OPSEC rules apply, including the August 2018 DoD geolocation memo in operational areas. GPS polylines stay on this iPhone unless the user sends them to Strava. Location Services remain an iOS permission.
    • Self-reported branch is a theme.
    • Do not put non-public DoD information, CUI, or sensitive unit identifiers into names, orgs, or CSV exports.
    • PIA, SORN, PAS, ATO, and GovCloud are documented for concern and earmarked for review.

    STATE LAW
    Florida's Digital Bill of Rights and other state statutes are documented for concern and earmarked for review.

    CONTACT
    kurt.ebert@icloud.com
    """
}

struct PrivacyDisclosureView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(CadencePrivacyDisclosure.draftBanner)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CadenceTheme.gold)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Privacy")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(CadenceTheme.primaryText)

                Text("Effective (draft): 26 August 2026")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)

                Text(CadencePrivacyDisclosure.shortFormBody)
                    .font(.body)
                    .foregroundStyle(CadenceTheme.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                if let url = CadencePrivacyDisclosure.publicPolicyURL {
                    Link("Open full privacy policy", destination: url)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(CadenceTheme.gold)
                } else {
                    Text("The full long-form drafts are in the Cadence repository (PRIVACY-POLICY.md and PRIVACY-POLICY-DOW.md) until a public URL is hosted for App Store Connect.")
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.mutedText)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
        .navigationTitle("Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}
