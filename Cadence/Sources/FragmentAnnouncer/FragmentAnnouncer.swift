import AVFoundation
import Foundation
import OSLog

// MARK: - FragmentAnnouncer

/// Offline, gapless audio announcement engine for Cadence.
///
/// Architecture
/// ─────────────
/// • One `AVAudioEngine` + one `AVAudioPlayerNode` for the lifetime of the app.
/// • Fragments decoded to PCM and scheduled back-to-back with ~100 ms silence.
/// • Speech **ducks** other apps (music) without pausing the playlist.
/// • After speech, category is switched back to mix-without-duck so music
///   volume returns — we do **not** permanently `setActive(false)` mid-workout
///   (that stopped the engine and left music ducked when completion never fired).
/// • Playback end is tracked by **duration timer + generation token**, not only
///   buffer completion callbacks (those are unreliable after `stop()` / background).
///
/// Thread safety: all public methods are @MainActor.
@MainActor
final class FragmentAnnouncer: ObservableObject {

    // MARK: - Configuration

    private static let log = Logger(subsystem: "com.cadence.app", category: "FragmentAnnouncer")
    private static let silenceGapSeconds: Double = 0.06
    /// Short lead-in silence after session activate — kills static/pop before speech.
    private static let leadInSilenceSeconds: Double = 0.04
    private static let sampleRate: Double = 44_100.0
    /// Spoken pace (product: 1.5× natural Neural2 for brevity on the run).
    private static let speechPlaybackRate: Float = 1.5

    /// Minimum interval (seconds) before the same routine category repeats.
    var routineDebounceInterval: TimeInterval = 60.0

    // MARK: - State

    @Published private(set) var isAvailable: Bool = false

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()

    private var bufferCache: [String: AVAudioPCMBuffer] = [:]
    private var silenceBuffer: AVAudioPCMBuffer?
    private var manifest: FragmentManifest?
    private var playbackFormat: AVAudioFormat?

    private var lastRoutineTimestamp: [AnnouncementCategory: Date] = [:]
    private var isPlaying: Bool = false

    /// Exposed for begin-cue retry (avoid double-speaking while a sequence is in flight).
    var isCurrentlyPlaying: Bool { isPlaying }

    /// Bumped on every cancel/new announce so stale unduck tasks no-op.
    private var playbackGeneration: UInt64 = 0
    private var unduckTask: Task<Void, Never>?

    // MARK: - Init

    init() {
        setupEngine()
        loadManifestAndBuffers()
    }

    /// Call early (e.g. countdown arm) so the first begin cue is less cold.
    /// Loads manifest + buffers only — does **not** start AVAudioEngine without a session
    /// (naked `engine.start()` during countdown was a crash suspect).
    func prewarm() {
        if !isAvailable {
            loadManifestAndBuffers()
        }
        // Prepare the graph without IO; actual start happens in scheduleSequence after setActive.
        if !engine.isRunning {
            engine.prepare()
            Self.log.notice("prewarm: buffers ready engine prepared (not started)")
        }
    }

    deinit {
        engine.stop()
    }

    // MARK: - Public API

    /// Queue a sequence of fragment IDs.
    func announce(
        _ fragmentIDs: [String],
        priority: AnnouncementPriority,
        category: AnnouncementCategory? = nil
    ) {
        guard isAvailable, !fragmentIDs.isEmpty else {
            // Neural2 only — never fall back to system TTS (Samantha).
            // Logger string interpolations capture in a closure — use explicit self.
            let unavailable = !self.isAvailable
            let empty = fragmentIDs.isEmpty
            Self.log.notice("skip announce unavailable=\(unavailable) empty=\(empty) — no TTS fallback")
            return
        }

        switch priority {
        case .interrupt:
            cancelCurrent(restoreMusic: false)
            scheduleSequence(fragmentIDs)

        case .routine:
            guard !isPlaying else { return }
            if let cat = category {
                let now = Date()
                if let last = lastRoutineTimestamp[cat],
                   now.timeIntervalSince(last) < routineDebounceInterval {
                    return
                }
                lastRoutineTimestamp[cat] = now
            }
            scheduleSequence(fragmentIDs)
        }
    }

