import SwiftData
import SwiftUI

struct PodcastPickerMenuView: View {
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @Query private var profiles: [UserProfile]
    let onDismiss: () -> Void

    private var profile: UserProfile? { profiles.first }

    private var feedService: MediaFeedService {
        MediaFeedService(
            userType: profile?.userType ?? .civilian,
            isAdult: profile?.isAdult ?? true
        )
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer(minLength: 0)

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(feedService.allPodcastItems(filters: [])) { item in
                            mediaPickerRow(item) {
                                applyPodcast(item)
                                onDismiss()
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
                .frame(maxHeight: geo.size.height * 0.78)
                .background(menuBackground)
                .overlay(alignment: .top) { header }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Run with Podcast")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
            }
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .background(
            CadenceTheme.charcoal.opacity(0.96)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 20,
                        topTrailingRadius: 20
                    )
                )
        )
    }

    private var menuBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(CadenceTheme.charcoal.opacity(0.96))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(CadenceTheme.scarlet.opacity(0.35), lineWidth: 1)
            )
    }

    private func mediaPickerRow(_ item: MediaItem, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                MediaPickerThumbnail(item: item)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.smallCornerRadius, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if !item.summary.isEmpty {
                        Text(item.summary)
                            .font(.caption2)
                            .foregroundStyle(CadenceTheme.mutedText)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .padding(12)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 24)
        }
        .buttonStyle(.plain)
    }

    private func applyPodcast(_ item: MediaItem) {
        runConfiguration.configuration.runWithPodcast = true
        runConfiguration.configuration.selectedPodcastID = item.id
        runConfiguration.configuration.coachedWorkoutID = nil
        runConfiguration.configuration.workoutTitle = item.title
    }
}

struct CoachedPickerMenuView: View {
    @EnvironmentObject private var runConfiguration: RunConfigurationStore
    @EnvironmentObject private var runSettings: RunSettings
    @Query private var profiles: [UserProfile]
    @StateObject private var library = MediaLibraryStore.shared
    let onDismiss: () -> Void

    private var profile: UserProfile? { profiles.first }

    private var feedService: MediaFeedService {
        MediaFeedService(
            userType: profile?.userType ?? .civilian,
            isAdult: profile?.isAdult ?? true
        )
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                Spacer(minLength: 0)

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        coachedSections
                    }
                    .padding(.bottom, 16)
                }
                .frame(maxHeight: geo.size.height * 0.78)
                .background(menuBackground)
                .overlay(alignment: .top) { header }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    @ViewBuilder
    private var coachedSections: some View {
        let guided = feedService.allCoachingItems(filters: [], library: library)
            .filter { $0.type == .guidedRun }
        let plans = feedService.allCoachingItems(filters: [], library: library)
            .filter { $0.type == .trainingPlan }
        let favorited = guided.filter { library.isFavorited($0) }
        let recommended = guided.filter { $0.isPopular && !library.isFavorited($0) }
        let newest = guided.filter { $0.isNew && !library.isFavorited($0) && !$0.isPopular }

        coachedSection("Favorited", items: favorited)
        coachedSection("Recommended", items: recommended)
        coachedSection("New", items: newest)
        if !plans.isEmpty {
            coachedSection("Plans", items: plans)
        }
    }

    private var header: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text("Coached Run")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(.white)
            }
            Spacer()
            Button(action: onDismiss) {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .buttonStyle(.plain)
        }
        .padding(24)
        .background(
            CadenceTheme.charcoal.opacity(0.96)
                .clipShape(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 20,
                        topTrailingRadius: 20
                    )
                )
        )
    }

    private var menuBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(CadenceTheme.charcoal.opacity(0.96))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(CadenceTheme.scarlet.opacity(0.35), lineWidth: 1)
            )
    }

    @ViewBuilder
    private func coachedSection(_ title: String, items: [MediaItem]) -> some View {
        if !items.isEmpty {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(CadenceTheme.gold)
                .padding(.horizontal, 24)
            VStack(spacing: 8) {
                ForEach(items) { item in
                    mediaPickerRow(item) {
                        applyCoachedWorkout(item)
                        onDismiss()
                    }
                }
            }
        }
    }

    private func mediaPickerRow(_ item: MediaItem, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                MediaPickerThumbnail(item: item)
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: CadenceTheme.smallCornerRadius, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if !item.summary.isEmpty {
                        Text(item.summary)
                            .font(.caption2)
                            .foregroundStyle(CadenceTheme.mutedText)
                            .lineLimit(2)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
            .padding(12)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 24)
        }
        .buttonStyle(.plain)
    }

    private func applyCoachedWorkout(_ item: MediaItem) {
        runConfiguration.configuration = RunActionCoordinator.coachedConfiguration(
            from: item,
            settings: runSettings
        )
    }
}

private struct MediaPickerThumbnail: View {
    let item: MediaItem

    var body: some View {
        if let url = item.thumbnailURL {
            AsyncImage(url: url) { phase in
                if case .success(let image) = phase {
                    image.resizable().scaledToFill()
                } else {
                    symbolThumbnail
                }
            }
        } else {
            symbolThumbnail
        }
    }

    private var symbolThumbnail: some View {
        let tint = item.thumbnailTint == "scarlet" ? CadenceTheme.tint : CadenceTheme.gold
        return ZStack {
            LinearGradient(
                colors: [tint.opacity(0.35), CadenceTheme.navy.opacity(0.9)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: item.thumbnailSymbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(tint.opacity(0.85))
        }
    }
}