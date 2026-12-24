import Foundation
import SwiftData

/// User-saved workout template (from a completed session or built in Set Workout).
@Model
final class SavedWorkout: Identifiable {
    var id: UUID
    var title: String
    var createdAt: Date
    var authorDisplayName: String
    var sourceSessionID: UUID?
    var modeRaw: String
    /// Encoded HIITSegment list + key config fields as JSON.
    var configJSON: String
    var sharedFromUser: String?

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = .now,
        authorDisplayName: String,
        sourceSessionID: UUID? = nil,
        mode: RunMode,
        configJSON: String,
        sharedFromUser: String? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.authorDisplayName = authorDisplayName
        self.sourceSessionID = sourceSessionID
        self.modeRaw = mode.rawValue
        self.configJSON = configJSON
        self.sharedFromUser = sharedFromUser
    }

    var mode: RunMode {
        RunMode(rawValue: modeRaw) ?? .hiit
    }

    /// Planned template (segments + rounds), never run performance.
    var workoutTemplate: HIITWorkoutTemplate? {
        HIITWorkoutTemplate.decode(from: configJSON)
    }

    /// A `cadence://workout/…` link another Cadence user can open. Older saves go out as format v2.
    var shareLink: URL? {
        shareSpec.flatMap(WorkoutShare.link(for:))
    }

    /// What goes out when this workout is shared (a link or a unit's workout board): format v2, credited to its author.
    var shareSpec: WorkoutSpec? {
        let fromTemplate = workoutTemplate.map { WorkoutSpec(template: $0, title: title) }
        guard var spec = WorkoutSpec.decode(from: configJSON) ?? fromTemplate else { return nil }
        spec.title = title
        spec.source = WorkoutSource(kind: .shared, author: authorDisplayName)
        return spec
    }

    /// Plain-text body for Messages / share sheet.
    func plainTextShareBody() -> String {
        var lines: [String] = []
        lines.append(title)
        lines.append("by \(authorDisplayName) · \(createdAt.formatted(date: .abbreviated, time: .shortened))")
        lines.append("Mode: \(mode.displayName)")
        lines.append("")
        if let spec = WorkoutSpec.decode(from: configJSON) {
            lines.append(contentsOf: spec.planLines())
        } else if let template = workoutTemplate {
            lines.append(contentsOf: template.planLines())
        } else {
            lines.append(configJSON)
        }
        return lines.joined(separator: "\n")
    }
}
