import AuthenticationServices
import SwiftUI
import SwiftData
import OSLog

@main
struct CadenceApp: App {
    @UIApplicationDelegateAdaptor(CadenceAppDelegate.self) private var appDelegate

    private static let log = Logger(subsystem: "com.cadence.app", category: "App")

    /// Local-only SwiftData. We use **manual** CloudKit (`CloudKitCommunityBackend`) for community
    /// summaries — not SwiftData↔CloudKit sync. With the iCloud capability present, the default
    /// `ModelConfiguration` uses `cloudKitDatabase: .automatic`, which requires every attribute
    /// optional/defaulted and was crashing the store load → empty profiles → stuck “Restoring…”.
    private static let sharedModelContainer: ModelContainer = {
        let schema = Schema([
            UserProfile.self,
            RunSession.self,
            FitnessTestLog.self,
            UserGoal.self,
            SavedWorkout.self,
            PlannedRoute.self,
            Organization.self,
            OrganizationMembership.self,
            OrganizationBulletin.self,
            OrganizationChallenge.self,
            OrganizationActivityEvent.self
        ])
        let configuration = ModelConfiguration(
            "CadenceLocal",
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .none
        )
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // Last resort: in-memory so the UI can still sign in / onboard instead of a white crash.
            CadenceApp.log.error("persistent ModelContainer failed (\(String(describing: error), privacy: .public)). Falling back to in-memory.")
            let memory = ModelConfiguration(
                "CadenceMemory",
                schema: schema,
                isStoredInMemoryOnly: true,
                cloudKitDatabase: .none
            )
            do {
                return try ModelContainer(for: schema, configurations: [memory])
            } catch {
                fatalError("CadenceApp: could not create ModelContainer: \(error)")
            }
        }
    }()

    var body: some Scene {
        WindowGroup {
            RootView()
                .onAppear { CadenceBrand.configureNavigationChrome() }
        }
        .modelContainer(Self.sharedModelContainer)
        // News alerts + Home Screen widget while closed. Scheduled on backgrounding; each run
        // queues the next.
        .backgroundTask(.appRefresh(NewsBackgroundRefresh.taskIdentifier)) {
            // Unit widget: org activity members logged while the app was closed. Runs alongside
            // the news pass so a slow scrape can't use up the ~30s budget before it starts.
            async let news: Void = NewsBackgroundRefresh.run()
            await Self.syncOrganizationActivityInBackground()
            await news
        }
    }

    /// The background task closure is not main-actor isolated, but `mainContext` is.
    @MainActor
    private static func syncOrganizationActivityInBackground() async {
        await OrganizationRepository.shared.syncCloudActivity(into: sharedModelContainer.mainContext)
    }
}

/// Lifetime owner for `RunTracker` that never publishes, so holding it doesn't subscribe a view to the tracker.
@MainActor
private final class RunTrackerOwner: ObservableObject {
    let tracker = RunTracker()
}

