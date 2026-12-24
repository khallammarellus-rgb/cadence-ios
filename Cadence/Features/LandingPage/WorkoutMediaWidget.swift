import SwiftData
import SwiftUI

/// Landing's audio chip: pick a coached run or a podcast; once one is chosen the chip names it,
/// and the menu can clear it.
struct WorkoutMediaWidget: View {
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @Query private var profiles: [UserProfile]
    @StateObject private var library = MediaLibraryStore.shared

    @Binding var showPodcastPicker: Bool
    @Binding var showCoachedPicker: Bool

    private var profile: UserProfile? { profiles.first }

    private var feedService: MediaFeedService {
        MediaFeedService(
            userType: profile?.userType ?? .civilian,
            isAdult: profile?.isAdult ?? true
        )
    }

    var body: some View {
        let selected = selectedMedia
        Menu {
            Button {
                withAnimation(.easeInOut(duration: 0.28)) { showCoachedPicker = true }
            } label: {
                Label("Coached Run", systemImage: "figure.run")
            }
            Button {
                withAnimation(.easeInOut(duration: 0.28)) { showPodcastPicker = true }
            } label: {
                Label(runConfiguration.configuration.runWithPodcast ? "Change Podcast" : "Podcast", systemImage: "mic")
            }
            if let selected {
                Divider()
                Button(role: .destructive) {
                    clearMediaSelection()
                } label: {
                    Label("Clear \(selected.kind.title)", systemImage: "xmark.circle")
                }
            }
        } label: {
            LandingChipLabel(
                systemImage: selected?.kind.systemImage ?? "headphones",
                title: selected?.title ?? "Coached · Podcast"
            )
            .minimumScaleFactor(0.85)
            .landingChip(fillsWidth: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(selected.map { "\($0.kind.title): \($0.title)" } ?? "Coached run or podcast")
    }

    private enum MediaKind {
        case coached
        case podcast

        var title: String {
            switch self {
            case .coached: "Coached Run"
            case .podcast: "Podcast"
            }
        }

        var systemImage: String {
            switch self {
            case .coached: "figure.run"
            case .podcast: "mic"
            }
        }
    }

    /// The chosen coached run or podcast, if any (coached wins, as when the run starts).
    private var selectedMedia: (kind: MediaKind, title: String)? {
        if let coachedID = runConfiguration.configuration.coachedWorkoutID,
           let item = findMediaItem(id: coachedID) {
            return (.coached, item.title)
        }
        if runConfiguration.configuration.runWithPodcast,
           let podcastID = runConfiguration.configuration.selectedPodcastID,
           let item = findMediaItem(id: podcastID) {
            return (.podcast, item.title)
        }
        return nil
    }

    private func findMediaItem(id: UUID) -> MediaItem? {
        feedService.allPodcastItems(filters: []).first { $0.id == id }
            ?? feedService.allCoachingItems(filters: [], library: library).first { $0.id == id }
    }

    private func clearMediaSelection() {
        runConfiguration.configuration.workoutTitle = nil
        runConfiguration.configuration.selectedPodcastID = nil
        runConfiguration.configuration.coachedWorkoutID = nil
        runConfiguration.configuration.runWithPodcast = false
    }
}
