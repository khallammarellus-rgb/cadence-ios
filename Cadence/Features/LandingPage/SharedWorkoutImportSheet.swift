import SwiftData
import SwiftUI

/// Opened by a `cadence://workout/…` link: the shared workout's outline and who shared it. Save adds a copy to
/// Saved Workouts.
struct SharedWorkoutImportSheet: View {
    let spec: WorkoutSpec
    /// A unit's workout keeps its id, so Saved Workouts can tell it's been saved.
    var savedID: UUID?
    /// Where it came from, under the author: "From 2nd Platoon · sent by Kurt".
    var note: String?
    let onFinish: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var saved = false

    private var author: String? { spec.source?.author }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(spec.title)
                        .font(.title2.weight(.bold))
                        .foregroundStyle(.white)
                    if let author {
                        Text("Shared by \(author)")
                            .font(.subheadline)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    if let note {
                        Text(note)
                            .font(.subheadline)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }
                    WorkoutPlanList(lines: spec.planLines())
                    Button(saved ? "Saved" : "Save") {
                        save()
                    }
                    .buttonStyle(CadencePrimaryButtonStyle())
                    .frame(maxWidth: .infinity)
                    .disabled(saved)
                }
                .padding(20)
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Shared Workout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(saved ? "Done" : "Cancel", action: onFinish)
                }
            }
        }
    }

    private func save() {
        guard let json = spec.encodedJSON() else { return }
        modelContext.insert(
            SavedWorkout(
                id: savedID ?? UUID(),
                title: spec.title,
                authorDisplayName: author ?? "Shared",
                mode: .hiit,
                configJSON: json,
                sharedFromUser: author
            )
        )
        try? modelContext.save()
        saved = true
    }
}
