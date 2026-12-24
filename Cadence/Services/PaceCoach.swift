import AVFoundation
import Foundation
import OSLog

// MARK: - PaceCoach
//
// Coaching is **Neural2 offline fragments** via FragmentAnnouncer (product choice 2026-08-04).
// System AVSpeech (Samantha / Eloquence / Reed, etc.) was tried and rejected for quality.
// HIIT/Fartlek free-text segment titles still use a short system utterance (no fragment pack).
// Production later: voice-actor pack can replace Neural2 assets without changing this API.

@MainActor
final class PaceCoach {

    private static let log = Logger(subsystem: "com.cadence.app", category: "PaceCoach")
    private let announcer = FragmentAnnouncer()
    /// Retained for HIIT/Fartlek segment titles (no Neural2 pack for free-text names).
    private let segmentSpeechSynthesizer = AVSpeechSynthesizer()

    /// True while Neural2 fragments are actively playing (for begin-cue retry).
    var isAnnouncerPlaying: Bool { announcer.isCurrentlyPlaying }

    /// True when the Neural2 offline pack is loaded.
    var isFragmentPackAvailable: Bool { announcer.isAvailable }

    init() {}

    /// Warm audio engine + fragment buffers before Begin.
    func prewarmVoice() {
        announcer.prewarm()
        if !announcer.isAvailable {
            Self.log.error("Neural2 fragment pack unavailable after prewarm")
        } else {
            Self.log.notice("PaceCoach: Neural2 fragment pack ready")
        }
    }

    /// Ad-hoc coaching line. Prefer Neural2 fragments; free text without a map is skipped.
    func speak(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if announcer.isAvailable, let ids = Self.fragmentIDs(forSpokenText: text) {
            announcer.announce(ids, priority: .interrupt)
            return
        }
        Self.log.notice("Neural2: skipped free-text TTS for “\(text, privacy: .public)”")
    }

    /// Mid-run **milestone** package: Distance / Time / Pace (average since start).
    /// Product: milestones are **not** coaching — never gated by `coachingEnabled`.
    /// Content controlled by announceDistance / announceTime / announcePace toggles.
    /// Pace Coach is a separate feature (target-pace nudges) and does not replace this package.
    /// - Parameters:
    ///   - distanceMeters: Live total for average pace (true GPS so far).
    ///   - spokenDistanceMeters: Clean interval boundary for the distance words (e.g. 0.25 mi).
    ///     Defaults to `distanceMeters` when nil.
    func announceMilestone(
        settings: RunSettings,
        distanceMeters: Double,
        elapsedSeconds: TimeInterval,
        unit: DistanceUnit,
        spokenDistanceMeters: Double? = nil
    ) {
        let spokenMeters = spokenDistanceMeters ?? distanceMeters
        let averagePace = averagePaceSecondsPerMile(
            distanceMeters: distanceMeters,
            elapsedSeconds: elapsedSeconds
        )

        let fragUnit = fragmentUnit(from: unit)
        var ids: [String] = []

        if settings.announceDistance {
            let distanceValue = unit == .miles
                ? spokenMeters / 1609.34
                : spokenMeters / 1000.0
            ids += AnnouncementBuilder.sayDistance(distanceValue, unit: fragUnit)
        }

        if settings.announceTime {
            ids += AnnouncementBuilder.sayElapsedTime(totalSeconds: Int(elapsedSeconds))
        }

        if settings.announcePace, let pace = averagePace {
            let mins = Int(pace) / 60
            let secs = Int(pace) % 60
            ids += AnnouncementBuilder.sayPace(minutes: mins, seconds: secs, unit: fragUnit)
        }

        if ids.isEmpty {
            let distanceValue = unit == .miles
                ? spokenMeters / 1609.34
                : spokenMeters / 1000.0
            ids += AnnouncementBuilder.sayDistance(distanceValue, unit: fragUnit)
        }

        Self.log.notice("PaceCoach: milestone fragments=\(ids.count, privacy: .public) spoken=\(spokenMeters, privacy: .public)m live=\(distanceMeters, privacy: .public)m")
        announceFragmentIDs(ids, category: .milestone)
    }