struct RootView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Query private var profiles: [UserProfile]
    @Query(RunSession.summariesNewestFirst) private var sessions: [RunSession]
    @StateObject private var runSettings = RunSettings()
    @StateObject private var runConfiguration = RunConfigurationStore()
    /// Owns the tracker without observing it: tracker changes (pause, laps, status) must not re-run this
    /// body and the four pager pages under it. The run cover follows `isRunActive` instead.
    @StateObject private var runTrackerOwner = RunTrackerOwner()
    private var runTracker: RunTracker { runTrackerOwner.tracker }
    @State private var isRunActive = false
    @ObservedObject private var notificationService = NotificationService.shared
    @ObservedObject private var deepLinks = DeepLinkRouter.shared
    @ObservedObject private var authManager = AuthSessionManager.shared
    @ObservedObject private var workoutStartCoordinator = WorkoutStartCoordinator.shared
    @State private var showLaunchScreen = true
    @State private var showDeepLinkAlert = false
    /// When true, show full questionnaire + account create (new users).
    @State private var forceOnboarding = false
    /// Restoring local profile after reinstall / sign-in (authenticated, no SwiftData profile).
    @State private var isRestoringProfile = false
    @State private var restoreError: String?
    /// Bumps when the service branch or the skin changes so theme-dependent views re-render.
    @State private var serviceBranchRevision = 0
    /// After the first permission prompts: iCloud is signed out or restricted on this iPhone.
    @State private var showICloudNotice = false

    var body: some View {
        Group {
            if showLaunchScreen {
                LaunchScreenView {
                    withAnimation(.easeOut(duration: 0.35)) {
                        showLaunchScreen = false
                    }
                }
            } else if forceOnboarding {
                // Create Account path: full questionnaire then account.
                OnboardingFlowView(onFinished: {
                    forceOnboarding = false
                })
            } else if profiles.isEmpty {
                // No local profile: sign-in first for returning users (account page first).
                // Authenticated session without local row → restore shell.
                if isRestoringProfile {
                    restoringProfileView
                } else if authManager.isAuthenticated {
                    restoringProfileView
                        .task { await restoreLocalProfile() }
                } else {
                    SignInGateView()
                }
            } else if !authManager.isAuthenticated {
                // Local profile exists but session expired / signed out.
                SignInGateView()
            } else {
                RootPagerView()
                    // Right after onboarding / sign-in: every permission a run needs, one after another
                    // (later launches: HealthKit's per-session check only).
                    .task {
                        if await StartupPermissions.requestIfNeeded() { showICloudNotice = true }
                    }
                    .task {
                        // Sprint 5: drain failed run-summary uploads when signed in.
                        await OfflineUploadQueue.shared.drain()
                        notificationService.ensureRemoteRegistrationIfAuthorized()
                        // History backup: add anything in iCloud this iPhone doesn't have (silent).
                        await CadenceBackupService.shared.restoreOnLaunch(context: modelContext)
                    }
                    .onChange(of: authManager.isAuthenticated) { _, signedIn in
                        if signedIn {
                            Task {
                                await OfflineUploadQueue.shared.drain()
                                notificationService.ensureRemoteRegistrationIfAuthorized()
                                await NotificationInboxStore.shared.refresh()
                            }
                        }
                    }
                    // Active workout is global — user cannot leave this screen until the run ends.
                    .fullScreenCover(isPresented: Binding(
                        get: { isRunActive },
                        set: { newValue in
                            // Only allow dismiss when the tracker is no longer active.
                            if newValue == false && runTracker.isActive {
                                return
                            }
                        }
                    )) {
                        ActiveRunView(tracker: runTracker) {
                            // Dismiss is driven by isActive → false after endRun().
                        }
                        .environmentObject(runSettings)
                        .environmentObject(runConfiguration)
                        .interactiveDismissDisabled(true)
                        .cadenceFullScreenScheme()
                    }
            }
        }
        // Global countdown overlay (wall-clock; survives lock + pager page changes).
        .overlay {
            if workoutStartCoordinator.isCountingDown {
                WorkoutCountdownOverlay(value: workoutStartCoordinator.countdownValue)
                    .transition(.opacity)
                    .zIndex(200)
            }
        }
        // Views follow the App Settings theme; the window goes light under Default for a black status bar.
        .environment(\.colorScheme, appContentScheme)
        .preferredColorScheme(CadenceLightSkin.windowScheme(content: appContentScheme, tabsShowing: showsTabs))
        .environmentObject(runSettings)
        .environmentObject(runConfiguration)
        .environmentObject(runTracker)
        .onReceive(runTracker.$isActive.removeDuplicates()) { isRunActive = $0 }
        .id(serviceBranchRevision)
        // Hard failsafe: never stay on splash forever if typing task is cancelled by a remount.
        .task(id: showLaunchScreen) {
            guard showLaunchScreen else { return }
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if showLaunchScreen {
                #if DEBUG
                print("CadenceApp: launch failsafe — forcing splash dismiss after 12s")
                #endif
                withAnimation(.easeOut(duration: 0.25)) {
                    showLaunchScreen = false
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in handleScenePhase(phase) }
        .onReceive(
            NotificationCenter.default.publisher(for: ASAuthorizationAppleIDProvider.credentialRevokedNotification)
                .receive(on: DispatchQueue.main)
        ) { _ in checkAppleAccess() }
        .onReceive(NotificationCenter.default.publisher(for: WidgetSnapshotPublisher.skinDidChange)) { _ in
            // Home Screen widget wears the CADENCE skin or the service's colors, like the app.
            WidgetSnapshotPublisher.publishAppearance()
        }
        .onReceive(NotificationCenter.default.publisher(for: .serviceBranchDidChange)) { _ in
            // Home Screen widget follows the skin (palette + "My service" shelves).
            WidgetSnapshotPublisher.publishAppearance()
            remountForNewTheme()
        }
        .onReceive(NotificationCenter.default.publisher(for: .cadenceSkinDidChange)) { _ in
            remountForNewTheme()
        }
        // Civilians default to the CADENCE skin until they choose one in Settings.
        .onChange(of: activeProfileUserType) { _, userType in
            if let userType { CadenceSkinStore.syncUserType(userType) }
        }
        .onAppear { prepareOnAppear() }
        .onChange(of: runSettings.gpsEnabled) { _, _ in
            runConfiguration.syncGPSSetting(from: runSettings)
        }
        .onOpenURL { url in
            if deepLinks.handle(url) {
                Task {
                    await deepLinks.processPendingIfPossible()
                    if deepLinks.lastMessage != nil {
                        showDeepLinkAlert = true
                    }
                }
            }
        }
        .onChange(of: deepLinks.lastMessage) { _, msg in
            if msg != nil { showDeepLinkAlert = true }
        }
        .alert("Community", isPresented: $showDeepLinkAlert) {
            Button("OK") {
                deepLinks.clearMessage()
            }
        } message: {
            Text(deepLinks.lastMessage ?? "")
        }
        .alert("iCloud Is Off", isPresented: $showICloudNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Sign in to iCloud in Settings to back up your runs and see friends.")
        }
        .onChange(of: authManager.isAuthenticated) { _, signedIn in
            // After reinstall + sign-in, Keychain session is live but SwiftData profile is gone.
            if signedIn, profiles.isEmpty, !forceOnboarding {
                Task { await restoreLocalProfile() }
            }
        }
    }

    private var activeProfileUserType: UserType? {
        (profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first)?.userType
    }

    /// True when the four tabs are on screen (mirrors the `body` branches that reach `RootPagerView`).
    private var showsTabs: Bool {
        !showLaunchScreen && !forceOnboarding && !profiles.isEmpty && authManager.isAuthenticated
    }

    /// The App Settings theme, which views draw in.
    private var appContentScheme: ColorScheme {
        runSettings.appAppearance == .dark ? .dark : .light
    }

    /// Signs out when the user has removed Cadence from their Apple Account. Never during a run, which
    /// signing out would take off screen; the next return to the app checks again.
    private func checkAppleAccess() {
        guard !runTracker.isActive else { return }
        Task { await authManager.signOutIfAppleAccessRevoked() }
    }

    /// Backgrounding publishes the widget and writes the backup; coming back re-syncs what may have
    /// changed while away.
    private func handleScenePhase(_ phase: ScenePhase) {
        // Lock freezes main-runloop timers; unlock re-syncs wall-clock countdown and starts if due.
        if phase == .background {
            NewsBackgroundRefresh.schedule()
            // Catch-all so the Home Screen widget is current whenever the user leaves the app
            // (unit setting, deleted runs, effort edits, org changes). News publishes on refresh.
            if !profiles.isEmpty {
                WidgetSnapshotPublisher.publishAll(newsItems: [], sessions: sessions, context: modelContext)
                // Sealed history backup (runs, exertion, fitness tests) in private iCloud.
                let context = modelContext
                let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "CadenceHistoryBackup")
                Task {
                    await CadenceBackupService.shared.writeBackup(context: context)
                    UIApplication.shared.endBackgroundTask(backgroundTask)
                }
            }
        }
        if phase == .active {
            workoutStartCoordinator.reconcileCountdown()
            checkAppleAccess()
            // Warm resume never re-runs onAppear/.task — pick up news posted while away
            // (throttled; the ledger makes this safe to race the launch refresh).
            if !profiles.isEmpty {
                Task { await NewsFeedStore.shared.refreshIfNeeded() }
                // Org activity for the Organization tab and Unit widget (throttled). Only this
                // pull — a full `syncAll` would reset the friends leaderboard to "week" and
                // re-save every run summary to CloudKit before getting to it.
                if authManager.isAuthenticated {
                    Task { await OrganizationRepository.shared.syncCloudActivity(into: modelContext) }
                }
            }
            // If a run is active but Live Activity died (system dismiss), recover once.
            // Does not change widget styling — only re-requests ActivityKit.
            if runTracker.isActive {
                Task { @MainActor in
                    if !RunLiveActivityManager.shared.hasActiveActivity,
                       !RunLiveActivityManager.shared.isStarting {
                        #if DEBUG
                        print("CadenceApp: run active without Live Activity — recovery start")
                        #endif
                        await RunLiveActivityManager.shared.startAsync(
                            runModeName: runTracker.workoutDisplayTitle,
                            runModeRaw: runTracker.activeConfiguration.mode.rawValue
                        )
                        runTracker.pushLiveActivity(force: true)
                    }
                }
            }
        }
    }

    /// First appearance: theme, run engine and community backend, then the slower launch work.
    private func prepareOnAppear() {
        // Sync branch from profile only when it differs (setter also no-ops on same value).
        if let profile = profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first,
           profile.serviceBranch != ServiceBranchStore.current {
            ServiceBranchStore.current = profile.serviceBranch
        }
        if let userType = activeProfileUserType {
            CadenceSkinStore.syncUserType(userType)
        }
        EmergencyDialer.registerObserverIfNeeded()
        runConfiguration.syncGPSSetting(from: runSettings)
        runTracker.configure(context: modelContext, settings: runSettings)
        // CloudKit availability for community (private profile + summaries).
        Task { await CommunityBackendProvider.prepare() }
        RunActionCoordinator.shared.register(
            tracker: runTracker,
            settings: runSettings,
            configurationStore: runConfiguration
        )
        _ = AppImageStore.ensureDirectoryExists()
        // Queue a news refresh window now too, not only on backgrounding.
        NewsBackgroundRefresh.schedule()
        Task { @MainActor in await runLaunchTasks() }
    }

    /// Notifications, deep links, community sync and the Home Screen widget, in launch order.
    @MainActor
    private func runLaunchTasks() async {
        // Orphan Live Activity cleanup — race-safe with a run that starts during launch.
        if !runTracker.isActive {
            await RunLiveActivityManager.shared.endAllOrphanedActivities(
                statusLabel: "Ended",
                runIsActive: runTracker.isActive
            )
        }

        await notificationService.refreshAuthorizationStatus()
        if let me = profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first {
            NotificationPreferences.shared.syncFromLegacyProfile(me)
        }
        await notificationService.rescheduleRecurringNotifications(sessions: sessions)
        await notificationService.logPendingRecapRequests()
        await notificationService.evaluateCheckIn(sessions: sessions)
        let feedService = MediaFeedService(
            userType: profiles.first?.userType ?? .civilian,
            isAdult: profiles.first?.isAdult ?? true
        )
        let media = feedService.allCoachingItems(filters: [], library: MediaLibraryStore.shared)
            + feedService.allPodcastItems(filters: [])
        notificationService.seedMediaCatalogIfNeeded(media)
        await notificationService.notifyNewMedia(items: media)
        notificationService.ensureRemoteRegistrationIfAuthorized()
        await deepLinks.processPendingIfPossible()
        if deepLinks.lastMessage != nil {
            showDeepLinkAlert = true
        }
        if !profiles.isEmpty {
            let me = profiles.first(where: { !$0.isDemoPersona }) ?? profiles.first
            DemoModeSeeder.seedIfNeeded(context: modelContext, profile: me)
            await CommunitySyncCoordinator.shared.syncAll(modelContext: modelContext)
            await NotificationInboxStore.shared.refresh()
            // Home Screen widget cache (last pull survives offline).
            await NewsFeedStore.shared.refreshIfNeeded()
            WidgetSnapshotPublisher.publishAll(
                newsItems: NewsFeedStore.shared.items,
                sessions: sessions,
                context: modelContext
            )
        }
        // HealthKit's per-session check runs with the startup permissions (RootPagerView).
    }

    /// Re-renders theme-dependent views after a branch or skin change.
    private func remountForNewTheme() {
        // Remounting via `.id` while the splash is up cancels LaunchScreenView's typing task
        // (stuck splash / black flashes) — especially noticeable on non-USMC skins after rebuild.
        guard !showLaunchScreen else { return }
        // Onboarding previews skins live; remounting would throw away the in-progress draft.
        guard !forceOnboarding, !profiles.isEmpty else { return }
        serviceBranchRevision &+= 1
    }

    private var restoringProfileView: some View {
        ZStack {
            CadenceTheme.backgroundGradient.ignoresSafeArea()
            VStack(spacing: 16) {
                if restoreError == nil {
                    ProgressView()
                        .tint(CadenceTheme.gold)
                }
                Text(restoreError == nil ? "Restoring your profile…" : "Couldn’t restore profile")
                    .font(.headline)
                    .foregroundStyle(CadenceTheme.primaryText)
                if let restoreError {
                    Text(restoreError)
                        .font(.caption)
                        .foregroundStyle(CadenceTheme.danger)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
                Button("Try again") {
                    Task { await restoreLocalProfile() }
                }
                .buttonStyle(CadencePrimaryButtonStyle())
                Button("Create new profile") {
                    forceOnboarding = true
                    restoreError = nil
                    isRestoringProfile = false
                }
                .buttonStyle(CadenceSecondaryButtonStyle())
                Button("Sign out") {
                    authManager.signOut()
                    restoreError = nil
                    isRestoringProfile = false
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(CadenceTheme.mutedText)
            }
        }
    }

    private func restoreLocalProfile() async {
        guard !isRestoringProfile else { return }
        #if targetEnvironment(simulator)
        // Add -CadenceSimulatorOnboarding to fall through to the normal new-user onboarding.
        if ProcessInfo.processInfo.arguments.contains("-CadenceSimulatorSession"),
           !ProcessInfo.processInfo.arguments.contains("-CadenceSimulatorOnboarding") {
            modelContext.insert(UserProfile(
                name: "Sim Reviewer",
                username: "simreviewer",
                birthYear: 1995,
                heightCm: 178,
                weightKg: 77,
                gender: .male,
                userType: .marine,
                linkedSignInProvider: .apple
            ))
            try? modelContext.save()
            return
        }
        #endif
        isRestoringProfile = true
        restoreError = nil
        let ok = await LocalProfileRestorer.restoreIfNeeded(modelContext: modelContext)
        // Re-fetch: save may have failed silently if the store was broken.
        let count = (try? modelContext.fetch(FetchDescriptor<UserProfile>()))?.count ?? 0
        if ok, count > 0 {
            isRestoringProfile = false
            return
        }

        // No prior Cadence account for this Apple ID → full onboarding (do not invent a fake profile).
        let hasPriorHint = UserDefaults.standard.bool(forKey: LocalProfileRestorer.completedOnboardingKey)
            || !(UserDefaults.standard.string(forKey: "lastCommunityUsername") ?? "").isEmpty
        if !hasPriorHint {
            forceOnboarding = true
            isRestoringProfile = false
            restoreError = nil
            return
        }

        restoreError = "Local data store could not save a profile. Create a new profile, or sign out and try again. (If this followed an iCloud update: community uses manual CloudKit, not full SwiftData sync.)"
        isRestoringProfile = false
    }
}
