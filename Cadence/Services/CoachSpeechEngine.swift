import AVFoundation
import Foundation
import OSLog

// MARK: - CoachSpeechEngine
//
// Interim alpha coaching voice: **one** free high-quality Apple system voice
// (premium / enhanced AVSpeech). Not the private Hey Siri assistant voice.
// Production intent: replace later with a licensed voice-actor pack.
//
// Policy: never auto-pick default Samantha. Prefer premium → enhanced → best other.

@MainActor
final class CoachSpeechEngine: NSObject, AVSpeechSynthesizerDelegate {

    static let shared = CoachSpeechEngine()

    private static let log = Logger(subsystem: "com.cadence.app", category: "CoachSpeech")
    private static var didDumpVoices = false

    private let synthesizer = AVSpeechSynthesizer()
    private var preferredVoice: AVSpeechSynthesisVoice?
    private var unduckTask: Task<Void, Never>?
    private var speechGeneration: UInt64 = 0
    private var isSpeakingFlag = false

    /// Display name of the single coach voice currently selected.
    private(set) var activeVoiceName: String = "—"
    /// Human label: Premium / Enhanced / Standard.
    private(set) var activeVoiceQualityLabel: String = "—"
    /// True when no premium/enhanced en-US voice is installed (user should download one).
    private(set) var needsHighQualityVoiceDownload: Bool = false

    var isCurrentlyPlaying: Bool { isSpeakingFlag || synthesizer.isSpeaking }
    var isAvailable: Bool { true }

    override init() {
        super.init()
        synthesizer.delegate = self
        resolveSingleCoachVoice()
    }

    /// Re-resolve voice (e.g. after user downloads enhanced assets) and log selection.
    func prewarm() {
        resolveSingleCoachVoice()
        Self.log.notice(
            "prewarm voice=\(self.activeVoiceName, privacy: .public) quality=\(self.activeVoiceQualityLabel, privacy: .public) needsDownload=\(self.needsHighQualityVoiceDownload)"
        )
    }

