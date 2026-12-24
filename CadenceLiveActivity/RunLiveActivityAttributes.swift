import ActivityKit
import Foundation

// IMPORTANT: This file is a *mirror* of Cadence/Shared/RunLiveActivityAttributes.swift.
// Keep ContentState fields identical so ActivityKit can decode updates from the app.
// (Both targets compile their own copy — standard Apple Live Activity pattern.)

enum LiveActivityCenterInteraction: String, Codable, Hashable {
    case none
    case markLap
    case completeHIIT
}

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
    /// Service branch raw value for palette / watermark (must match app target).
    public var branchRaw: String
    /// "cadence" when the app wears the CADENCE brand skin; nil for the service skin.
    /// Optional so activities started by an older build still decode.
    public var skinRaw: String? = nil
}