    /// Segment / exercise change for HIIT & Fartlek.
    /// Free-text titles have no Neural2 pack — short system utterance only (no “Beginning Workout” prepend).
    func announceSegmentChange(title: String) {
        let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        // Prefer a Neural2 lifecycle-neutral cue only when the title maps to a known pack stem.
        // Never speak phrase_beginning_run on segment change (that is start-of-workout only).
        speakSegmentTitle(cleaned)
    }

    func announceHIITTransition(isRunPhase: Bool, round: Int, totalRounds: Int) {
        _ = round
        _ = totalRounds
        announceSegmentChange(title: isRunPhase ? "Pace" : "Rest")
    }

    /// Completed lap: “Lap N done” + split distance (no time/pace — distinct from milestones).
    func announceLapComplete(
        lapNumber: Int,
        distanceMeters: Double,
        durationSeconds: TimeInterval,
        settings: RunSettings
    ) {
        _ = durationSeconds
        guard lapNumber > 0 else { return }
        var ids = AnnouncementBuilder.sayLapDone(lapNumber: lapNumber)
        // Split length for consistency feedback between laps.
        let meters = max(distanceMeters, 1)
        let unit = settings.distanceUnit
        let fragUnit = fragmentUnit(from: unit)
        let spoken = unit == .miles ? meters / 1609.34 : meters / 1000.0
        ids += AnnouncementBuilder.sayDistance(spoken, unit: fragUnit)
        Self.log.notice(
            "PaceCoach: lap \(lapNumber, privacy: .public) done + distance Neural2 dist=\(meters, privacy: .public)m"
        )
        announceFragmentIDs(ids, category: .milestone)
    }

    /// Legacy entry — prefer `announceLapComplete` with split metrics.
    func announceLapCount(_ lapNumber: Int) {
        announceLapComplete(
            lapNumber: lapNumber,
            distanceMeters: 0,
            durationSeconds: 0,
            settings: RunSettings()
        )
    }

    /// On-demand stats at current position (Action Button / Siri). Does not advance milestone watermark.
    /// Same Distance / Time / Pace package as milestones; caller must not bump `lastMilestoneAnnounced`.
    func announceOnDemandStats(
        settings: RunSettings,
        distanceMeters: Double,
        elapsedSeconds: TimeInterval,
        unit: DistanceUnit
    ) {
        announceMilestone(
            settings: settings,
            distanceMeters: distanceMeters,
            elapsedSeconds: elapsedSeconds,
            unit: unit,
            spokenDistanceMeters: distanceMeters
        )
        Self.log.notice("PaceCoach: on-demand stats dist=\(distanceMeters, privacy: .public)m t=\(elapsedSeconds, privacy: .public)s")
    }

    private func speakSegmentTitle(_ title: String) {
        let utterance = AVSpeechUtterance(string: title)
        // Prefer enhanced/premium en-US if present; still only for HIIT free-text (no pack).
        utterance.voice = Self.bestSegmentVoice() ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.95
        // Duck via the same session path as Neural2 so unduck is consistent.
        MusicFadeController.shared.duckMusic(for: 2.0)
        segmentSpeechSynthesizer.speak(utterance)
        Self.log.notice("Segment voice (HIIT free-text): \(title, privacy: .public)")
    }

