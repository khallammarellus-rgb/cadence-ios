import Combine
import Foundation
import MediaPlayer
import MusicKit
import OSLog
import UIKit

/// Hybrid Apple Music control: MusicKit library/browse + ApplicationMusicPlayer queue,
/// with system Music app (`MPMusicPlayerController`) when that queue is active.
@MainActor
final class AppleMusicPlayerService: ObservableObject {
    static let shared = AppleMusicPlayerService()

    private static let log = Logger(subsystem: "com.cadence.app", category: "AppleMusic")

    @Published private(set) var authorizationStatus: MusicAuthorization.Status = MusicAuthorization.currentStatus
    @Published private(set) var details = MusicNowPlayingDetails()
    @Published private(set) var usingApplicationPlayer = false
    @Published var lastError: String?

    private let systemPlayer = MPMusicPlayerController.systemMusicPlayer
    private var observers = Set<AnyCancellable>()
    private var queueObserver: AnyCancellable?
    /// The system item `details.artwork` was rendered for: artwork is re-rendered only when it changes.
    private var artworkItemKey: String?

    /// Event-driven (no polling): system Music notifications, `ApplicationMusicPlayer`'s observable
    /// state and queue, and a catch-up on returning to the foreground, since notifications can be
    /// missed while suspended.
    private init() {
        authorizationStatus = MusicAuthorization.currentStatus
        refreshNowPlaying()
        ApplicationMusicPlayer.shared.state.objectWillChange
            .sink { [weak self] _ in
                // Will-change: read the new values after the change lands.
                Task { @MainActor in self?.refreshNowPlaying() }
            }
            .store(in: &observers)
        observeQueue()
        NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshNowPlaying() }
            }
            .store(in: &observers)
        NotificationCenter.default.addObserver(
            forName: .MPMusicPlayerControllerNowPlayingItemDidChange,
            object: systemPlayer,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshNowPlaying() }
        }
        NotificationCenter.default.addObserver(
            forName: .MPMusicPlayerControllerPlaybackStateDidChange,
            object: systemPlayer,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshNowPlaying() }
        }
        systemPlayer.beginGeneratingPlaybackNotifications()
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorized
    }

    // MARK: - Authorization

    @discardableResult
    func requestAuthorization() async -> Bool {
        let status = await MusicAuthorization.request()
        authorizationStatus = status
        if status == .authorized {
            refreshNowPlaying()
        }
        return status == .authorized
    }

    func refreshAuthorizationStatus() {
        authorizationStatus = MusicAuthorization.currentStatus
    }

    // MARK: - Transport (always available when authorized; not gated on workout)

    func togglePlayPause() {
        Task { await togglePlayPauseAsync() }
    }

    func togglePlayPauseAsync() async {
        guard await ensureAuthorized() else { return }
        if usingApplicationPlayer || ApplicationMusicPlayer.shared.queue.currentEntry != nil {
            let player = ApplicationMusicPlayer.shared
            do {
                if player.state.playbackStatus == .playing {
                    player.pause()
                } else {
                    try await player.play()
                }
                usingApplicationPlayer = true
            } catch {
                lastError = error.localizedDescription
                Self.log.notice("ApplicationMusicPlayer toggle failed: \(error.localizedDescription, privacy: .public)")
                toggleSystemPlayer()
            }
        } else {
            toggleSystemPlayer()
        }
        refreshNowPlaying()
    }

    func skipNext() {
        Task { await skipNextAsync() }
    }

    func skipNextAsync() async {
        guard await ensureAuthorized() else { return }
        if usingApplicationPlayer || ApplicationMusicPlayer.shared.queue.currentEntry != nil {
            do {
                try await ApplicationMusicPlayer.shared.skipToNextEntry()
                usingApplicationPlayer = true
            } catch {
                systemPlayer.skipToNextItem()
            }
        } else {
            systemPlayer.skipToNextItem()
        }
        refreshNowPlaying()
    }

    func skipPrevious() {
        Task { await skipPreviousAsync() }
    }

    func skipPreviousAsync() async {
        guard await ensureAuthorized() else { return }
        if usingApplicationPlayer || ApplicationMusicPlayer.shared.queue.currentEntry != nil {
            do {
                try await ApplicationMusicPlayer.shared.skipToPreviousEntry()
                usingApplicationPlayer = true
            } catch {
                systemPlayer.skipToPreviousItem()
            }
        } else {
            systemPlayer.skipToPreviousItem()
        }
        refreshNowPlaying()
    }

    func play() {
        Task { await playAsync() }
    }

    func playAsync() async {
        guard await ensureAuthorized() else { return }
        if usingApplicationPlayer || ApplicationMusicPlayer.shared.queue.currentEntry != nil {
            do {
                try await ApplicationMusicPlayer.shared.play()
                usingApplicationPlayer = true
            } catch {
                if systemPlayer.nowPlayingItem != nil {
                    systemPlayer.play()
                }
            }
        } else if systemPlayer.nowPlayingItem != nil {
            systemPlayer.play()
        }
        refreshNowPlaying()
    }

    func pause() {
        if usingApplicationPlayer || ApplicationMusicPlayer.shared.state.playbackStatus == .playing {
            ApplicationMusicPlayer.shared.pause()
        }
        systemPlayer.pause()
        refreshNowPlaying()
    }

    // MARK: - Queue from library

    func play(playlist: Playlist) async {
        guard await ensureAuthorized() else { return }
        do {
            // Resolve tracks; queue as MusicItemCollection<Track> (do not cast Track → Song).
            let detailed = try await playlist.with([.tracks])
            guard let tracks = detailed.tracks, !tracks.isEmpty else {
                lastError = "This playlist has no playable tracks."
                return
            }
            ApplicationMusicPlayer.shared.queue = ApplicationMusicPlayer.Queue(for: tracks)
            observeQueue()
            try await ApplicationMusicPlayer.shared.play()
            usingApplicationPlayer = true
            lastError = nil
            refreshNowPlaying()
        } catch {
            lastError = error.localizedDescription
            Self.log.notice("play playlist failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func play(songs: [Song]) async {
        guard await ensureAuthorized() else { return }
        guard !songs.isEmpty else { return }
        do {
            ApplicationMusicPlayer.shared.queue = ApplicationMusicPlayer.Queue(for: songs)
            observeQueue()
            try await ApplicationMusicPlayer.shared.play()
            usingApplicationPlayer = true
            lastError = nil
            refreshNowPlaying()
        } catch {
            lastError = error.localizedDescription
            Self.log.notice("play songs failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func play(song: Song) async {
        await play(songs: [song])
    }

    // MARK: - Now playing

    /// Publishes only what changed, so an unchanged refresh doesn't re-render the music cards.
    func refreshNowPlaying() {
        // Prefer ApplicationMusicPlayer when it has content.
        let appPlayer = ApplicationMusicPlayer.shared
        if appPlayer.queue.currentEntry != nil || appPlayer.state.playbackStatus == .playing {
            setUsingApplicationPlayer(true)
            publish(detailsFromApplicationPlayer())
            return
        }

        if let item = systemPlayer.nowPlayingItem {
            setUsingApplicationPlayer(false)
            publish(MusicNowPlayingDetails(
                title: item.title ?? "Unknown Track",
                artist: item.artist ?? "Unknown Artist",
                album: item.albumTitle ?? "",
                artwork: artwork(for: item),
                isPlaying: systemPlayer.playbackState == .playing,
                hasTrack: true
            ))
            return
        }

        publish(MusicNowPlayingDetails())
        setUsingApplicationPlayer(false)
    }

    /// Elapsed and total seconds of the current track, read when asked (nothing here polls).
    /// Nil when the player can't say, e.g. an item with no duration.
    func playbackPosition() -> (elapsed: TimeInterval, duration: TimeInterval)? {
        if usingApplicationPlayer {
            let player = ApplicationMusicPlayer.shared
            var duration: TimeInterval?
            if case .song(let song)? = player.queue.currentEntry?.item {
                duration = song.duration
            } else if case .musicVideo(let video)? = player.queue.currentEntry?.item {
                duration = video.duration
            }
            guard let duration, duration > 0 else { return nil }
            return (player.playbackTime, duration)
        }
        guard let item = systemPlayer.nowPlayingItem, item.playbackDuration > 0 else { return nil }
        let elapsed = systemPlayer.currentPlaybackTime
        guard elapsed.isFinite, elapsed >= 0 else { return nil }
        return (elapsed, item.playbackDuration)
    }

    private func detailsFromApplicationPlayer() -> MusicNowPlayingDetails {
        let player = ApplicationMusicPlayer.shared
        let isPlaying = player.state.playbackStatus == .playing
        // Prefer system now-playing item when ApplicationMusicPlayer is active (richer metadata/art).
        if let item = systemPlayer.nowPlayingItem {
            return MusicNowPlayingDetails(
                title: item.title ?? "Now Playing",
                artist: item.artist ?? "",
                album: item.albumTitle ?? "",
                artwork: artwork(for: item),
                isPlaying: isPlaying || systemPlayer.playbackState == .playing,
                hasTrack: true
            )
        }
        let hasEntry = player.queue.currentEntry != nil
        return MusicNowPlayingDetails(
            title: hasEntry ? "Now Playing" : "",
            artist: "",
            album: "",
            artwork: nil,
            isPlaying: isPlaying,
            hasTrack: hasEntry || isPlaying
        )
    }

    // MARK: - Private

    /// Queueing a playlist or songs assigns a new queue object, so this re-subscribes after each.
    private func observeQueue() {
        queueObserver = ApplicationMusicPlayer.shared.queue.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshNowPlaying() }
            }
    }

    /// 240 pt artwork for `item`, reused while the item stays the same (rendering it is the costly
    /// part of a refresh). Tried again on the next refresh while the item has none.
    private func artwork(for item: MPMediaItem) -> UIImage? {
        let key = "\(item.persistentID)|\(item.title ?? "")|\(item.artist ?? "")|\(item.albumTitle ?? "")"
        if key == artworkItemKey, let artwork = details.artwork {
            return artwork
        }
        artworkItemKey = key
        return item.artwork?.image(at: CGSize(width: 240, height: 240))
    }

    private func publish(_ new: MusicNowPlayingDetails) {
        let old = details
        guard new.title != old.title || new.artist != old.artist || new.album != old.album
            || new.artwork !== old.artwork || new.isPlaying != old.isPlaying || new.hasTrack != old.hasTrack
        else { return }
        details = new
    }

    private func setUsingApplicationPlayer(_ value: Bool) {
        if usingApplicationPlayer != value { usingApplicationPlayer = value }
    }

    private func ensureAuthorized() async -> Bool {
        refreshAuthorizationStatus()
        if isAuthorized { return true }
        return await requestAuthorization()
    }

    private func toggleSystemPlayer() {
        if systemPlayer.playbackState == .playing {
            systemPlayer.pause()
        } else if systemPlayer.nowPlayingItem != nil {
            systemPlayer.play()
        }
        usingApplicationPlayer = false
    }
}
