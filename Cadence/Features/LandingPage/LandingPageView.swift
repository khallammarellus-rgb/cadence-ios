import SwiftData
import SwiftUI

struct LandingPageView: View {
    @EnvironmentObject private var runSettings: RunSettings
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @EnvironmentObject private var runTracker: RunTracker
    @Query private var profiles: [UserProfile]
    @ObservedObject private var workoutStartCoordinator = WorkoutStartCoordinator.shared
    @ObservedObject private var inbox = NotificationInboxStore.shared

    @StateObject private var tickerService = TickerDataService()
    @State private var showSettings = false
    @State private var showProfile = false
    @State private var showInbox = false
    @State private var showKudos = false
    @State private var showRunAnalysis = false
    @State private var showConfigureRun = false // "Set Workout" sheet
    @State private var showPodcastPicker = false
    @State private var showCoachedPicker = false
    @State private var showEffortRating = false
    /// Config used for the next start (Quick Run or last configured).
    @State private var pendingStartConfig: RunConfiguration?
    /// Weather when the current run started: the Exertion log keeps a pre-run heat reading
    /// (tracked, not shown). Replaced once by the first fresh reading after the start.
    @State private var runStartWeather: ExertionWeather?
    @State private var runStartedAt: Date?

    private var isMarineProfile: Bool {
        profiles.first?.userType == .marine
    }

    /// The workout and audio chips over the music plate.
    private var bottomPanel: some View {
        VStack(spacing: LandingPageLayout.sectionSpacing) {
            chipRow
            AppleMusicWidget()
        }
    }