    private static func bestSegmentVoice() -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.lowercased().hasPrefix("en-us")
        }
        return voices
            .filter { !$0.name.lowercased().contains("samantha") || $0.quality.rawValue >= 2 }
            .sorted { $0.quality.rawValue > $1.quality.rawValue }
            .first
    }

    func announceRunComplete() {
        if announcer.isAvailable {
            announcer.announceRunComplete()
        } else {
            Self.log.notice("Neural2: run complete fragments unavailable")
        }
    }

    func announceBeginningRun() {
        if announcer.isAvailable {
            Self.log.notice("PaceCoach: announce beginning run (Neural2)")
            announcer.announceBeginningRun()
        } else {
            Self.log.notice("Neural2: beginning-run fragments unavailable")
        }
    }

    func announceRunPaused() {
        if announcer.isAvailable {
            announcer.announceRunPaused()
        } else {
            Self.log.notice("Neural2: pause fragments unavailable")
        }
    }

    func announceRunResumed(autoPauseOff: Bool = false) {
        if announcer.isAvailable {
            announcer.announceRunResumed(autoPauseOff: autoPauseOff)
        } else {
            Self.log.notice("Neural2: resume fragments unavailable")
        }
    }

    func announceHalfwayMark() {
        if announcer.isAvailable {
            announcer.announce(AnnouncementBuilder.halfwayMark, priority: .interrupt)
        } else {
            Self.log.notice("Neural2: halfway fragments unavailable")
        }
    }

    func announceDistanceGoal(distanceMeters: Double, unit: DistanceUnit) {
        let value = unit == .miles ? distanceMeters / 1609.34 : distanceMeters / 1000.0
        let fragUnit = fragmentUnit(from: unit)
        let ids = AnnouncementBuilder.sayDistanceGoal(value, unit: fragUnit)
        announceFragmentIDs(ids)
    }

    func announceTimeGoal(totalSeconds: TimeInterval) {
        let secs = Int(totalSeconds)
        let ids = AnnouncementBuilder.sayTimeGoal(totalSeconds: secs)
        announceFragmentIDs(ids)
    }

    /// Kudos disabled (product preference: begin / milestones / end only).
    func announceAnalysisKudos(isMarine: Bool) {
        _ = isMarine
    }

    /// Settings “Test coaching voice” — Neural2 beginning phrase.
    func announceTestVoice() {
        if announcer.isAvailable {
            announcer.announceBeginningRun()
        } else {
            Self.log.warning("Neural2 fragments not bundled — test voice silent")
        }
    }

    /// Restore music after coach speech / end of workout.
    /// Single teardown path — never double setActive(false).
    func restoreMusic(releaseSession: Bool = false) {
        if releaseSession {
            // Ordered: unduck + stop engine + one deactivate (inside announcer).
            announcer.forceUnduck(releaseSession: true)
            // Nudge Apple Music / system player after we release ownership.
            MusicFadeController.shared.restoreSystemMusicAfterWorkout()
        } else {
            announcer.forceUnduck(releaseSession: false)
            MusicFadeController.shared.endSpeechDuck()
        }
    }

    /// True while Neural2 is still speaking (end-of-run waits for this).
    var isSpeaking: Bool { announcer.isSpeaking }

    // MARK: - Private

    private func announceFragmentIDs(_ ids: [String], category: AnnouncementCategory = .milestone) {
        guard !ids.isEmpty else { return }
        if announcer.isAvailable {
            announcer.announce(ids, priority: .interrupt, category: category)
        } else {
            Self.log.notice("Neural2: fragments unavailable for \(ids.joined(separator: ","), privacy: .public)")
        }
    }

    private func averagePaceSecondsPerMile(
        distanceMeters: Double,
        elapsedSeconds: TimeInterval
    ) -> TimeInterval? {
        guard distanceMeters > 10, elapsedSeconds > 1 else { return nil }
        return elapsedSeconds / (distanceMeters / 1609.34)
    }

    private func fragmentUnit(from unit: DistanceUnit) -> FragmentDistanceUnit {
        unit == .miles ? .miles : .kilometers
    }

    private static func fragmentIDs(forSpokenText text: String) -> [String]? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if t.hasPrefix("lap "), t.contains("complete") { return nil }
        if t.contains("first lap") { return nil }
        return nil
    }
}
