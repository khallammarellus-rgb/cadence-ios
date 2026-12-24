import AVFoundation
import Foundation
import MediaPlayer
import MusicKit
import UIKit

extension Notification.Name {
    static let completeHIITStep = Notification.Name("com.cadence.completeHIITStep")
}

struct NowPlayingSnapshot: Equatable {
    var title: String = ""
    var artist: String = ""
    var isPlaying: Bool = false
    var hasTrack: Bool = false
}

struct MusicNowPlayingDetails {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    var artwork: UIImage?
    var isPlaying: Bool = false
    var hasTrack: Bool = false
}

/// Handles music playback handoff, lock-screen controls, and volume transitions.
@MainActor
final class MusicFadeController {
    static let shared = MusicFadeController()

    private let fadeDuration: TimeInterval = 1.2
    private var musicObserverToken: UnsafeMutableRawPointer?
    private var workoutControlsActive = false
    private var observersRegistered = false
    /// Captured before coach speech so we can resume if the session interrupted playback.
    private var musicWasPlayingBeforeSpeech = false

    private init() {}

    deinit {
        if let musicObserverToken {
            let names = ["com.cadence.music.pause", "com.cadence.music.next", "com.cadence.music.previous"]
            for name in names {
                CFNotificationCenterRemoveObserver(
                    CFNotificationCenterGetDarwinNotifyCenter(),
                    musicObserverToken,
                    CFNotificationName(name as CFString),
                    nil
                )
            }
        }
    }

    func startWorkoutMusic(using settings: RunSettings) {
        workoutControlsActive = true
        registerMusicObserversIfNeeded()
        guard settings.autoplayMusicOnStart else { return }
        // Never raise the Apple Music permission alert on top of a run that just started.
        if settings.defaultMusicPlayer == .appleMusic, !Self.appleMusicAuthorized { return }
        resumePlayback(using: settings)
    }

    func endWorkoutMusic() {
        workoutControlsActive = false
    }