    @ViewBuilder
    private var chipRow: some View {
        if #available(iOS 26.0, *) {
            // Neighbouring glass chips blend instead of stacking two separate panes.
            GlassEffectContainer(spacing: LandingPageLayout.sectionSpacing) { chips }
        } else {
            chips
        }
    }

    private var chips: some View {
        HStack(spacing: LandingPageLayout.sectionSpacing) {
            RunPlannerSection(showConfigureRun: $showConfigureRun)

            WorkoutMediaWidget(
                showPodcastPicker: $showPodcastPicker,
                showCoachedPicker: $showCoachedPicker
            )
        }
    }

    var body: some View {
        GeometryReader { geometry in
            // The tab bar sits outside this page's safe area.
            let bottomClearance: CGFloat = 12
            let runCenterY = geometry.size.height / 3

            ZStack {
                SharedMapBackgroundView(page: .landingPage)
                    .ignoresSafeArea()

                VStack(spacing: 0) {
                    Spacer(minLength: 0)

                    bottomPanel
                        .padding(.horizontal)
                        .padding(.bottom, bottomClearance)
                }

                BeginButtonView {
                    beginQuickRun()
                }
                .position(x: geometry.size.width / 2, y: runCenterY)

                VStack(spacing: 0) {
                    NewsTickerView(service: tickerService)
                        .padding(.top, 4)

                    HStack {
                        // Profile control; small bell badge only when opted-in inbox has unread.
                        Button {
                            if inbox.optedInUnreadCount > 0 {
                                showInbox = true
                            } else {
                                showProfile = true
                            }
                        } label: {
                            ZStack(alignment: .topTrailing) {
                                // Same glass circle as `CadenceIconButton` (Settings, opposite).
                                Image(systemName: "person")
                                    .font(.system(size: 17, weight: .regular))
                                    .foregroundStyle(.white)
                                    .frame(width: CadenceTheme.iconButtonSize, height: CadenceTheme.iconButtonSize)
                                    .cadenceGlass(in: Circle())

                                if inbox.optedInUnreadCount > 0 {
                                    Image(systemName: "bell.fill")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(CadenceTheme.onBadgeText)
                                        .frame(width: 16, height: 16)
                                        .background(CadenceTheme.badgeFill, in: Circle())
                                        .overlay(
                                            Circle().stroke(
                                                CadenceTheme.charcoal.opacity(0.45),
                                                lineWidth: 0.5
                                            )
                                        )
                                        .offset(x: 2, y: -2)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(
                            inbox.optedInUnreadCount > 0
                                ? "Profile, \(inbox.optedInUnreadCount) unread — opens inbox"
                                : "Profile"
                        )

                        Spacer()

                        SettingsIconButton {
                            showSettings = true
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.top, 6)
                    .padding(.bottom, 4)

                    Spacer()
                }
                .zIndex(20)
                .allowsHitTesting(true)
            }
        }
        .sheet(isPresented: $showSettings) {
            RunSettingsSheet()
        }
        .sheet(isPresented: $showProfile) {
            ProfileSheetView()
        }
        .sheet(isPresented: $showInbox, onDismiss: {
            Task { await inbox.markAllReadAndClearBadge() }
        }) {
            NotificationInboxView()
        }
        .task {
            await inbox.refresh()
        }
        // Active run is presented at RootView (global) so it always reappears while isActive.
        .overlay {
            if showKudos {
                KudosOverlay {
                    showKudos = false
                    // Exertion log after every completed workout (skip if already scored).
                    if let session = runTracker.completedSession, session.effortRating == nil {
                        showEffortRating = true
                    } else {
                        showRunAnalysis = true
                    }
                }
                .zIndex(50)
            }
        }
        .sheet(isPresented: $showEffortRating) {
            if let session = runTracker.completedSession {
                let snap = tickerService.snapshot
                EffortRatingSheet(
                    session: session,
                    feelsLikeF: snap.hasWeatherReading ? snap.feelsLikeF : nil,
                    humidity: snap.hasWeatherReading ? snap.humidity : nil,
                    uvIndex: snap.hasWeatherReading ? snap.uvIndex : nil,
                    isDaylight: snap.hasWeatherReading ? snap.isDaylight : nil,
                    hasWeatherReading: snap.hasWeatherReading,
                    weatherSource: snap.weatherSource,
                    preRunWeather: runStartWeather
                ) {
                    showEffortRating = false
                    showRunAnalysis = true
                }
            }
        }
        .onChange(of: showEffortRating) { _, isShowing in
            if isShowing {
                // Refresh weather after the run so heat load uses current conditions.
                tickerService.refreshWeather()
            }
        }
        .fullScreenCover(isPresented: $showRunAnalysis) {
            if let session = runTracker.completedSession {
                RunAnalysisView(session: session, onDismiss: {
                    showRunAnalysis = false
                    runTracker.clearCompletedSession()
                })
                .environmentObject(runSettings)
                .cadenceFullScreenScheme()
                .onAppear {
                    // No kudos voice — begin / milestones / end only.
                }
            }
        }
        .overlay {
            if showConfigureRun {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { dismissConfigureRun() }

                ConfigureRunMenuView(
                    configuration: $runConfiguration.configuration,
                    onDismiss: dismissConfigureRun
                )
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .zIndex(30)
            }
        }
        .overlay {
            if showPodcastPicker {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { dismissPodcastPicker() }

                PodcastPickerMenuView(onDismiss: dismissPodcastPicker)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .zIndex(30)
            }
        }
        .overlay {
            if showCoachedPicker {
                Color.black.opacity(0.5)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .onTapGesture { dismissCoachedPicker() }

                CoachedPickerMenuView(onDismiss: dismissCoachedPicker)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .zIndex(30)
            }
        }
        .animation(.easeInOut(duration: 0.28), value: showConfigureRun)
        .animation(.easeInOut(duration: 0.28), value: showPodcastPicker)
        .animation(.easeInOut(duration: 0.28), value: showCoachedPicker)
        .onReceive(NotificationCenter.default.publisher(for: .showSetWorkoutFromChallenge)) { _ in
            withAnimation {
                showConfigureRun = true
            }
        }
        .onChange(of: workoutStartCoordinator.pendingCoachedWorkout) { _, item in
            guard let item else { return }
            try? RunActionCoordinator.shared.prepareCoachedWorkout(from: item)
            workoutStartCoordinator.pendingCoachedWorkout = nil
            beginWorkout()
        }
        // Post-run flow after RootView dismisses ActiveRun (isActive → false).
        .onChange(of: runTracker.isActive) { wasActive, isActive in
            if !wasActive && isActive {
                runStartedAt = Date()
                runStartWeather = ExertionWeather(snapshot: tickerService.snapshot)
                tickerService.refreshWeather()
            }
            if wasActive && !isActive, runTracker.completedSession != nil {
                showKudos = true
            }
        }
        .onReceive(tickerService.$snapshot) { snap in
            // The reading that arrives within 15 minutes of the start replaces a stale one.
            guard runTracker.isActive, let start = runStartedAt, let readAt = snap.readingDate,
                  readAt >= start, readAt.timeIntervalSince(start) < 15 * 60 else { return }
            runStartWeather = ExertionWeather(snapshot: snap)
            runStartedAt = nil
        }
        .onChange(of: runTracker.completedSession) { _, session in
            // Cover race: session may publish after isActive flips.
            if session != nil, !runTracker.isActive, !showKudos, !showRunAnalysis, !showEffortRating {
                showKudos = true
            }
        }
    }

    private func dismissConfigureRun() {
        withAnimation(.easeInOut(duration: 0.28)) {
            showConfigureRun = false
        }
    }

    private func dismissPodcastPicker() {
        withAnimation(.easeInOut(duration: 0.28)) {
            showPodcastPicker = false
        }
    }

    private func dismissCoachedPicker() {
        withAnimation(.easeInOut(duration: 0.28)) {
            showCoachedPicker = false
        }
    }

    /// Center seal: Quick Run when enabled (default); otherwise use Set Workout configuration.
    private func beginQuickRun() {
        let quickOn = UserDefaults.standard.object(forKey: "quickRunEnabled") as? Bool ?? true
        if quickOn {
            let countdown = runConfiguration.configuration.workoutCountdown
            var config = RunConfiguration.quickRun(countdown: countdown)
            runSettings.apply(to: &config)
            pendingStartConfig = config
        } else {
            var config = runConfiguration.configuration
            runSettings.apply(to: &config)
            pendingStartConfig = config
        }
        beginCountdownThenStart()
    }

    /// Configured / coached workouts still use the store config.
    private func beginWorkout() {
        var config = runConfiguration.configuration
        runSettings.apply(to: &config)
        pendingStartConfig = config
        beginCountdownThenStart()
    }

    /// Wall-clock countdown lives on `WorkoutStartCoordinator` so locking the phone
    /// cannot strand a recursive `asyncAfter` chain and block the run from starting.
    private func beginCountdownThenStart() {
        var fallback = RunConfiguration.quickRun()
        runSettings.apply(to: &fallback)
        let config = pendingStartConfig ?? fallback
        pendingStartConfig = nil
        workoutStartCoordinator.beginRun(
            configuration: config,
            settings: runSettings,
            tracker: runTracker
        )
    }
}

/// Global pre-start countdown (also presented from RootView so lock/page changes cannot hide it).
struct WorkoutCountdownOverlay: View {
    let value: Int

    var body: some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            Text(value > 0 ? "\(value)" : "GO")
                .font(.system(size: value > 0 ? 120 : 88, weight: .bold, design: .rounded))
                .foregroundStyle(value > 0 ? CadenceTheme.gold : CadenceTheme.tint)
                .contentTransition(.numericText())
                .animation(.easeInOut(duration: 0.2), value: value)
        }
        .allowsHitTesting(true)
    }
}