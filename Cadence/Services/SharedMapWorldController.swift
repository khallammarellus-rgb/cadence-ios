import MapKit
import SwiftUI

enum SharedMapParallax {
    /// Live Map view is larger than the screen so the clip window has room to pan
    /// (±0.13 of the page each way, enough for Records' step).
    static let childScale: CGFloat = 1.26
    /// The scale `MapWorldLocation.lookingDistance` was tuned at; the camera backs off by
    /// `childScale / tunedChildScale` so the bigger view doesn't zoom the map in.
    static let tunedChildScale: CGFloat = 1.12
    static let newsX: CGFloat = 0.04
    static let newsY: CGFloat = 0.015
    static let landingX: CGFloat = -0.04
    static let landingY: CGFloat = -0.015
    /// Records continues the News → Landing step (−0.08, −0.03) one more step.
    static let recordsX: CGFloat = -0.12
    static let recordsY: CGFloat = -0.045

    static func offset(for page: PagerPage, size: CGSize, reduceMotion: Bool) -> CGSize {
        guard !reduceMotion else { return .zero }
        switch page {
        case .news:
            return CGSize(width: size.width * newsX, height: size.height * newsY)
        case .personalRecords:
            return CGSize(width: size.width * recordsX, height: size.height * recordsY)
        case .landingPage, .organization:
            return CGSize(width: size.width * landingX, height: size.height * landingY)
        }
    }

    /// Safe-area padding that brings the Apple Maps logo and Legal link, which MapKit draws in the map's
    /// bottom-leading corner, back inside the page once the map rests at this page's offset. Opposite
    /// sides match, so the map's center stays where it was.
    static func attributionInsets(for page: PagerPage, size: CGSize, reduceMotion: Bool) -> EdgeInsets {
        let rest = offset(for: page, size: size, reduceMotion: reduceMotion)
        let horizontal = size.width * (childScale - 1) / 2 - rest.width
        let vertical = size.height * (childScale - 1) / 2 + rest.height
        return EdgeInsets(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
    }
}

/// One live Apple Maps camera for News, Landing and Records. Location advances once per process.
@MainActor
final class SharedMapWorldController: ObservableObject {
    static let lastLocationKey = "cadence.mapWorld.lastLocationId"

    @Published private(set) var location: MapWorldLocation
    @Published var mapPosition: MapCameraPosition
    @Published private(set) var page: PagerPage = .landingPage
    /// The page shown before `page`; the next tab's map starts its slide from there.
    private(set) var previousPage: PagerPage?
    /// The Space Force globe's pass (`SpaceForceGlobeMap`), shared so a tab switch, a run or a pause
    /// picks it up where it is. Nil until the globe first shows.
    var globePass: SpaceForceGlobePass?

    private let defaults: UserDefaults
    private var didAdvanceThisProcess = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let lastID = defaults.string(forKey: Self.lastLocationKey)
        let initial = MapWorldLocation.catalog.first(where: { $0.id == lastID })
            ?? MapWorldLocation.catalog[0]
        location = initial
        mapPosition = Self.position(for: initial)
    }

    func setPage(_ page: PagerPage) {
        guard page != self.page else { return }
        previousPage = self.page
        self.page = page
    }

    /// Call once when the signed-in pager appears. Does not run again on background/foreground.
    func advanceForNewSessionIfNeeded(reduceMotion: Bool) {
        guard !didAdvanceThisProcess else { return }
        didAdvanceThisProcess = true

        let lastID = defaults.string(forKey: Self.lastLocationKey)
        let next = MapWorldLocation.next(after: lastID)
        if next.id != location.id {
            apply(next, animated: !reduceMotion)
        } else {
            location = next
            mapPosition = Self.position(for: next)
        }
        defaults.set(next.id, forKey: Self.lastLocationKey)
    }

    private func apply(_ next: MapWorldLocation, animated: Bool) {
        location = next
        let nextPosition = Self.position(for: next)
        if animated {
            withAnimation(.easeInOut(duration: 1.2)) {
                mapPosition = nextPosition
            }
        } else {
            mapPosition = nextPosition
        }
    }

    private static func position(for location: MapWorldLocation) -> MapCameraPosition {
        .camera(
            MapCamera(
                centerCoordinate: location.coordinate,
                distance: location.lookingDistance
                    * Double(SharedMapParallax.childScale / SharedMapParallax.tunedChildScale),
                heading: 0,
                pitch: MapWorldLocation.lookingPitch
            )
        )
    }
}
