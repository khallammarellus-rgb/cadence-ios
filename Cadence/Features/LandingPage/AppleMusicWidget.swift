import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Landing's music plate: the playing track over a wash of its artwork's color, with play/pause,
/// next and a progress line; otherwise a way in. Tapping opens the Apple Music browser (Spotify as
/// the default player opens Spotify until Apple Music is playing). Long-press keeps the old Music
/// button's actions and Previous.
struct AppleMusicWidget: View {
    @EnvironmentObject private var runSettings: RunSettings
    @ObservedObject private var music = AppleMusicPlayerService.shared
    @State private var showLibrary = false
    /// Darkened mean color of the current artwork.
    @State private var tint: Color?
    /// Playback position when it was last read; the progress line runs on from here.
    @State private var anchor: PlaybackAnchor?

    private var details: MusicNowPlayingDetails { music.details }
    private var hasTrack: Bool { music.isAuthorized && details.hasTrack }
    private var opensSpotify: Bool { runSettings.defaultMusicPlayer == .spotify && !hasTrack }
    /// Changes only with the artwork, so the tint is worked out once per cover.
    private var artworkID: ObjectIdentifier? { details.artwork.map(ObjectIdentifier.init) }

    private var eyebrow: String {
        if hasTrack { return details.isPlaying ? "PLAYING" : "PAUSED" }
        return opensSpotify ? "MUSIC" : "APPLE MUSIC"
    }

    private var title: String {
        if hasTrack { return details.title }
        if opensSpotify { return "Open Spotify" }
        return music.isAuthorized ? "Browse your library" : "Connect Apple Music"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: CadenceTheme.cornerRadius, style: .continuous)
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    cover
                        .frame(width: 52, height: 52)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    labels
                    if !hasTrack {
                        Image(systemName: opensSpotify ? "arrow.up.forward" : "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(width: 44, height: 44)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(hasTrack ? "\(details.title), \(details.artist)" : title)

            if hasTrack {
                transport
            }
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: 68)
        .background {
            shape.fill(CadenceTheme.surface)
            if hasTrack, let tint {
                shape.fill(
                    LinearGradient(
                        stops: [.init(color: tint, location: 0), .init(color: tint.opacity(0), location: 0.6)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            }
        }
        .overlay(alignment: .bottom) {
            if hasTrack, anchor != nil {
                progressLine
            }
        }
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5) }
        .contextMenu { menu }
        .onAppear {
            music.refreshAuthorizationStatus()
            readPosition()
        }
        .onChange(of: positionKey) { _, _ in readPosition() }
        .task(id: artworkID) {
            tint = details.artwork.flatMap(ArtworkTint.color(for:))
        }
        .sheet(isPresented: $showLibrary) {
            AppleMusicBrowserView()
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(eyebrow)
                .font(.system(size: 11, weight: .bold))
                .tracking(1)
                .foregroundStyle(.white.opacity(0.72))
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            if hasTrack, !details.artist.isEmpty {
                Text(details.artist)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            Button {
                CadenceHaptics.lightTap()
                music.togglePlayPause()
            } label: {
                Image(systemName: details.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(.white))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(details.isPlaying ? "Pause" : "Play")

            Button {
                CadenceHaptics.skip()
                music.skipNext()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Next")
        }
    }

    @ViewBuilder
    private var menu: some View {
        if hasTrack {
            Button {
                CadenceHaptics.skip()
                music.skipPrevious()
            } label: {
                Label("Previous Track", systemImage: "backward.fill")
            }
        }
        Button {
            CadenceHaptics.lightTap()
            MusicFadeController.shared.openMusicPlayer(runSettings.defaultMusicPlayer)
        } label: {
            Label("Open \(runSettings.defaultMusicPlayer.displayName)", systemImage: "arrow.up.forward.app")
        }
        Button {
            browseLibrary()
        } label: {
            Label("Browse Playlists in Cadence", systemImage: "music.note.list")
        }
    }

    /// 2 pt line along the bottom edge. Redrawn once a second while playing; the position itself
    /// is read only when the track or play state changes.
    @ViewBuilder
    private var progressLine: some View {
        if details.isPlaying {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                line(fraction(at: context.date))
            }
        } else {
            line(fraction(at: .now))
        }
    }

    private func line(_ fraction: Double) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.white.opacity(0.15))
                Rectangle().fill(Color.white.opacity(0.85)).frame(width: geo.size.width * fraction)
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private var cover: some View {
        if hasTrack, let image = details.artwork {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                Color.white.opacity(0.08)
                Image(systemName: "music.note")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }
    }

    // MARK: - Actions

    private func open() {
        if opensSpotify {
            CadenceHaptics.lightTap()
            MusicFadeController.shared.openMusicPlayer(.spotify)
        } else {
            browseLibrary()
        }
    }

    private func browseLibrary() {
        if music.isAuthorized {
            showLibrary = true
        } else {
            Task {
                if await music.requestAuthorization() { showLibrary = true }
            }
        }
    }

    // MARK: - Progress

    private struct PlaybackAnchor {
        var elapsed: TimeInterval
        var duration: TimeInterval
        var readAt: Date
    }

    /// Track identity and play state: the moments the position is worth reading again.
    private var positionKey: String {
        "\(details.title)|\(details.artist)|\(details.album)|\(details.isPlaying)"
    }

    private func readPosition() {
        guard hasTrack, let position = music.playbackPosition() else {
            anchor = nil
            return
        }
        anchor = PlaybackAnchor(elapsed: position.elapsed, duration: position.duration, readAt: .now)
    }

    private func fraction(at date: Date) -> Double {
        guard let anchor, anchor.duration > 0 else { return 0 }
        let running = details.isPlaying ? date.timeIntervalSince(anchor.readAt) : 0
        return min(max((anchor.elapsed + running) / anchor.duration, 0), 1)
    }
}

/// Wash color for the music plate: the artwork's mean color, darkened until white text on it
/// keeps at least 4.5:1.
private enum ArtworkTint {
    private static let context = CIContext(options: [.workingColorSpace: NSNull()])
    /// White on a color passes 4.5:1 when the color's relative luminance is at most this.
    private static let maxLuminance = 1.05 / 4.5 - 0.05

    static func color(for image: UIImage) -> Color? {
        guard let input = CIImage(image: image) else { return nil }
        let filter = CIFilter.areaAverage()
        filter.inputImage = input
        filter.extent = input.extent
        guard let output = filter.outputImage else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: nil
        )
        var rgb = pixel.prefix(3).map { Double($0) / 255 }
        while luminance(rgb) > maxLuminance {
            // metrics: bounded-nesting — 3 channels; at most 8 passes (white), once per cover
            rgb = rgb.map { $0 * 0.9 }
        }
        return Color(red: rgb[0], green: rgb[1], blue: rgb[2])
    }

    private static func luminance(_ rgb: [Double]) -> Double {
        let linear = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
    }
}
