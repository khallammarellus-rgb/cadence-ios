import SwiftUI

struct DownloadableItem: Identifiable {
    let id = UUID()
    let title: String
    let type: MediaType
    let isDownloaded: Bool
}

struct DownloadsLibraryView: View {
    private let items: [DownloadableItem] = [
        DownloadableItem(title: "Boot Camp 5K", type: .guidedRun, isDownloaded: false),
        DownloadableItem(title: "Earn the Title", type: .podcast, isDownloaded: false),
        DownloadableItem(title: "PME Brief: Leadership", type: .podcast, isDownloaded: false),
        DownloadableItem(title: "Corps History Hour", type: .podcast, isDownloaded: false)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(
                title: "Downloads",
                subtitle: "Save guided runs and podcasts for offline use"
            )

            ForEach(items) { item in
                HStack(spacing: 12) {
                    Image(systemName: icon(for: item.type))
                        .foregroundStyle(CadenceTheme.gold)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.white)
                        Text(item.type == .guidedRun ? "Guided Run" : "Podcast")
                            .font(.caption)
                            .foregroundStyle(CadenceTheme.mutedText)
                    }

                    Spacer()

                    Image(systemName: item.isDownloaded ? "checkmark.icloud.fill" : "icloud.and.arrow.down")
                        .foregroundStyle(item.isDownloaded ? .green : CadenceTheme.mutedText)
                }
                .padding(.vertical, 4)
            }

            Text("Offline downloads arrive in Phase 5.")
                .font(.caption)
                .foregroundStyle(CadenceTheme.mutedText)
        }
        .cadenceCard()
    }

    private func icon(for type: MediaType) -> String {
        switch type {
        case .guidedRun: "figure.run"
        case .trainingPlan: "calendar"
        case .podcast: "mic.fill"
        case .news: "newspaper"
        }
    }
}