    /// Speak a coaching line with the single coach voice. Interrupts in-flight speech.
    func speak(_ text: String, interrupt: Bool = true) {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        if interrupt {
            cancel(restoreMusic: false)
        } else if isCurrentlyPlaying {
            return
        }

        // Refresh in case user installed a better voice mid-session.
        if preferredVoice == nil || needsHighQualityVoiceDownload {
            resolveSingleCoachVoice()
        }

        speechGeneration &+= 1
        let generation = speechGeneration

        MusicFadeController.shared.beginSpeechDuck()
        isSpeakingFlag = true

        let utterance = AVSpeechUtterance(string: cleaned)
        utterance.voice = preferredVoice ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.92
        utterance.pitchMultiplier = 1.0
        utterance.preUtteranceDelay = 0.08
        utterance.postUtteranceDelay = 0.08
        utterance.volume = 1.0

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 80_000_000)
            guard self.speechGeneration == generation else { return }
            self.synthesizer.speak(utterance)
            Self.log.notice(
                "speak gen=\(generation) voice=\(utterance.voice?.name ?? "?", privacy: .public) “\(cleaned, privacy: .public)”"
            )
        }

        unduckTask?.cancel()
        let estimated = Self.estimateDuration(for: cleaned)
        unduckTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((estimated + 1.5) * 1_000_000_000))
            guard let self, !Task.isCancelled, self.speechGeneration == generation else { return }
            if self.isSpeakingFlag || self.synthesizer.isSpeaking {
                Self.log.notice("safety unduck gen=\(generation)")
                self.finishSpeech(generation: generation)
            }
        }
    }

    func forceUnduck(releaseSession: Bool = false) {
        cancel(restoreMusic: !releaseSession)
        if releaseSession {
            MusicFadeController.shared.releaseAudioSession()
        }
    }

    // MARK: - AVSpeechSynthesizerDelegate

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didFinish utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            finishSpeech(generation: speechGeneration)
        }
    }

    nonisolated func speechSynthesizer(
        _ synthesizer: AVSpeechSynthesizer,
        didCancel utterance: AVSpeechUtterance
    ) {
        Task { @MainActor in
            isSpeakingFlag = false
        }
    }

    // MARK: - Single voice selection

    /// Pick exactly one free high-quality Apple system voice for all coaching.
    private func resolveSingleCoachVoice() {
        Self.dumpVoicesOnceIfNeeded()

        let candidates = Self.englishUSVoices()
        let best = Self.pickBestSingleVoice(from: candidates)
        preferredVoice = best

        if let best {
            activeVoiceName = best.name
            activeVoiceQualityLabel = Self.qualityLabel(best)
            needsHighQualityVoiceDownload = Self.qualityRank(best) < 2
        } else {
            preferredVoice = AVSpeechSynthesisVoice(language: "en-US")
            activeVoiceName = preferredVoice?.name ?? "System"
            activeVoiceQualityLabel = "Standard"
            needsHighQualityVoiceDownload = true
        }
    }

    /// One voice: highest quality available, never default Samantha.
    private static func pickBestSingleVoice(from voices: [AVSpeechSynthesisVoice]) -> AVSpeechSynthesisVoice? {
        guard !voices.isEmpty else { return nil }

        let usable = voices.filter { !isBannedForAutoSelect($0) }
        let pool = usable.isEmpty ? voices : usable

        return pool.max { a, b in
            let ra = qualityRank(a)
            let rb = qualityRank(b)
            if ra != rb { return ra < rb }
            // Stable tie-break: prefer names that tend to sound more natural on device.
            return naturalnessScore(a) < naturalnessScore(b)
        }
    }

    /// Default compact Samantha is banned from auto-select (robotic; user rejected it).
    private static func isBannedForAutoSelect(_ voice: AVSpeechSynthesisVoice) -> Bool {
        let name = voice.name.lowercased()
        let id = voice.identifier.lowercased()
        let isSamantha = name.contains("samantha") || id.contains("samantha")
        return isSamantha && qualityRank(voice) < 2
    }

    private static func englishUSVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter {
            let lang = $0.language.lowercased()
            return lang.hasPrefix("en-us") || lang.hasPrefix("en_us")
        }
    }

    private static func qualityRank(_ voice: AVSpeechSynthesisVoice) -> Int {
        switch voice.quality {
        case .premium: return 3
        case .enhanced: return 2
        case .default: return 1
        @unknown default: return 0
        }
    }

    private static func qualityLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        case .default: return "Standard"
        @unknown default: return "Standard"
        }
    }

    /// Soft preference among equal quality (not a user picker).
    private static func naturalnessScore(_ voice: AVSpeechSynthesisVoice) -> Int {
        let n = voice.name.lowercased()
        let preferred = ["nicky", "aaron", "evan", "nathan", "zoe", "nora", "reed", "tom", "daniel", "susan", "alex"]
        if let idx = preferred.firstIndex(where: { n.contains($0) }) {
            return 100 - idx
        }
        if n.contains("samantha") { return 0 }
        return 10
    }

    private static func dumpVoicesOnceIfNeeded() {
        #if DEBUG
        guard !didDumpVoices else { return }
        didDumpVoices = true
        let list = englishUSVoices()
            .sorted { qualityRank($0) > qualityRank($1) }
            .map { "\($0.name) [\(qualityLabel($0))] id=\($0.identifier)" }
            .joined(separator: " | ")
        log.notice("en-US voices available: \(list, privacy: .public)")
        #endif
    }

    // MARK: - Private playback

    private func cancel(restoreMusic: Bool) {
        unduckTask?.cancel()
        unduckTask = nil
        speechGeneration &+= 1
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        isSpeakingFlag = false
        if restoreMusic {
            MusicFadeController.shared.endSpeechDuck()
        }
    }

    private func finishSpeech(generation: UInt64) {
        guard generation == speechGeneration else { return }
        unduckTask?.cancel()
        unduckTask = nil
        isSpeakingFlag = false
        MusicFadeController.shared.endSpeechDuck()
    }

    private static func estimateDuration(for text: String) -> TimeInterval {
        let chars = Double(text.count)
        return max(1.2, chars / 14.0)
    }
}

