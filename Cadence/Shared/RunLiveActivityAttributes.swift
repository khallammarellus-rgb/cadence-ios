import ActivityKit
import Foundation

/// Center control interaction raw values (encoded in ContentState).
/// Must stay in sync with CadenceLiveActivity extension.
enum LiveActivityCenterInteraction: String, Codable, Hashable {
    case none
    case markLap
    case completeHIIT
}

/// Shared ActivityAttributes for the main app target.
/// Intent types live ONLY in the Live Activity extension (duplicate AppIntent
/// symbols in both targets have blanked the lock-screen UI on device).
///
/// ContentState is intentionally slim — only fields the lock-screen / Island UI reads.
struct RunLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var paceLabel: String
        public var modeLabel: String
        public var lapLabel: String
        public var distanceDisplay: String
        public var hiitCanCompleteStep: Bool
        public var hiitNextSegmentTitle: String?
        public var countdownLabel: String?
        public var isPaused: Bool
        public var primaryStatLabel: String
        public var primaryStatValue: String
        public var centerDisplayValue: String
        public var centerCaption: String
        public var centerInteractionRaw: String
        /// When true, lock-screen Live Activity shows emergency 911 control.
        public var showEmergencyButton: Bool
    }

    public var runModeName: String
    public var runModeRaw: String
    /// Service branch raw value for palette / watermark (see ServiceBranch).
    public var branchRaw: String
    /// "cadence" when the app wears the CADENCE brand skin; nil for the service skin.
    /// Optional so activities started by an older build still decode.
    public var skinRaw: String? = nil
}