    /// Force music volume restore (call when workout ends).
    /// Always unducks category first; optional full session release is a single ordered teardown.
    func forceUnduck(releaseSession: Bool = false) {
        // Always stop speech + unduck — never hard-deactivate while still on duckOthers.
        cancelCurrent(restoreMusic: true)
        if releaseSession {
            releaseSessionFully()
        }
    }

    /// True while a coach announcement is in flight (end-of-run can wait on this).
    var isSpeaking: Bool { isPlaying }

    // MARK: - Convenience wrappers

    func announceBeginningRun() {
        announce(AnnouncementBuilder.beginningRun, priority: .interrupt)
    }

    func announceRunPaused() {
        announce(AnnouncementBuilder.runPaused, priority: .interrupt)
    }

    /// `autoPauseOff`: "Resuming. Auto-pause off for this run." (after repeated overrides).
    func announceRunResumed(autoPauseOff: Bool = false) {
        let ids = AnnouncementBuilder.runResumed + (autoPauseOff ? AnnouncementBuilder.autoPauseOff : [])
        announce(ids, priority: .interrupt)
    }

    func announceRunComplete() {
        announce(AnnouncementBuilder.runComplete, priority: .interrupt)
    }

    func announcePace(secondsPerMile: TimeInterval, unit: FragmentDistanceUnit) {
        let mins = Int(secondsPerMile) / 60
        let secs = Int(secondsPerMile) % 60
        let ids = AnnouncementBuilder.sayPace(minutes: mins, seconds: secs, unit: unit)
        announce(ids, priority: .routine, category: .pace)
    }

    func announceDistance(_ distanceValue: Double, unit: FragmentDistanceUnit) {
        let ids = AnnouncementBuilder.sayDistance(distanceValue, unit: unit)
        announce(ids, priority: .routine, category: .distance)
    }

    func announceElapsedTime(totalSeconds: Int) {
        let ids = AnnouncementBuilder.sayElapsedTime(totalSeconds: totalSeconds)
        announce(ids, priority: .routine, category: .elapsedTime)
    }

    func announceHalfwayMark() {
        announce(AnnouncementBuilder.halfwayMark, priority: .interrupt)
    }

    func announceAnalysisKudos(isMarine: Bool) {
        announce(AnnouncementBuilder.randomKudos(isMarine: isMarine), priority: .interrupt)
    }

    // MARK: - Engine Setup

    private func setupEngine() {
        let mainMixer = engine.mainMixerNode
        engine.attach(playerNode)

        let format = AVAudioFormat(
            standardFormatWithSampleRate: Self.sampleRate,
            channels: 1
        )!
        playbackFormat = format

        engine.connect(playerNode, to: mainMixer, format: format)
        // Slightly under full scale — reduces “harsh / overdriven” perception with ducking.
        playerNode.volume = 0.85

        silenceBuffer = makeSilenceBuffer(
            seconds: Self.silenceGapSeconds,
            format: format
        )

        // Do NOT start the engine at init without an active session — that is a common
        // source of static/garble on the first announcement.
    }

