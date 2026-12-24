import SwiftData
import SwiftUI

/// One of the user's units, for sending saved workouts and listing what its organizers sent
/// (`OrgWorkoutBoardService`).
struct WorkoutUnit: Identifiable, Equatable {
    let id: UUID
    let name: String
    /// Organizer or co-organizer: may send workouts to the unit.
    let isOrganizer: Bool

    /// The user's units on this iPhone, by name; a unit with any organizer-level membership of theirs counts as theirs
    /// to send to.
    @MainActor
    static func mine(in context: ModelContext, organizations: [Organization]) -> [WorkoutUnit] {
        let names = Dictionary(organizations.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var organizerByID: [UUID: Bool] = [:]
        for membership in OrganizationRepository.shared.myMemberships(in: context) {
            let organizes = membership.role.isOrganizerLevel
            organizerByID[membership.organizationID] = (organizerByID[membership.organizationID] ?? false) || organizes
        }
        let units = organizerByID.compactMap { id, organizes -> WorkoutUnit? in
            guard let name = names[id] else { return nil }
            return WorkoutUnit(id: id, name: name, isOrganizer: organizes)
        }
        return units.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// The name a send goes out under: the user's username, else their name (as saved workouts are credited).
    @MainActor
    static func senderName(in context: ModelContext, fallback: String = "Organizer") -> String {
        var descriptor = FetchDescriptor<UserProfile>()
        descriptor.fetchLimit = 8
        let profiles = (try? context.fetch(descriptor)) ?? []
        guard let me = profiles.first(where: { !$0.isDemoPersona }) else { return fallback }
        return me.username.isEmpty ? me.name : me.username
    }
}

/// "Share to Cadence": the saved workout as a `cadence://workout/…` link.
struct ShareToCadenceLink: View {
    let workout: SavedWorkout

    var body: some View {
        if let link = workout.shareLink {
            ShareLink(item: link, subject: Text(workout.title), message: Text(workout.title)) {
                Label("Share to Cadence", systemImage: "link")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(CadenceSecondaryButtonStyle())
        }
    }
}

/// Saved Workouts: what organizers sent to the user's units and they haven't saved yet. Tap opens the import sheet.
struct UnitWorkoutsSection: View {
    let items: [OrgWorkoutBoardService.Incoming]
    let onOpen: (OrgWorkoutBoardService.Incoming) -> Void

    var body: some View {
        Section("From your units") {
            ForEach(items) { item in
                Button {
                    onOpen(item)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.entry.title)
                            .font(.headline)
                            .foregroundStyle(CadenceTheme.tint)
                        Text("\(item.unitName) · \(item.entry.senderName)")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

/// Saved workout detail, for organizers: send it to each unit they organize, or take it back off.
struct SendToUnitSection: View {
    let workout: SavedWorkout
    let units: [WorkoutUnit]

    @Environment(\.modelContext) private var modelContext
    @ObservedObject private var board = OrgWorkoutBoardService.shared
    @State private var busyUnit: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SEND TO YOUR UNIT")
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
                .tracking(0.8)
                .padding(.top, 8)
            ForEach(units) { unit in
                unitRow(unit)
            }
            if let error = board.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        }
        .onAppear { board.clearError() }
    }

    private func unitRow(_ unit: WorkoutUnit) -> some View {
        let sent = board.mySends[unit.id]?.contains(workout.id) == true
        return Button {
            Task { await toggle(unit, sent: sent) }
        } label: {
            Label(
                sent ? "Sent to \(unit.name) · Take back" : "Send to \(unit.name)",
                systemImage: sent ? "checkmark" : "paperplane"
            )
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(CadenceSecondaryButtonStyle())
        .disabled(busyUnit != nil)
        .opacity(busyUnit == unit.id ? 0.5 : 1)
    }

    private func toggle(_ unit: WorkoutUnit, sent: Bool) async {
        busyUnit = unit.id
        defer { busyUnit = nil }
        if sent {
            _ = await board.withdraw(workoutID: workout.id, from: unit.id)
        } else {
            _ = await board.send(workout, to: unit.id, senderName: WorkoutUnit.senderName(in: modelContext))
        }
    }
}
