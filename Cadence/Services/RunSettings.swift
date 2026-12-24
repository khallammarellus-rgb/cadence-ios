import Foundation
import SwiftUI

@MainActor
final class RunSettings: ObservableObject {
    // Location & motion
    @AppStorage("gpsEnabled") var gpsEnabled = true
    @AppStorage("distanceUnitRaw") private var distanceUnitRaw = DistanceUnit.miles.rawValue
    /// Mid-run auto-pause when stopped + auto-resume when moving (not auto-Begin).
    @AppStorage("motionBasedStartStop") var motionBasedStartStop = true
    /// Keep the display lit for the whole run. Off by default — Live Activity already
    /// shows pace/time/HR on the Lock Screen, and this is the single biggest battery cost.
    @AppStorage("keepScreenAwakeDuringRun") var keepScreenAwakeDuringRun = false
    /// Write completed runs to Apple Health when authorized.
    @AppStorage("saveWorkoutsToHealth") var saveWorkoutsToHealth = true

    // Music
    @AppStorage("duckMusicLevel") var duckMusicLevel: Double = 0.12
    @AppStorage("stopMusicDuringGuidedRuns") var stopMusicDuringGuidedRuns = false
    @AppStorage("defaultMusicPlayerRaw") private var defaultMusicPlayerRaw = MusicPlayer.appleMusic.rawValue
    @AppStorage("autoplayMusicOnStart") var autoplayMusicOnStart = true

    // Privacy
    @AppStorage("oconusPrivacyModeRaw") private var oconusPrivacyModeRaw = OCONUSRouteObfuscator.Mode.auto.rawValue

    var oconusPrivacyMode: OCONUSRouteObfuscator.Mode {
        get { OCONUSRouteObfuscator.Mode(rawValue: oconusPrivacyModeRaw) ?? .auto }
        set { oconusPrivacyModeRaw = newValue.rawValue }
    }

    // Coaching = target-pace guidance only (not milestones / lifecycle voice).
    @AppStorage("coachingEnabled") var coachingEnabled = true
    // Milestone interval (stored key kept for compatibility).
    @AppStorage("coachingMilestoneRaw") private var coachingMilestoneRaw = CoachingMilestone.quarterMile.rawValue
    // Milestone content toggles (independent of coachingEnabled).
    @AppStorage("announceDistance") var announceDistance = true
    @AppStorage("announceTime") var announceTime = true
    @AppStorage("announcePace") var announcePace = true
    // Pace Coach feature flag (distinct from milestone readbacks).
    @AppStorage("paceCoachEnabled") var paceCoachEnabled = false

    // Run widget
    @AppStorage("runWidgetEmergencyButton") var runWidgetEmergencyButton = false

    // Appearance
    @AppStorage("appAppearanceRaw") private var appAppearanceRaw = AppAppearance.dark.rawValue

    var distanceUnit: DistanceUnit {
        get { DistanceUnit(rawValue: distanceUnitRaw) ?? .miles }
        set { distanceUnitRaw = newValue.rawValue }
    }

    var defaultMusicPlayer: MusicPlayer {
        get { MusicPlayer(rawValue: defaultMusicPlayerRaw) ?? .appleMusic }
        set { defaultMusicPlayerRaw = newValue.rawValue }
    }

    var coachingMilestone: CoachingMilestone {
        get { CoachingMilestone(rawValue: coachingMilestoneRaw) ?? .quarterMile }
        set { coachingMilestoneRaw = newValue.rawValue }
    }

    var coachingMilestoneSliderIndex: Double {
        get { Double(coachingMilestone.sliderIndex) }
        set { coachingMilestone = CoachingMilestone.from(sliderIndex: Int(newValue.rounded())) }
    }

    var appAppearance: AppAppearance {
        get { AppAppearance(rawValue: appAppearanceRaw) ?? .dark }
        set { appAppearanceRaw = newValue.rawValue }
    }

    var duckMusicPercentLabel: String {
        "\(Int(duckMusicLevel * 100))%"
    }

    func apply(to configuration: inout RunConfiguration) {
        configuration.gpsEnabled = gpsEnabled
        if configuration.treadmillMode {
            configuration.lapDetection = .manualButton
        }
    }
}