// MARK: - Spoken phrase builders (natural language for system TTS)

enum CoachPhrases {
    static func beginningRun() -> String { "Beginning workout." }

    static func runPaused() -> String { "Run paused." }

    static func runResumed() -> String { "Resuming." }

    static func runComplete() -> String { "Run complete." }

    static func halfwayMark() -> String { "Halfway mark." }

    static func segmentStart(_ title: String) -> String {
        "Starting \(title)."
    }

    static func lap(_ number: Int) -> String {
        "Lap \(number)."
    }

    static func testVoice() -> String {
        "Cadence coaching voice is ready."
    }

    /// Mid-run milestone: distance / time / pace as configured.
    static func milestone(
        distanceMeters: Double,
        elapsedSeconds: TimeInterval,
        averagePaceSecondsPerMile: TimeInterval?,
        unit: DistanceUnit,
        announceDistance: Bool,
        announceTime: Bool,
        announcePace: Bool,
        paceOnly: Bool
    ) -> String {
        if paceOnly {
            return pacePhrase(averagePaceSecondsPerMile, unit: unit) ?? "Pace unavailable."
        }

        var parts: [String] = []

        if announceDistance {
            parts.append(distancePhrase(distanceMeters, unit: unit))
        }
        if announceTime {
            parts.append(elapsedPhrase(Int(elapsedSeconds)))
        }
        if announcePace, let pace = averagePaceSecondsPerMile {
            parts.append(pacePhrase(pace, unit: unit) ?? "")
        }

        parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        if parts.isEmpty {
            parts = [distancePhrase(distanceMeters, unit: unit)]
        }

        return parts.joined(separator: ". ") + "."
    }

    static func distanceGoal(distanceMeters: Double, unit: DistanceUnit) -> String {
        let value = distancePhrase(distanceMeters, unit: unit)
        return "Great work. You reached your distance goal of \(value)."
    }

    static func timeGoal(totalSeconds: TimeInterval) -> String {
        "Great work. You hit your goal of \(elapsedPhrase(Int(totalSeconds)))."
    }

    // MARK: Format helpers

    private static func distancePhrase(_ meters: Double, unit: DistanceUnit) -> String {
        switch unit {
        case .miles:
            let miles = meters / 1609.34
            let formatted = formatDistance(miles)
            let label = abs(miles - 1.0) < 0.05 ? "mile" : "miles"
            return "Distance \(formatted) \(label)"
        case .kilometers:
            let km = meters / 1000.0
            let formatted = formatDistance(km)
            let label = abs(km - 1.0) < 0.05 ? "kilometer" : "kilometers"
            return "Distance \(formatted) \(label)"
        }
    }

    private static func formatDistance(_ value: Double) -> String {
        let tenths = Int((value * 10).rounded()) % 10
        if tenths == 0 {
            return "\(Int(value.rounded()))"
        }
        return String(format: "%.1f", value)
    }

    private static func elapsedPhrase(_ totalSeconds: Int) -> String {
        let secs = max(0, totalSeconds)
        let mins = secs / 60
        let rem = secs % 60
        let minLabel = mins == 1 ? "minute" : "minutes"
        let secLabel = rem == 1 ? "second" : "seconds"
        if mins == 0 {
            return "Time \(rem) \(secLabel)"
        }
        if rem == 0 {
            return "Time \(mins) \(minLabel)"
        }
        return "Time \(mins) \(minLabel) \(rem) \(secLabel)"
    }

    private static func pacePhrase(_ paceSecondsPerMile: TimeInterval?, unit: DistanceUnit) -> String? {
        guard let pace = paceSecondsPerMile, pace.isFinite, pace > 0 else { return nil }
        let mins = Int(pace) / 60
        let secs = Int(pace) % 60
        switch unit {
        case .miles:
            return "Average pace \(mins) minutes \(secs) seconds per mile"
        case .kilometers:
            let pacePerKm = pace / 1.60934
            let kmMins = Int(pacePerKm) / 60
            let kmSecs = Int(pacePerKm) % 60
            return "Average pace \(kmMins) minutes \(kmSecs) seconds per kilometer"
        }
    }
}
