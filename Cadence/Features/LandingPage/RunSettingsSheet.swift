import SwiftUI

struct RunSettingsSheet: View {
    @EnvironmentObject private var runSettings: RunSettings
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @ObservedObject private var healthKit = HealthKitWorkoutService.shared
    @Environment(\.dismiss) private var dismiss
    /// Single coach instance so Test coaching voice prewarms and speaks the same pack.
    @StateObject private var testCoach = PaceCoachHolder()
    @ObservedObject private var strava = StravaService.shared
    @AppStorage(StravaService.autoUploadKey) private var stravaAutoUpload = true
    @AppStorage(StravaService.includeRouteKey) private var stravaIncludeRoute = false
    /// Observed so the Colors picker redraws; `CadenceSkinStore` owns the value and its default.
    @AppStorage(CadenceSkinStore.choiceKey) private var skinChoiceRaw: String?

    var body: some View {
        NavigationStack {
            Form {
                gpsSection
                healthSection
                musicSection
                milestonesSection
                coachingSection
                voicePackSection
                connectedAppsSection
                appearanceSection
            }
            .scrollContentBackground(.hidden)
            .background(CadenceTheme.backgroundGradient)
            // Army, Air Force and Space Force action fills are too dark to tint text on this sheet.
            .tint(CadenceTheme.tint)
            .navigationTitle("App Settings")
            .navigationBarTitleDisplayMode(.inline)
            // Scrolled content must fade under the bar, not show through the Done button.
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        runConfiguration.syncGPSSetting(from: runSettings)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(CadenceTheme.tint)
                }
            }
            .task {
                healthKit.refreshConnectionStatus()
            }
            .onChange(of: runSettings.gpsEnabled) { _, _ in
                runConfiguration.syncGPSSetting(from: runSettings)
            }
            .onChange(of: runSettings.stopMusicDuringGuidedRuns) { _, stop in
                if stop { runSettings.duckMusicLevel = 0 }
            }
            .onChange(of: runSettings.saveWorkoutsToHealth) { _, enabled in
                if enabled {
                    Task { await healthKit.requestAuthorizationFromSettings() }
                }
            }
        }
    }

    private var gpsSection: some View {
        Group {
            Section {
                Toggle("Enable GPS", isOn: $runSettings.gpsEnabled)

                Picker("Units", selection: $runSettings.distanceUnit) {
                    ForEach(DistanceUnit.allCases) { unit in
                        Text(unit.displayName).tag(unit)
                    }
                }

                Toggle("Auto-pause when stopped", isOn: $runSettings.motionBasedStartStop)
                Toggle("Keep screen awake during run", isOn: $runSettings.keepScreenAwakeDuringRun)
            } header: {
                Text("Location & Motion")
            } footer: {
            }

            Section {
                Picker("OCONUS privacy mode", selection: $runSettings.oconusPrivacyMode) {
                    ForEach(OCONUSRouteObfuscator.Mode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            } footer: {
            }

            Section {
                LabeledContent("Pause / Resume", value: "Hold Pause/Resume")
                LabeledContent("Stats readout", value: "Announce Stats")
            } header: {
                Text("Action Button")
            } footer: {
                Text("iPhone Settings → Action Button → Shortcut, then pick one of these Cadence shortcuts.")
            }
        }
    }

    private var healthSection: some View {
        Section {
            HStack {
                Text("Apple Health")
                Spacer()
                Text(healthKit.connectionStatus.settingsLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
            }

            if healthKit.connectionStatus == .notDetermined
                || healthKit.connectionStatus == .deniedOrRestricted {
                Button("Connect Apple Health") {
                    Task { await healthKit.requestAuthorizationFromSettings() }
                }
            }

            if healthKit.connectionStatus == .deniedOrRestricted {
                Button("Open Health Settings") {
                    healthKit.openSystemHealthSettings()
                }
            }

            Toggle("Save workouts to Apple Health", isOn: $runSettings.saveWorkoutsToHealth)
        } header: {
            Text("Apple Health")
        } footer: {
            Text("Personal data stays personal on your phone or in your iCloud account.")
        }
    }

    private var musicSection: some View {
        Section {
            Picker("Default Music Player", selection: $runSettings.defaultMusicPlayer) {
                ForEach(MusicPlayer.allCases) { player in
                    Text(player.displayName).tag(player)
                }
            }

            Toggle("Autoplay Music on Start", isOn: $runSettings.autoplayMusicOnStart)

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Music Level Under Voice")
                    Spacer()
                    Text(runSettings.duckMusicPercentLabel)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $runSettings.duckMusicLevel, in: 0...0.25, step: 0.01)
                    .disabled(runSettings.stopMusicDuringGuidedRuns)
                    .opacity(runSettings.stopMusicDuringGuidedRuns ? 0.4 : 1)
                    .accessibilityLabel("Music level under voice")
            }

            Toggle("Stop Music During Guided Runs", isOn: $runSettings.stopMusicDuringGuidedRuns)
        } header: {
            Text("Music")
        } footer: {
        }
    }

    /// Distance / time / pace callouts — **not** coaching. Always available.
    private var milestonesSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Interval")
                Picker(
                    "Milestone interval",
                    selection: Binding(
                        get: { runSettings.coachingMilestone },
                        set: { runSettings.coachingMilestone = $0 }
                    )
                ) {
                    ForEach(CoachingMilestone.selectableCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
            }

            Toggle("Announce distance", isOn: $runSettings.announceDistance)
            Toggle("Announce time", isOn: $runSettings.announceTime)
            Toggle("Announce pace (avg)", isOn: $runSettings.announcePace)
        } header: {
            Text("Milestones")
        } footer: {
        }
    }

    /// True coaching = pace guidance when off-target. Not milestones or pause/begin cues.
    private var coachingSection: some View {
        Section {
            Toggle("Enable Pace Coaching", isOn: $runSettings.coachingEnabled)
            if runSettings.coachingEnabled {
                Toggle("Pace Coach", isOn: $runSettings.paceCoachEnabled)
            }
        } header: {
            Text("Coaching")
        } footer: {
        }
    }

    private var voicePackSection: some View {
        Section {
            LabeledContent("Voice pack", value: "Neural2 (offline)")
            Button("Test Voice") {
                testCoach.coach.prewarmVoice()
                testCoach.coach.announceTestVoice()
            }
        } header: {
            Text("Voice")
        } footer: {
        }
    }

    private var connectedAppsSection: some View {
        Section {
            if strava.isConnected {
                LabeledContent("Strava", value: strava.tokens?.athleteName ?? "Connected")
                Toggle("Upload runs automatically", isOn: $stravaAutoUpload)
                Toggle("Include GPS route", isOn: $stravaIncludeRoute)
                Button("Disconnect Strava", role: .destructive) {
                    strava.disconnect()
                }
            } else {
                Button {
                    Task { await strava.connect() }
                } label: {
                    HStack {
                        Text("Connect Strava")
                        Spacer()
                        if strava.isWorking { ProgressView() }
                    }
                }
                .foregroundStyle(CadenceTheme.tint)
                .disabled(!strava.isConfigured || strava.isWorking)
            }
            if let error = strava.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.danger)
            }
        } header: {
            Text("Connected Apps")
        } footer: {
            if !strava.isConfigured {
                Text("Strava isn't set up in this build yet.")
            } else if strava.isConnected {
                Text("Routes stay off Strava unless you turn them on, and never upload when OCONUS privacy scrambled the map.")
            } else {
            }
        }
    }

    private var appearanceSection: some View {
        Section("Appearance") {
            Picker("Theme", selection: $runSettings.appAppearance) {
                ForEach(AppAppearance.allCases) { appearance in
                    Text(appearance.displayName).tag(appearance)
                }
            }
            .pickerStyle(.segmented)

            // Applies at once; like a branch change, the app redraws in the new colors.
            Picker("Colors", selection: skinSelection) {
                Text(ServiceBranchStore.current.displayName).tag(CadenceSkin.service)
                Text("Default").tag(CadenceSkin.cadence)
            }
        }
    }

    private var skinSelection: Binding<CadenceSkin> {
        Binding(
            get: { skinChoiceRaw.flatMap(CadenceSkin.init(rawValue:)) ?? CadenceSkinStore.current },
            set: { CadenceSkinStore.choose($0) }
        )
    }
}

/// Retains one `PaceCoach` for Settings test playback (prewarm + announce must share buffers).
@MainActor
private final class PaceCoachHolder: ObservableObject {
    let coach = PaceCoach()
}