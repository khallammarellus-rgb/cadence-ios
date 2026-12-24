import MusicKit
import SwiftUI

/// In-app browser for Apple Music library playlists and songs.
struct AppleMusicBrowserView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var player = AppleMusicPlayerService.shared

    @State private var playlists: [Playlist] = []
    @State private var songs: [Song] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var selectedTab = 0

    var body: some View {
        NavigationStack {
            Group {
                if !player.isAuthorized {
                    ContentUnavailableView {
                        Label("Connect Apple Music", systemImage: "music.note.house")
                    } description: {
                        Text("Authorize Apple Music to browse playlists and favorites in Cadence.")
                    } actions: {
                        Button("Connect") {
                            Task { _ = await player.requestAuthorization() }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                } else if isLoading {
                    ProgressView("Loading library…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError {
                    ContentUnavailableView {
                        Label("Couldn't load library", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(loadError)
                    } actions: {
                        Button("Retry") { Task { await loadLibrary() } }
                    }
                } else {
                    VStack(spacing: 0) {
                        Picker("Section", selection: $selectedTab) {
                            Text("Playlists").tag(0)
                            Text("Songs").tag(1)
                        }
                        .pickerStyle(.segmented)
                        .padding()

                        if selectedTab == 0 {
                            playlistsList
                        } else {
                            songsList
                        }
                    }
                }
            }
            .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
            .navigationTitle("Your Apple Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .foregroundStyle(CadenceTheme.tint)
                }
            }
            .task {
                if player.isAuthorized {
                    await loadLibrary()
                } else {
                    isLoading = false
                }
            }
            .onChange(of: player.isAuthorized) { _, ok in
                if ok { Task { await loadLibrary() } }
            }
        }
    }

    private var playlistsList: some View {
        Group {
            if playlists.isEmpty {
                ContentUnavailableView(
                    "No Playlists",
                    systemImage: "music.note.list",
                    description: Text("Create playlists in the Music app, then pull to refresh.")
                )
            } else {
                List {
                    ForEach(playlists, id: \.id) { playlist in
                        Button {
                            Task {
                                await player.play(playlist: playlist)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                artwork(playlist.artwork)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(playlist.name)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                    if let cur = playlist.curatorName, !cur.isEmpty {
                                        Text(cur)
                                            .font(.caption)
                                            .foregroundStyle(CadenceTheme.mutedText)
                                    }
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(CadenceTheme.tint)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(CadenceTheme.surface.opacity(0.5))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await loadLibrary() }
            }
        }
    }

    private var songsList: some View {
        Group {
            if songs.isEmpty {
                ContentUnavailableView(
                    "No Songs",
                    systemImage: "heart",
                    description: Text("Liked and library songs will show here when available.")
                )
            } else {
                List {
                    ForEach(songs, id: \.id) { song in
                        Button {
                            Task {
                                await player.play(song: song)
                                dismiss()
                            }
                        } label: {
                            HStack(spacing: 12) {
                                artwork(song.artwork)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(song.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(song.artistName)
                                        .font(.caption)
                                        .foregroundStyle(CadenceTheme.mutedText)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(CadenceTheme.tint)
                            }
                            .padding(.vertical, 4)
                        }
                        .listRowBackground(CadenceTheme.surface.opacity(0.5))
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .refreshable { await loadLibrary() }
            }
        }
    }

    @ViewBuilder
    private func artwork(_ artwork: Artwork?) -> some View {
        if let artwork, let url = artwork.url(width: 96, height: 96) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    artPlaceholder
                }
            }
            .frame(width: 48, height: 48)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            artPlaceholder
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private var artPlaceholder: some View {
        ZStack {
            CadenceTheme.navy
            Image(systemName: "music.note")
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private func loadLibrary() async {
        isLoading = true
        loadError = nil
        defer { isLoading = false }

        guard player.isAuthorized else {
            loadError = "Apple Music is not authorized."
            return
        }

        do {
            var playlistRequest = MusicLibraryRequest<Playlist>()
            playlistRequest.limit = 50
            let playlistResponse = try await playlistRequest.response()
            playlists = Array(playlistResponse.items)

            var songRequest = MusicLibraryRequest<Song>()
            songRequest.limit = 50
            let songResponse = try await songRequest.response()
            songs = Array(songResponse.items)
        } catch {
            loadError = error.localizedDescription
            playlists = []
            songs = []
        }
    }
}
