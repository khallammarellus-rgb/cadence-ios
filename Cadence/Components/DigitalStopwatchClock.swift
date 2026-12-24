import SwiftUI
import UIKit

/// Classic 7-segment LCD stopwatch (DSEG) — continuous rolling digits, no glow/transition.
/// Format always uses colons between echelons with padding: `00 : 00 : 00` (+ optional ` . 00` cs).
struct DigitalStopwatchClock: View {
    /// Elapsed seconds including fractional part (centiseconds roll when live).
    let elapsedSeconds: TimeInterval
    var size: CGFloat = 36
    /// Always show hours : minutes : seconds (00 : 00 : 00).
    var alwaysShowHours: Bool = true
    /// When true, show centiseconds: `00 : 00 : 00 . 00`
    var showsCentiseconds: Bool = true
    var color: Color = .white
    /// Extra horizontal space around each colon (user preference).
    var colonPadding: CGFloat = 5

    var body: some View {
        // Build as HStack so colon padding is real layout space (not just string spaces
        // that DSEG may collapse or render poorly).
        HStack(spacing: 0) {
            digitGroup(hours)
            colon
            digitGroup(minutes)
            colon
            digitGroup(seconds)
            if showsCentiseconds {
                Text(" . ")
                    .font(digitalFont(size: size * 0.85))
                    .foregroundStyle(color.opacity(0.9))
                digitGroup(centiseconds, widthHint: 2)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.45)
        .contentTransition(.identity)
        .transaction { $0.animation = nil }
        .animation(nil, value: hours + minutes + seconds + centiseconds)
    }

    private var hours: String {
        String(format: "%02d", Int(max(0, elapsedSeconds)) / 3600)
    }

    private var minutes: String {
        String(format: "%02d", (Int(max(0, elapsedSeconds)) % 3600) / 60)
    }

    private var seconds: String {
        String(format: "%02d", Int(max(0, elapsedSeconds)) % 60)
    }

    private var centiseconds: String {
        String(format: "%02d", Int((max(0, elapsedSeconds).truncatingRemainder(dividingBy: 1)) * 100))
    }

    private var colon: some View {
        Text(":")
            .font(digitalFont(size: size))
            .foregroundStyle(color)
            .padding(.horizontal, colonPadding)
    }

    private func digitGroup(_ text: String, widthHint: Int = 2) -> some View {
        Text(text)
            .font(digitalFont(size: size))
            .foregroundStyle(color)
            .monospacedDigit()
            // Stable width so digits don't jiggle as they roll.
            .frame(minWidth: size * 0.55 * CGFloat(widthHint), alignment: .center)
    }

    /// Plain string form for Live Activity / compact trailing (spaces around colons).
    static func formatPadded(
        _ seconds: TimeInterval,
        showsCentiseconds: Bool = false
    ) -> String {
        let total = max(0, seconds)
        let h = Int(total) / 3600
        let m = (Int(total) % 3600) / 60
        let s = Int(total) % 60
        if showsCentiseconds {
            let cs = Int((total.truncatingRemainder(dividingBy: 1)) * 100)
            return String(format: "%02d : %02d : %02d . %02d", h, m, s, cs)
        }
        return String(format: "%02d : %02d : %02d", h, m, s)
    }

    /// 7-segment DSEG; falls back to monospaced system if font missing.
    static func digitalFont(size: CGFloat) -> Font {
        let candidates = [
            "DSEG7Classic-Bold",
            "DSEG7 Classic",
            "DSEG7 Classic Bold"
        ]
        for name in candidates {
            if UIFont(name: name, size: size) != nil {
                return .custom(name, size: size)
            }
        }
        return .system(size: size, weight: .bold, design: .monospaced)
    }

    private func digitalFont(size: CGFloat) -> Font {
        Self.digitalFont(size: size)
    }
}

/// Timeline-driven live stopwatch that computes elapsed wall-clock time each frame
/// so digits roll continuously (Apple Clock style), independent of @Published cadence.
struct LiveDigitalStopwatch: View {
    let isActive: Bool
    let isPaused: Bool
    /// Wall-clock start of the workout.
    let startDate: Date
    /// Total time spent paused before the current pause (if any).
    let pausedAccumulated: TimeInterval
    /// When the current pause began (nil if running).
    let pauseBeganAt: Date?
    var size: CGFloat = 36
    var showsCentiseconds: Bool = true
    var color: Color = .white
    var colonPadding: CGFloat = 5

    var body: some View {
        // ~30 Hz is enough for smooth centiseconds without thrashing the UI.
        TimelineView(.periodic(from: .now, by: showsCentiseconds ? 0.03 : 0.2)) { context in
            DigitalStopwatchClock(
                elapsedSeconds: elapsed(at: context.date),
                size: size,
                alwaysShowHours: true,
                showsCentiseconds: showsCentiseconds,
                color: color,
                colonPadding: colonPadding
            )
        }
    }

    private func elapsed(at now: Date) -> TimeInterval {
        guard isActive else { return 0 }
        if isPaused, let pauseBeganAt {
            return max(0, pauseBeganAt.timeIntervalSince(startDate) - pausedAccumulated)
        }
        return max(0, now.timeIntervalSince(startDate) - pausedAccumulated)
    }
}