    /// Duck other apps while coach speaks. Returns false if session could not activate.
    /// Uses mix+duck so Spotify / Apple Music volume lowers instead of hard-stopping.
    /// Immediate retries (no main-thread sleep) help when Music just flipped the session.
    @discardableResult
    private func activateDuckSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        MusicFadeController.shared.noteMusicStateBeforeSpeech()
        for attempt in 1...3 {
            do {
                // `.default` mode is cleaner than voicePrompt for offline PCM clips (less processing).
                try session.setCategory(
                    .playback,
                    mode: .default,
                    options: [.mixWithOthers, .duckOthers]
                )
                try session.setActive(true, options: [])
                // Prefer built-in speaker routing for coach when not on headphones.
                try? session.overrideOutputAudioPort(.none)
                if attempt > 1 {
                    #if DEBUG
                    print("FragmentAnnouncer: duck session OK on attempt \(attempt)")
                    #endif
                }
                return true
            } catch {
                #if DEBUG
                print("FragmentAnnouncer: duck session error attempt \(attempt) — \(error)")
                #endif
                do {
                    try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
                    try session.setActive(true, options: [])
                    #if DEBUG
                    print("FragmentAnnouncer: duck session mix-only fallback OK attempt \(attempt)")
                    #endif
                    return true
                } catch {
                    #if DEBUG
                    print("FragmentAnnouncer: duck session retry failed attempt \(attempt) — \(error)")
                    #endif
                }
            }
        }
        return false
    }

    /// Restore other apps' volume without tearing down our ability to speak again.
    /// Never fully deactivates mid-workout — that stops AVAudioEngine and can crash
    /// on the next `playerNode.play()` ("player did not see an IO cycle").
    private func unduckMusic() {
        let session = AVAudioSession.sharedInstance()
        do {
            // Drop duckOthers so other apps return to full volume while we stay mixable.
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers]
            )
            try session.setActive(true, options: [])
        } catch {
            #if DEBUG
            print("FragmentAnnouncer: unduck error — \(error)")
            #endif
        }
        // If Apple Music / system player was interrupted, resume it.
        MusicFadeController.shared.resumeMusicAfterSpeechIfNeeded()
    }

    /// End-of-workout ordered teardown:
    /// 1) unduck (drop duckOthers) while still active
    /// 2) stop engine
    /// 3) single setActive(false, notifyOthers)
    /// Hard deactivate without step 1 left Apple Music silent until Cadence was force-quit.
    private func releaseSessionFully() {
        let session = AVAudioSession.sharedInstance()
        // Ensure category is non-ducking before deactivation.
        do {
            try session.setCategory(
                .playback,
                mode: .default,
                options: [.mixWithOthers]
            )
            try session.setActive(true, options: [])
        } catch {
            #if DEBUG
            print("FragmentAnnouncer: release unduck step error — \(error)")
            #endif
        }

        playerNode.stop()
        playerNode.reset()
        if engine.isRunning {
            engine.stop()
        }
        isPlaying = false

        do {
            try session.setActive(false, options: [.notifyOthersOnDeactivation])
            #if DEBUG
            print("FragmentAnnouncer: session released (unduck → deactivate once)")
            #endif
        } catch {
            #if DEBUG
            print("FragmentAnnouncer: release session error — \(error)")
            #endif
        }
    }

    // MARK: - Manifest & Buffer Loading

    private func loadManifestAndBuffers() {
        let candidates: [URL?] = [
            Bundle.main.url(forResource: "fragments", withExtension: "json", subdirectory: "AudioFragments"),
            Bundle.main.url(forResource: "fragments", withExtension: "json"),
            Bundle.main.resourceURL?.appendingPathComponent("AudioFragments/fragments.json")
        ]
        guard let manifestURL = candidates.compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            Self.log.error("fragments.json not found in bundle — Neural2 pack unavailable")
            isAvailable = false
            return
        }

        do {
            let data = try Data(contentsOf: manifestURL)
            manifest = try JSONDecoder().decode(FragmentManifest.self, from: data)
            isAvailable = true
            Self.log.notice("manifest loaded — \(self.manifest!.fragments.count, privacy: .public) fragments from \(manifestURL.lastPathComponent, privacy: .public)")
        } catch {
            Self.log.error("manifest decode error — \(error.localizedDescription, privacy: .public)")
            isAvailable = false
        }
    }

    private func buffer(for fragmentID: String) -> AVAudioPCMBuffer? {
        if let cached = bufferCache[fragmentID] { return cached }

        guard let fragInfo = manifest?.fragments[fragmentID] else {
            #if DEBUG
            print("FragmentAnnouncer: unknown fragment '\(fragmentID)'")
            #endif
            return nil
        }

        let filename = fragInfo.filename.replacingOccurrences(of: ".m4a", with: "")
        let urlCandidates: [URL?] = [
            Bundle.main.url(forResource: filename, withExtension: "m4a", subdirectory: "AudioFragments"),
            Bundle.main.url(forResource: filename, withExtension: "m4a"),
            Bundle.main.resourceURL?.appendingPathComponent("AudioFragments/\(fragInfo.filename)")
        ]
        guard let url = urlCandidates.compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            #if DEBUG
            print("FragmentAnnouncer: file not found for '\(fragmentID)'")
            #endif
            return nil
        }

        do {
            let file = try AVAudioFile(forReading: url)
            guard let raw = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat,
                frameCapacity: AVAudioFrameCount(file.length)
            ) else { return nil }
            try file.read(into: raw)
            // Convert every clip into the engine's mono 44.1k format so gaps don't click/static.
            let converted = convertToPlaybackFormat(raw) ?? raw
            bufferCache[fragmentID] = converted
            return converted
        } catch {
            #if DEBUG
            print("FragmentAnnouncer: buffer decode error for '\(fragmentID)' — \(error)")
            #endif
            return nil
        }
    }

    private func convertToPlaybackFormat(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let target = playbackFormat else { return nil }
        if buffer.format == target { return buffer }
        guard let converter = AVAudioConverter(from: buffer.format, to: target) else { return nil }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let outFrames = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: outFrames) else { return nil }
        var error: NSError?
        // Class box avoids Swift 6 concurrent capture of `var consumed`.
        final class Flag { var done = false }
        let flag = Flag()
        let inputBlock: AVAudioConverterInputBlock = { _, status in
            if flag.done {
                status.pointee = .noDataNow
                return nil
            }
            flag.done = true
            status.pointee = .haveData
            return buffer
        }
        converter.convert(to: out, error: &error, withInputFrom: inputBlock)
        if let error {
            #if DEBUG
            print("FragmentAnnouncer: convert error — \(error)")
            #endif
            return nil
        }
        return out
    }

    // MARK: - Scheduling

    private func scheduleSequence(_ fragmentIDs: [String]) {
        // Validate spoken buffers **before** ducking so a missing pack never leaves music low.
        var spokenBuffers: [AVAudioPCMBuffer] = []
        var missing: [String] = []
        for id in fragmentIDs {
            if let buf = buffer(for: id) {
                spokenBuffers.append(buf)
            } else {
                missing.append(id)
                #if DEBUG
                print("FragmentAnnouncer: missing buffer for '\(id)' — skipping")
                #endif
            }
        }
        if !missing.isEmpty {
            Self.log.error("missing fragments \(missing.joined(separator: ","), privacy: .public) of \(fragmentIDs.count, privacy: .public) requested")
        }

        guard !spokenBuffers.isEmpty else {
            #if DEBUG
            print("FragmentAnnouncer: silent-abort (no spoken buffers) — no duck")
            #endif
            // Interrupt path may have cancelled prior speech with restoreMusic: false —
            // restore volume so we never leave a silent duck.
            unduckMusic()
            isPlaying = false
            return
        }

        // Session first, then engine — never start the graph without an active session.
        // RunTracker already delays begin cue ~0.9s so music can settle before this runs.
        var sessionOK = activateDuckSession()
        ensureEngineRunning()
        if !sessionOK || !engine.isRunning {
            sessionOK = activateDuckSession()
            ensureEngineRunning()
        }

        var buffers: [AVAudioPCMBuffer] = []
        // Lead-in silence after session flip (removes static before first word).
        if let fmt = playbackFormat ?? spokenBuffers.first?.format,
           let lead = makeSilenceBuffer(seconds: Self.leadInSilenceSeconds, format: fmt) {
            buffers.append(lead)
        }

        for (index, buf) in spokenBuffers.enumerated() {
            buffers.append(buf)
            if index < spokenBuffers.count - 1 {
                let gap = makeSilenceBuffer(seconds: Self.silenceGapSeconds, format: buf.format)
                    ?? silenceBuffer
                if let gap { buffers.append(gap) }
            }
        }

        guard sessionOK, engine.isRunning else {
            #if DEBUG
            print("FragmentAnnouncer: silent-abort audio graph not ready — unduck sessionOK=\(sessionOK) engine=\(engine.isRunning)")
            #endif
            unduckMusic()
            isPlaying = false
            return
        }
        #if DEBUG
        print("FragmentAnnouncer: playing \(fragmentIDs.count) fragments: \(fragmentIDs.prefix(6).joined(separator: ","))\(fragmentIDs.count > 6 ? "…" : "")")
        #endif

        playbackGeneration &+= 1
        let generation = playbackGeneration
        isPlaying = true

        playerNode.stop()
        playerNode.reset()
        // Faster than natural Neural2; slight pitch rise is acceptable for coach brevity.
        playerNode.rate = Self.speechPlaybackRate

        var totalFrames: AVAudioFrameCount = 0
        for (index, buf) in buffers.enumerated() {
            totalFrames += buf.frameLength
            let isLast = index == buffers.count - 1
            if isLast {
                // Completion-driven unduck — reliable end of full milestone package.
                playerNode.scheduleBuffer(buf, at: nil, options: []) { [weak self] in
                    Task { @MainActor in
                        guard let self else { return }
                        guard self.playbackGeneration == generation else { return }
                        // Tail so the last phoneme isn't cut / unduck isn't premature.
                        try? await Task.sleep(nanoseconds: 280_000_000)
                        guard self.playbackGeneration == generation else { return }
                        self.unduckTask?.cancel()
                        self.isPlaying = false
                        self.playerNode.rate = 1.0
                        self.unduckMusic()
                        #if DEBUG
                        print("FragmentAnnouncer: last-buffer complete (gen \(generation)) — unducked")
                        #endif
                    }
                }
            } else {
                playerNode.scheduleBuffer(buf, at: nil, options: [])
            }
        }

        if engine.isRunning {
            playerNode.play()
        } else {
            #if DEBUG
            print("FragmentAnnouncer: silent-abort refused play — engine stopped after schedule (unduck)")
            #endif
            isPlaying = false
            playerNode.rate = 1.0
            unduckMusic()
            return
        }

        let sampleRate = buffers.first?.format.sampleRate ?? Self.sampleRate
        // Safety net only: natural duration (do NOT / rate — that unducked at "pace").
        // Completion handler above is primary; this fires later if completion never runs.
        let naturalDuration = Double(totalFrames) / sampleRate
        let safetyDuration = naturalDuration + 0.75

        unduckTask?.cancel()
        unduckTask = Task { @MainActor [weak self] in
            let ns = UInt64(max(0.5, safetyDuration) * 1_000_000_000)
            try? await Task.sleep(nanoseconds: ns)
            guard let self, !Task.isCancelled else { return }
            guard self.playbackGeneration == generation else { return }
            guard self.isPlaying else { return } // already unducked via completion
            self.isPlaying = false
            self.playerNode.rate = 1.0
            self.unduckMusic()
            #if DEBUG
            print("FragmentAnnouncer: safety unduck (gen \(generation), \(String(format: "%.2f", safetyDuration))s) — unducked")
            #endif
        }
    }

    private func ensureEngineRunning() {
        if engine.isRunning { return }
        do {
            // Prepare then start so the first buffers don't hit a cold IO cycle.
            engine.prepare()
            try engine.start()
        } catch {
            #if DEBUG
            print("FragmentAnnouncer: restart engine failed — \(error)")
            #endif
            _ = activateDuckSession()
            do {
                engine.prepare()
                try engine.start()
            } catch {
                #if DEBUG
                print("FragmentAnnouncer: engine start second try failed — \(error)")
                #endif
            }
        }
    }

    private func cancelCurrent(restoreMusic: Bool) {
        playbackGeneration &+= 1
        unduckTask?.cancel()
        unduckTask = nil
        playerNode.stop()
        isPlaying = false
        if restoreMusic {
            unduckMusic()
        }
    }

    // MARK: - Helpers

    private func makeSilenceBuffer(seconds: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frameCount = AVAudioFrameCount(seconds * format.sampleRate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
            return nil
        }
        buf.frameLength = frameCount
        return buf
    }

    private var fallbackSynths: [AVSpeechSynthesizer] = []
}

// MARK: - AnnouncementCategory (debounce buckets)

enum AnnouncementCategory: String, Hashable {
    case pace
    case distance
    case elapsedTime
    case milestone
}

// MARK: - Manifest Decodable

private struct FragmentManifest: Decodable {
    let version: Int
    let voice: String
    let sampleRateHz: Int
    let fragments: [String: FragmentEntry]

    struct FragmentEntry: Decodable {
        let filename: String
        let durationMs: Int
    }
}