    /// After workout audio session is released — bring Music back if we had ducked it.
    func restoreSystemMusicAfterWorkout() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 200_000_000)
            // Prefer system Music app queue (most common during outdoor runs).
            let system = MPMusicPlayerController.systemMusicPlayer
            if system.playbackState == .paused || system.playbackState == .interrupted
                || system.playbackState == .stopped {
                if system.nowPlayingItem != nil {
                    system.play()
                    #if DEBUG
                    print("MusicFade: nudged system Music play after workout release")
                    #endif
                }
            }
            // Never ask for Apple Music here: the prompt would land on the Exertion Log.
            guard Self.appleMusicAuthorized else { return }
            await AppleMusicPlayerService.shared.playAsync()
        }
    }

    /// Automatic resumes only: they must never raise the Apple Music permission prompt mid-flow.
    private static var appleMusicAuthorized: Bool {
        let music = AppleMusicPlayerService.shared
        music.refreshAuthorizationStatus()
        return music.isAuthorized
    }

    func openMusicPlayer(_ player: MusicPlayer) {
        let urlString: String
        switch player {
        case .appleMusic: urlString = "music://"
        case .spotify: urlString = "spotify://"
        }
        guard let url = URL(string: urlString) else { return }
        UIApplication.shared.open(url)
    }

    func resumePlayback(using settings: RunSettings) {
        switch settings.defaultMusicPlayer {
        case .appleMusic:
            Task { await AppleMusicPlayerService.shared.playAsync() }
        case .spotify:
            openMusicPlayer(.spotify)
        }
    }

    func pausePlayback() {
        AppleMusicPlayerService.shared.pause()
    }

    func togglePlayback() {
        AppleMusicPlayerService.shared.togglePlayPause()
    }

    func nextTrack() {
        CadenceHaptics.skip()
        AppleMusicPlayerService.shared.skipNext()
    }

    func previousTrack() {
        CadenceHaptics.skip()
        AppleMusicPlayerService.shared.skipPrevious()
    }

    func nowPlayingSnapshot() -> NowPlayingSnapshot {
        let details = nowPlayingDetails()
        return NowPlayingSnapshot(
            title: details.title,
            artist: details.artist,
            isPlaying: details.isPlaying,
            hasTrack: details.hasTrack
        )
    }

    func nowPlayingDetails() -> MusicNowPlayingDetails {
        AppleMusicPlayerService.shared.refreshNowPlaying()
        let apple = AppleMusicPlayerService.shared.details
        if apple.hasTrack { return apple }
        let player = MPMusicPlayerController.systemMusicPlayer
        guard let item = player.nowPlayingItem else {
            return MusicNowPlayingDetails()
        }
        let artwork = item.artwork?.image(at: CGSize(width: 200, height: 200))
        return MusicNowPlayingDetails(
            title: item.title ?? "Unknown Track",
            artist: item.artist ?? "Unknown Artist",
            album: item.albumTitle ?? "",
            artwork: artwork,
            isPlaying: player.playbackState == .playing,
            hasTrack: true
        )
    }

    private func registerMusicObserversIfNeeded() {
        guard !observersRegistered else { return }
        observersRegistered = true

        let center = CFNotificationCenterGetDarwinNotifyCenter()
        let token = Unmanaged.passUnretained(self).toOpaque()
        musicObserverToken = token

        let callback: CFNotificationCallback = { _, observer, name, _, _ in
            guard let observer, let name else { return }
            let controller = Unmanaged<MusicFadeController>.fromOpaque(observer).takeUnretainedValue()
            let action = name.rawValue as String
            Task { @MainActor in
                switch action {
                case "com.cadence.music.pause": controller.togglePlayback()
                case "com.cadence.music.next": controller.nextTrack()
                case "com.cadence.music.previous": controller.previousTrack()
                default: break
                }
            }
        }

        for name in ["com.cadence.music.pause", "com.cadence.music.next", "com.cadence.music.previous"] {
            CFNotificationCenterAddObserver(center, token, callback, name as CFString, nil, .deliverImmediately)
        }
    }

    /// Snapshot music state before coach speech (app or system player).
    func noteMusicStateBeforeSpeech() {
        AppleMusicPlayerService.shared.refreshNowPlaying()
        musicWasPlayingBeforeSpeech = AppleMusicPlayerService.shared.details.isPlaying
            || MPMusicPlayerController.systemMusicPlayer.playbackState == .playing
    }

    /// If speech interrupted Apple Music, nudge it to continue after unduck.
    func resumeMusicAfterSpeechIfNeeded() {
        guard musicWasPlayingBeforeSpeech else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard Self.appleMusicAuthorized else { return }
            await AppleMusicPlayerService.shared.playAsync()
        }
        musicWasPlayingBeforeSpeech = false
    }

    /// Call before coach speech — ducks other apps via AVAudioSession (does not pause playlist).
    func beginSpeechDuck() {
        noteMusicStateBeforeSpeech()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.duckOthers, .mixWithOthers]
            )
            try session.setActive(true, options: [])
        } catch {
            // Best-effort; speech still plays.
        }
    }

    /// Call when speech finishes — unducks other audio without necessarily
    /// tearing down the session in a way that strands music ducked forever.
    func endSpeechDuck() {
        let session = AVAudioSession.sharedInstance()
        do {
            // Prefer "mix without duck" while staying active so other apps' volume returns.
            // Avoid setActive(false) mid-workout — can kill AVAudioEngine IO and crash on next speech.
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers]
            )
            try session.setActive(true, options: [])
        } catch {
            // Best-effort; leave session as-is rather than hard-deactivate.
        }
        resumeMusicAfterSpeechIfNeeded()
    }

    /// Full release after workout. Unduck category first, then single deactivate.
    /// Prefer `PaceCoach.restoreMusic(releaseSession: true)` so engine + session share one path.
    func releaseAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers]
            )
            try session.setActive(true, options: [])
            try session.setActive(false, options: [.notifyOthersOnDeactivation])
        } catch {
            #if DEBUG
            print("MusicFade: releaseAudioSession error — \(error)")
            #endif
        }
    }

    func beginGuidedAudio(using settings: RunSettings) async {
        beginSpeechDuck()
        _ = settings
    }

    func endGuidedAudio(using settings: RunSettings) async {
        endSpeechDuck()
        _ = settings
    }

    func duckMusic(for duration: TimeInterval) {
        Task { @MainActor in
            beginSpeechDuck()
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            endSpeechDuck()
        }
    }
}