import SwiftData
import SwiftUI

struct RunSummaryView: View {
    let session: RunSession
    var allowsDelete: Bool = false
    var onDelete: (() -> Void)?
    @EnvironmentObject private var runSettings: RunSettings
    @Environment(\.modelContext) private var modelContext
    let onDone: () -> Void

    @State private var showDeleteConfirmation = false
    @State private var routeSaveMessage: String?

    var body: some View {
        // Decoded once per render (was 3–4×); the map draws a simplified line with the same start/finish.
        let route = session.route.clCoordinates
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    CadenceRouteMap(
                        coordinates: RouteGeometry.simplified(route, toleranceMeters: 5),
                        presentation: .full
                    )
                    .frame(height: 220)

                    VStack(spacing: 12) {
                        summaryRow("Mode", session.runMode.displayName)
                        summaryRow("Distance", formatDistance(session.distanceMeters))
                        summaryRow("Duration", formatElapsed(session.durationSeconds))
                        if let pace = session.averagePaceSecondsPerMile {
                            summaryRow("Avg Pace", formatPace(pace))
                        }
                        if session.treadmillMode {
                            summaryRow("Surface", "Treadmill")
                        }
                    }
                    .cadenceCard()

                    if !session.lapSplits.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            CadenceTheme.sectionLabel("Lap Splits")
                            ForEach(session.lapSplits) { lap in
                                HStack {
                                    Text("Lap \(lap.lapNumber)")
                                    Spacer()
                                    Text(formatElapsed(lap.durationSeconds))
                                    Text(formatDistance(lap.distanceMeters))
                                        .foregroundStyle(CadenceTheme.mutedText)
                                }
                                .font(.subheadline)
                            }
                        }
                        .cadenceCard()
                    }

                    if route.count >= 2 {
                        Button("Save this route") {
                            if PlannedRoute.saveRecordedRun(session: session, in: modelContext) != nil {
                                routeSaveMessage = "Saved on this iPhone."
                            } else {
                                routeSaveMessage = "No GPS path to save."
                            }
                        }
                        .buttonStyle(CadenceSecondaryButtonStyle())
                        if let url = PlannedRoute.walkingMapsURL(from: route) {
                            ShareLink(
                                item: url,
                                subject: Text("Cadence route"),
                                message: Text("Walking directions. GPS stays on this iPhone.")
                            ) {
                                Text("Share plan")
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(CadenceSecondaryButtonStyle())
                        }
                        if let routeSaveMessage {
                            Text(routeSaveMessage)
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }

                    Button("Done") { onDone() }
                        .buttonStyle(CadencePrimaryButtonStyle())
                        .frame(maxWidth: .infinity)
                }
                .padding()
            }
            .background(CadenceTheme.backgroundGradient)
            .navigationTitle("Run Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if allowsDelete, onDelete != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) {
                            CadenceHaptics.delete()
                            showDeleteConfirmation = true
                        } label: {
                            Image(systemName: "trash")
                        }
                    }
                }
            }
            .alert("Delete this run?", isPresented: $showDeleteConfirmation) {
                Button("Delete", role: .destructive) {
                    CadenceHaptics.delete()
                    onDelete?()
                    onDone()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This run will be permanently removed from your history and stats. This cannot be undone.")
            }
        }
    }

    private func summaryRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(CadenceTheme.mutedText)
            Spacer()
            Text(value).foregroundStyle(.white)
        }
        .font(.subheadline)
    }

    private func formatDistance(_ meters: Double) -> String {
        switch runSettings.distanceUnit {
        case .miles: return String(format: "%.2f mi", meters / 1609.34)
        case .kilometers: return String(format: "%.2f km", meters / 1000)
        }
    }

    private func formatElapsed(_ seconds: TimeInterval) -> String {
        let m = Int(seconds) / 60
        let s = Int(seconds) % 60
        return String(format: "%d:%02d", m, s)
    }

    private func formatPace(_ seconds: TimeInterval) -> String {
        String(format: "%d:%02d /mi", Int(seconds) / 60, Int(seconds) % 60)
    }

}