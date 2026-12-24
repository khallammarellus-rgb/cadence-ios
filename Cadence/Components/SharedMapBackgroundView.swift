import MapKit
import SwiftUI

/// Live Apple Maps hosted *inside* News, Landing and Records (not behind TabView).
/// The Map view is a clipped child slightly larger than the page; each page offsets it a few percent,
/// and a tab switch slides it there from where the last page's map sat.
struct SharedMapBackgroundView: View {
    /// The page this map belongs to; the map comes to rest at this page's offset.
    let page: PagerPage

    @EnvironmentObject private var controller: SharedMapWorldController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while another tab shows, until this page's map has slid back into place.
    /// A tab's first map doesn't slide: it is still loading, and moving it then makes it blink.
    @State private var sliding = false

    /// The page being left, whether this tab appears before or after the controller switches.
    private var slideStart: PagerPage {
        (controller.page == page ? controller.previousPage : controller.page) ?? page
    }

    var body: some View {
        GeometryReader { geometry in
            // Avoid MapKit Metal drawable at 0×0 during remount / first layout (black hole + console spam).
            if geometry.size.width > 1, geometry.size.height > 1 {
                let childWidth = geometry.size.width * SharedMapParallax.childScale
                let childHeight = geometry.size.height * SharedMapParallax.childScale
                let offset = SharedMapParallax.offset(
                    for: sliding ? slideStart : page,
                    size: geometry.size,
                    reduceMotion: reduceMotion
                )

                ZStack {
                    CadenceLightSkin.mapGround

                    if SpaceForceGlobe.isOn {
                        // No dark overlay over the globe, so its stars and city lights show.
                        SpaceForceGlobeMap(pageSize: geometry.size)
                    } else {
                        Map(position: $controller.mapPosition, interactionModes: [])
                            .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
                            .mapControlVisibility(.hidden)
                            .cadenceSkinMap()
                            .safeAreaPadding(SharedMapParallax.attributionInsets(
                                for: page, size: geometry.size, reduceMotion: reduceMotion
                            ))
                            .frame(width: childWidth, height: childHeight)
                            .offset(offset)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()

                        CadenceMapScrim(width: geometry.size.width)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    Text(controller.location.name.uppercased())
                        .font(.system(size: 9, weight: .bold))
                        .tracking(1.4)
                        .foregroundStyle(CadenceLightSkin.placeLabel)
                        .padding(.trailing, 14)
                        .padding(.bottom, 10)
                }
                .frame(width: geometry.size.width, height: geometry.size.height)
                .clipped()
            } else {
                CadenceLightSkin.mapGround
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        // Out of sight, line up with the tab that is showing, so coming back slides from there.
        .onChange(of: controller.page) { _, current in
            if current != page { sliding = true }
        }
        .onAppear {
            guard sliding else { return }
            DispatchQueue.main.async {
                withAnimation(reduceMotion ? nil : .spring(response: 0.55, dampingFraction: 0.86)) {
                    sliding = false
                }
            }
        }
    }
}

// MARK: - Space Force globe

/// The Space Force skin's background on News, Run and Records: Apple's satellite globe in place of the
/// dark city map, drifting east over the night side like an orbit pass, with no dark overlay. Tune the
/// camera here. Set `isEnabled` to false to bring back the dark city map and its overlay.
enum SpaceForceGlobe {
    static let isEnabled = true
    /// Whole globe, looking straight down. With the map 1.3 pages tall, 26,000 km puts the globe's top
    /// edge about a sixth of the way down the page and runs the rest off the bottom. Lower is a bigger
    /// globe (22,000 km brings the edge up behind the top buttons); MapKit zooms out no farther than
    /// about 33,400 km on an iPhone.
    static let globeDistance: CLLocationDistance = 26_000_000
    static let globePitch: Double = 0
    /// The globe's map is this many page heights tall and hangs off the bottom, so the globe sits low.
    static let mapHeightScale: CGFloat = 1.3
    /// Low-orbit view of the horizon (the limb) in place of the whole globe.
    // TODO: MapKit caps the pitch at 35° at 3,000 km (iOS 27.3 simulator), so no horizon shows yet. Try closer on the phone.
    static let usesLimbView = false
    static let limbDistance: CLLocationDistance = 3_000_000
    static let limbPitch: Double = 70
    /// The pass flies east this fast: 10° in 30 s, a full turn in 18 minutes.
    static let degreesPerSecond: CLLocationDegrees = 1.0 / 3.0
    /// Camera steps a second while drifting. The globe's middle moves about 3 points a second, so 15
    /// steps look as smooth as the screen's 60 and MapKit draws a quarter as many frames.
    static let stepsPerSecond: Double = 15
    /// The globe stays under the ground color this long after it takes a new camera (on first showing,
    /// and on each return to dusk) so its satellite tiles can load, then fades in.
    static let revealHoldSeconds: Double = 1.2
    /// The pass stays within this many degrees (3 hours) of local midnight, so the globe shows night
    /// lights. Past that it fades out and starts again on the dusk side (a pass takes about 4.5 min).
    static let nightSpan: CLLocationDegrees = 45

    static var isOn: Bool { isEnabled && CadenceTheme.skinBranch == .spaceForce }
    static var distance: CLLocationDistance { usesLimbView ? limbDistance : globeDistance }
    static var pitch: Double { usesLimbView ? limbPitch : globePitch }

    static func camera(latitude: CLLocationDegrees, longitude: CLLocationDegrees) -> MapCamera {
        MapCamera(
            centerCoordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            distance: distance,
            heading: 0,
            pitch: pitch
        )
    }

    /// The longitude where it's local midnight by the sun (within about 4°).
    static func midnightLongitude(at date: Date) -> CLLocationDegrees {
        let hours = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400) / 3_600
        return wrapped(-15 * hours)
    }

    static func isNight(_ longitude: CLLocationDegrees, at date: Date) -> Bool {
        abs(wrapped(longitude - midnightLongitude(at: date))) <= nightSpan
    }

    /// Where a pass starts: the dusk side of the night.
    static func duskLongitude(at date: Date) -> CLLocationDegrees {
        wrapped(midnightLongitude(at: date) - nightSpan)
    }

    /// Seconds until a pass at `longitude` flies out of the night. It gains on local midnight at its own
    /// speed plus the 15° an hour that midnight moves west.
    static func secondsOfNightLeft(at longitude: CLLocationDegrees, on date: Date) -> Double {
        let pastMidnight = wrapped(longitude - midnightLongitude(at: date))
        return max(0, (nightSpan - pastMidnight) / (degreesPerSecond + 1.0 / 240))
    }

    /// `degrees` brought into −180..<180.
    static func wrapped(_ degrees: CLLocationDegrees) -> CLLocationDegrees {
        let turned = (degrees + 180).truncatingRemainder(dividingBy: 360)
        return (turned < 0 ? turned + 360 : turned) - 180
    }
}

/// The globe's pass: the longitude it had at `since`, and how fast it flies east from there (0 while
/// parked). News, Run and Records share one through `SharedMapWorldController.globePass`, so the pass
/// carries on across tabs; the latitude is the session's place.
struct SpaceForceGlobePass: Equatable {
    var longitude: CLLocationDegrees
    var since: Date
    var degreesPerSecond: CLLocationDegrees = 0

    func longitude(at date: Date) -> CLLocationDegrees {
        SpaceForceGlobe.wrapped(longitude + degreesPerSecond * max(0, date.timeIntervalSince(since)))
    }

    /// The same pass from `date` on, flying east or parked.
    func flying(_ flies: Bool, from date: Date) -> Self {
        Self(
            longitude: longitude(at: date),
            since: date,
            degreesPerSecond: flies ? SpaceForceGlobe.degreesPerSecond : 0
        )
    }

    /// A parked pass on the dusk side of the night.
    static func dusk(at date: Date) -> Self {
        Self(longitude: SpaceForceGlobe.duskLongitude(at: date), since: date)
    }
}

/// The globe, in a map taller than the page so it sits low, padded so the Apple Maps logo and Legal link
/// stay at the bottom of the page. The camera steps `stepsPerSecond` times a second rather than every
/// frame. A ground-colored cover hides the globe while its tiles load. It holds still in Low Power Mode,
/// with Reduce Motion, outside the foreground and off screen, and isn't drawn during a run.
private struct SpaceForceGlobeMap: View {
    let pageSize: CGSize
    @EnvironmentObject private var controller: SharedMapWorldController
    @EnvironmentObject private var runTracker: RunTracker
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    /// This page's copy of the shared pass; setting it redraws the page.
    @State private var pass: SpaceForceGlobePass?
    /// Passes finished; each new count starts the next one from dusk.
    @State private var passes = 0
    /// True while the ground color covers the globe.
    @State private var covered = true

    private var drifts: Bool {
        scenePhase == .active && !reduceMotion && !lowPower
    }

    var body: some View {
        if runTracker.isActive {
            Color.clear
        } else {
            TimelineView(.animation(minimumInterval: 1 / SpaceForceGlobe.stepsPerSecond, paused: !drifts || covered)) { timeline in
                Map(position: .constant(.camera(camera(at: timeline.date))), interactionModes: [])
                    .mapStyle(.imagery(elevation: .realistic))
                    .mapControlVisibility(.hidden)
                    .cadenceSkinMap()
            }
            .allowsHitTesting(false)
            // Covers the padding too, where the globe's top edge sits.
            .overlay { CadenceLightSkin.mapGround.opacity(covered ? 1 : 0).ignoresSafeArea() }
            // -1 while holding still; otherwise the pass count, so each finished pass starts the next.
            .task(id: drifts ? passes : -1) { await fly() }
            .onDisappear(perform: park)
            .onReceive(
                NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                    .receive(on: DispatchQueue.main)
            ) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
            // The bottom padding brings the logo and Legal up to the page's bottom; the matching top
            // padding keeps the globe centered in the taller map however MapKit reads the padding.
            .safeAreaPadding(.vertical, pageSize.height * (SpaceForceGlobe.mapHeightScale - 1))
            .frame(width: pageSize.width, height: pageSize.height * SpaceForceGlobe.mapHeightScale)
            .frame(width: pageSize.width, height: pageSize.height, alignment: .top)
            .clipped()
        }
    }

    /// The shared pass is the newest (another tab may have moved it); this page's copy redraws.
    private var currentPass: SpaceForceGlobePass? { controller.globePass ?? pass }

    private func camera(at date: Date) -> MapCamera {
        let longitude = currentPass?.longitude(at: date) ?? SpaceForceGlobe.duskLongitude(at: date)
        return SpaceForceGlobe.camera(latitude: controller.location.coordinate.latitude, longitude: longitude)
    }

    private func setPass(_ next: SpaceForceGlobePass) {
        controller.globePass = next
        pass = next
    }

    /// Parks the pass where it is if this page was flying it (the next tab may already have taken it),
    /// so the globe picks up there. A run rebuilds the map, so the cover goes back on until it loads.
    private func park() {
        if let pass, controller.globePass == pass {
            controller.globePass = pass.flying(false, from: .now)
        }
        if runTracker.isActive { covered = true }
    }

    /// Picks the shared pass up (or starts one at dusk once the night has passed it), parks it, and shows
    /// the globe once its tiles have had time to load. Drifting, it flies until the night runs out, then
    /// covers the globe and counts the pass, so the task runs again from dusk.
    private func fly() async {
        let now = Date.now
        var next = currentPass?.flying(false, from: now) ?? .dusk(at: now)
        if !SpaceForceGlobe.isNight(next.longitude, at: now) {
            await cover()
            next = .dusk(at: .now)
        }
        setPass(next)
        guard await reveal(), drifts else { return }
        let flying = next.flying(true, from: .now)
        setPass(flying)
        // A second past the edge, so the next run finds the night over.
        try? await Task.sleep(for: .seconds(SpaceForceGlobe.secondsOfNightLeft(at: flying.longitude, on: flying.since) + 1))
        guard !Task.isCancelled else { return }
        passes += 1
    }

    /// Fades the ground color in over the globe, unless it's already covered.
    private func cover() async {
        guard !covered else { return }
        withAnimation(.easeIn(duration: 1)) { covered = true }
        try? await Task.sleep(for: .seconds(1))
    }

    /// Holds the cover while the tiles load, then fades the globe in. False if the task was cancelled
    /// first; the next run reveals it.
    private func reveal() async -> Bool {
        guard covered else { return true }
        try? await Task.sleep(for: .seconds(SpaceForceGlobe.revealHoldSeconds))
        guard !Task.isCancelled else { return false }
        withAnimation(.easeOut(duration: 0.8)) { covered = false }
        return true
    }
}
