import MapKit
import SwiftUI

/// Recorded-run map. Not the News/Landing wallpaper.
struct CadenceRouteMap: View {
    enum Presentation {
        case full
        case thumbnail
    }

    var coordinates: [CLLocationCoordinate2D] = []
    var segments: [ColoredRouteSegment] = []
    var selectedCoordinate: CLLocationCoordinate2D? = nil
    var presentation: Presentation = .full
    /// Saved planned routes only (walking directions). Recorded runs don't show it (author, 2026-10-12).
    var showsOpenInMaps: Bool = false

    var body: some View {
        // Resolved once per render and passed down (it was re-flattened on every read).
        let line = coordinates.isEmpty ? segments.flatMap(\.coordinates) : coordinates
        if line.count < 2 {
            emptyState
        } else {
            map(line: line)
        }
    }

    private func map(line: [CLLocationCoordinate2D]) -> some View {
        Map(initialPosition: .automatic, interactionModes: presentation == .thumbnail ? [] : .all) {
            if segments.count > 1 {
                ForEach(segments) { segment in
                    MapPolyline(coordinates: segment.coordinates, contourStyle: .straight)
                        .stroke(segment.color, lineWidth: presentation == .thumbnail ? 3 : 5)
                }
            } else {
                MapPolyline(coordinates: line, contourStyle: .straight)
                    .stroke(CadenceTheme.routeScarlet, lineWidth: presentation == .thumbnail ? 3 : 4)
            }
            if let start = line.first {
                Marker("Start", systemImage: "flag.fill", coordinate: start)
                    .tint(CadenceTheme.gold)
            }
            if let end = line.last {
                Marker("Finish", systemImage: "flag.checkered", coordinate: end)
                    .tint(CadenceTheme.routeScarlet)
            }
            if let selectedCoordinate {
                Annotation("Selected point", coordinate: selectedCoordinate, anchor: .center) {
                    ZStack {
                        Circle().fill(.white).frame(width: 14, height: 14)
                        Circle().stroke(CadenceTheme.tint, lineWidth: 3).frame(width: 20, height: 20)
                    }
                }
            }
        }
        .mapStyle(
            presentation == .thumbnail
                ? .standard(elevation: .flat, pointsOfInterest: .excludingAll)
                : .standard(elevation: .realistic)
        )
        .mapControls {
            if presentation == .full {
                MapCompass()
                MapScaleView()
            }
        }
        .mapControlVisibility(presentation == .thumbnail ? .hidden : .automatic)
        .colorScheme(.dark)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            if showsOpenInMaps, presentation == .full, line.count >= 2 {
                Button {
                    openInMaps(line: line)
                } label: {
                    Label("Open in Maps", systemImage: "map")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel("Open this run in Maps")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Run route")
    }

    private var emptyState: some View {
        ZStack {
            CadenceTheme.navy
            VStack(spacing: 6) {
                Image(systemName: "map")
                    .font(.title2)
                    .foregroundStyle(CadenceTheme.mutedText)
                Text("No GPS path for this run")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityLabel("No GPS path for this run")
    }

    private func openInMaps(line: [CLLocationCoordinate2D]) {
        guard let start = line.first, let end = line.last else { return }
        let startItem = MKMapItem(placemark: MKPlacemark(coordinate: start))
        startItem.name = "Start"
        let endItem = MKMapItem(placemark: MKPlacemark(coordinate: end))
        endItem.name = "Finish"
        let items = [startItem, endItem]
        MKMapItem.openMaps(
            with: items,
            launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking]
        )
    }
}

extension RouteCoordinate {
    var clCoordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

extension Array where Element == RouteCoordinate {
    var clCoordinates: [CLLocationCoordinate2D] {
        map(\.clCoordinate)
    }
}
