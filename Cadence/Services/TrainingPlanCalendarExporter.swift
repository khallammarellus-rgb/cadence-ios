import EventKit
import Foundation

enum TrainingPlanCalendarExporter {
    static func addPlanToCalendar(
        plan: MediaItem,
        workouts: [MediaItem],
        startDate: Date = .now
    ) async throws -> Int {
        let store = EKEventStore()
        let granted = try await store.requestWriteOnlyAccessToEvents()
        guard granted else {
            throw CalendarExportError.accessDenied
        }

        guard let days = plan.trainingPlanDays else { return 0 }
        let calendar = Calendar.current
        var added = 0

        for day in days {
            guard let dayDate = calendar.date(byAdding: .day, value: day.dayNumber - 1, to: startDate) else { continue }
            let event = EKEvent(eventStore: store)
            event.calendar = store.defaultCalendarForNewEvents

            if day.isRestDay {
                event.title = "\(plan.title) — \(day.label): Rest"
                event.notes = day.notes ?? "Rest day"
                event.isAllDay = true
                event.startDate = calendar.startOfDay(for: dayDate)
                event.endDate = event.startDate
            } else if let workoutID = day.workoutID,
                      let workout = workouts.first(where: { $0.id == workoutID }) {
                event.title = "\(plan.title) — \(day.label): \(workout.title)"
                event.notes = workout.summary
                event.startDate = calendar.date(bySettingHour: 6, minute: 0, second: 0, of: dayDate) ?? dayDate
                event.endDate = event.startDate.addingTimeInterval(workout.durationSeconds ?? 45 * 60)
            } else {
                continue
            }

            try store.save(event, span: .thisEvent)
            added += 1
        }

        return added
    }
}

enum CalendarExportError: LocalizedError {
    case accessDenied

    var errorDescription: String? {
        switch self {
        case .accessDenied: "Calendar access was denied. Enable it in Settings to add plan workouts."
        }
    }
}