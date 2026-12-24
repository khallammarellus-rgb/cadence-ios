import Foundation

struct TrainingPlanDay: Identifiable, Hashable, Codable {
    let id: UUID
    let dayNumber: Int
    let label: String
    let isRestDay: Bool
    let workoutID: UUID?
    let notes: String?

    init(
        id: UUID = UUID(),
        dayNumber: Int,
        label: String,
        isRestDay: Bool = false,
        workoutID: UUID? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.dayNumber = dayNumber
        self.label = label
        self.isRestDay = isRestDay
        self.workoutID = workoutID
        self.notes = notes
    }
}