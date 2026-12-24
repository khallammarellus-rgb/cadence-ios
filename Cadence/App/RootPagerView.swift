import SwiftUI
import SwiftData
import UIKit

/// The app's tabs: News, Run, Records, and Organization once the member belongs to one.
/// News, Run and Records share one live map that slides a step as the tab changes.
struct RootPagerView: View {
    @Query(sort: \OrganizationMembership.joinedAt) private var memberships: [OrganizationMembership]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var deepLinks = DeepLinkRouter.shared

    @State private var selection: PagerPage = .landingPage
    @StateObject private var mapWorld = SharedMapWorldController()

    private var visiblePages: [PagerPage] {
        PagerPage.visiblePages(hasOrganization: !memberships.isEmpty)
    }

    var body: some View {
        TabView(selection: $selection) {
            NewsView()
                .tabItem { Label(PagerPage.news.title, systemImage: "newspaper.fill") }
                .tag(PagerPage.news)

            LandingPageView()
                .tabItem { Label(PagerPage.landingPage.title, systemImage: "figure.run") }
                .tag(PagerPage.landingPage)

            PersonalRecordsView()
                .tabItem { Label(PagerPage.personalRecords.title, systemImage: "trophy.fill") }
                .tag(PagerPage.personalRecords)

            if !memberships.isEmpty {
                OrganizationView()
                    .tabItem { Label(PagerPage.organization.title, systemImage: "person.3.fill") }
                    .tag(PagerPage.organization)
            }
        }
        .tint(CadenceTheme.tint)
        // Scrolled content fades out under the status bar instead of overlapping the clock.
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [CadenceLightSkin.mapGround.opacity(0.9), CadenceLightSkin.mapGround.opacity(0)],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 28)
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
        .environmentObject(mapWorld)
        .onAppear {
            mapWorld.advanceForNewSessionIfNeeded(reduceMotion: reduceMotion)
            mapWorld.setPage(selection)
            // Cold launch from a widget: the link was handled before this view existed.
            applyPendingDeepLinkTab()
        }
        .onChange(of: deepLinks.pendingTab) { _, _ in
            applyPendingDeepLinkTab()
        }
        .sheet(item: sharedWorkoutBinding) { pending in
            SharedWorkoutImportSheet(spec: pending.spec) {
                deepLinks.clearPendingSharedWorkout()
            }
        }
        .onChange(of: selection) { _, page in
            mapWorld.setPage(page)
            UIApplication.shared.dismissKeyboard()
        }
        .onReceive(NotificationCenter.default.publisher(for: .siriNavigateToLanding)) { _ in
            selection = .landingPage
        }
        .onChange(of: memberships.count) { _, count in
            if count == 0 && selection == .organization {
                selection = .personalRecords
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .forceOrganizationTab)) { _ in
            selection = .organization
        }
        .onReceive(NotificationCenter.default.publisher(for: .startChallengeFromOrg)) { _ in
            selection = .landingPage
            // The LandingPageView listens and can show the configure sheet
            NotificationCenter.default.post(name: .showSetWorkoutFromChallenge, object: nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: .notificationOpenNews)) { _ in
            selection = .news
        }
        .onReceive(NotificationCenter.default.publisher(for: .notificationOpenRecords)) { _ in
            selection = .personalRecords
        }
        .onReceive(NotificationCenter.default.publisher(for: .notificationOpenOrganization)) { _ in
            if visiblePages.contains(.organization) {
                selection = .organization
            } else {
                selection = .personalRecords
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .notificationOpenFriends)) { _ in
            selection = .personalRecords
        }
        .onReceive(NotificationCenter.default.publisher(for: .deepLinkOpenNews)) { _ in
            selection = .news
        }
        .onReceive(NotificationCenter.default.publisher(for: .deepLinkOpenRecords)) { _ in
            selection = .personalRecords
        }
        .onReceive(NotificationCenter.default.publisher(for: .deepLinkOpenOrganization)) { _ in
            if visiblePages.contains(.organization) {
                selection = .organization
            } else {
                selection = .personalRecords
            }
        }
    }

    /// A shared-workout link parked on the router; swiping the sheet away clears it.
    private var sharedWorkoutBinding: Binding<DeepLinkRouter.PendingSharedWorkout?> {
        Binding(
            get: { deepLinks.pendingSharedWorkout },
            set: { if $0 == nil { deepLinks.clearPendingSharedWorkout() } }
        )
    }

    /// Widget links park their tab on the router (the posts above only reach a mounted pager).
    @MainActor
    private func applyPendingDeepLinkTab() {
        guard let tab = deepLinks.consumePendingTab() else { return }
        switch tab {
        case .news:
            selection = .news
        case .records:
            selection = .personalRecords
        case .organization:
            selection = visiblePages.contains(.organization) ? .organization : .personalRecords
        }
    }
}

extension Notification.Name {
    static let forceOrganizationTab = Notification.Name("forceOrganizationTab")
    static let startChallengeFromOrg = Notification.Name("startChallengeFromOrg")
    static let showSetWorkoutFromChallenge = Notification.Name("showSetWorkoutFromChallenge")
}

#Preview {
    RootPagerView()
        .environmentObject(RunSettings())
        .environmentObject(RunConfigurationStore())
}