import MapKit
import SwiftData
import SwiftUI

/// Plan a walking/run route on this iPhone. Apple MapKit only. No CloudKit polyline.
struct RoutePlannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PlannedRoute.createdAt, order: .reverse) private var saved: [PlannedRoute]

    @StateObject private var search = PlaceSearchCompleter()
    @State private var query = ""
    @State private var position: MapCameraPosition = .userLocation(followsHeading: false, fallback: .automatic)
    @State private var waypoints: [RouteWaypoint] = []
    @State private var walkingLegs: [MKRoute] = []
    @State private var isRouting = false
    @State private var status: String?
    @State private var showSaved = false
    @State private var lastSavedURL: URL?

    var body: some View {
        NavigationStack {
            MapReader { proxy in
                Map(position: $position) {
                    UserAnnotation()
                    ForEach(waypoints) { point in
                        Marker(point.title, coordinate: point.coordinate)
                            .tint(point.id == waypoints.first?.id ? CadenceTheme.gold : CadenceTheme.routeScarlet)
                    }
                    ForEach(Array(walkingLegs.enumerated()), id: \.offset) { _, leg in
                        MapPolyline(leg)
                            .stroke(CadenceTheme.routeScarlet, lineWidth: 4)
                    }
                }
                .mapStyle(.standard(elevation: .realistic))
                .mapControls {
                    MapUserLocationButton()
                    MapCompass()
                    MapScaleView()
                }
                .simultaneousGesture(
                    SpatialTapGesture().onEnded { event in
                        if let coordinate = proxy.convert(event.location, from: .local) {
                            addWaypoint(coordinate, title: "Stop \(waypoints.count + 1)")
                        }
                    }
                )
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("Plan route")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search a place")
            .onChange(of: query) { _, value in
                search.update(query: value)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Save") { savePlan() }
                        .disabled(walkingLegs.isEmpty && waypoints.count < 2)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if !search.results.isEmpty, !query.isEmpty {
                        completionList
                    }
                    controls
                }
                .padding(12)
                .background(.ultraThinMaterial)
            }
            .sheet(isPresented: $showSaved) {
                savedList
            }
        }
        .preferredColorScheme(.dark)
    }

    private var completionList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(search.results.prefix(8).enumerated()), id: \.offset) { _, item in
                    Button {
                        Task { await selectCompletion(item) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text(item.subtitle)
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxHeight: 180)
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(status ?? "Search or tap the map. Walking directions use Apple Maps.")
                    .font(.caption)
                    .foregroundStyle(CadenceTheme.mutedText)
                Spacer()
                if let lastSavedURL {
                    ShareLink(item: lastSavedURL) {
                        Text("Share")
                            .font(.caption.weight(.semibold))
                    }
                }
                Button("Saved") { showSaved = true }
                    .font(.caption.weight(.semibold))
            }
            HStack(spacing: 12) {
                Button("Undo") {
                    if !waypoints.isEmpty {
                        waypoints.removeLast()
                        Task { await refreshWalkingRoute() }
                    }
                }
                .disabled(waypoints.isEmpty)
                Button("Clear") {
                    waypoints = []
                    walkingLegs = []
                    status = nil
                }
                .disabled(waypoints.isEmpty)
                Spacer()
                if isRouting {
                    ProgressView()
                }
            }
            .font(.subheadline.weight(.semibold))
        }
    }

    private var savedList: some View {
        NavigationStack {
            List {
                ForEach(saved) { route in
                    NavigationLink {
                        SavedRouteDetailView(route: route)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(route.name)
                                .font(.headline)
                            Text(summaryLine(route))
                                .font(.caption)
                                .foregroundStyle(CadenceTheme.mutedText)
                        }
                    }
                }
                .onDelete { index in
                    for i in index {
                        modelContext.delete(saved[i])
                    }
                    try? modelContext.save()
                }
            }
            .navigationTitle("Saved routes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showSaved = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func addWaypoint(_ coordinate: CLLocationCoordinate2D, title: String) {
        waypoints.append(RouteWaypoint(title: title, coordinate: coordinate))
        position = .item(MKMapItem(placemark: MKPlacemark(coordinate: coordinate)))
        Task { await refreshWalkingRoute() }
    }

    private func selectCompletion(_ completion: MKLocalSearchCompletion) async {
        let request = MKLocalSearch.Request(completion: completion)
        let search = MKLocalSearch(request: request)
        do {
            let response = try await search.start()
            guard let item = response.mapItems.first else { return }
            query = ""
            self.search.results = []
            let title = item.name ?? completion.title
            addWaypoint(item.placemark.coordinate, title: title)
        } catch {
            status = "Place search failed."
        }
    }

    private func refreshWalkingRoute() async {
        walkingLegs = []
        guard waypoints.count >= 2 else {
            status = waypoints.isEmpty ? nil : "Add another point for walking directions."
            return
        }
        isRouting = true
        defer { isRouting = false }
        var legs: [MKRoute] = []
        var meters = 0.0
        var seconds = 0.0
        for index in 0..<(waypoints.count - 1) {
            let request = MKDirections.Request()
            request.source = MKMapItem(placemark: MKPlacemark(coordinate: waypoints[index].coordinate))
            request.destination = MKMapItem(placemark: MKPlacemark(coordinate: waypoints[index + 1].coordinate))
            request.transportType = .walking
            do {
                let response = try await MKDirections(request: request).calculate()
                if let route = response.routes.first {
                    legs.append(route)
                    meters += route.distance
                    seconds += route.expectedTravelTime
                }
            } catch {
                status = "Could not get walking directions."
                return
            }
        }
        walkingLegs = legs
        let miles = meters / 1609.34
        let minutes = Int(seconds / 60)
        status = String(format: "%.2f mi · %d min walk", miles, minutes)
        if let last = waypoints.last {
            position = .item(MKMapItem(placemark: MKPlacemark(coordinate: last.coordinate)))
        }
    }

    private func savePlan() {
        var coords: [CLLocationCoordinate2D] = []
        var meters = 0.0
        var seconds = 0.0
        if !walkingLegs.isEmpty {
            for leg in walkingLegs {
                meters += leg.distance
                seconds += leg.expectedTravelTime
                let count = leg.polyline.pointCount
                let pts = UnsafeBufferPointer(start: leg.polyline.points(), count: count)
                coords.append(contentsOf: pts.map(\.coordinate))
            }
        } else {
            coords = waypoints.map(\.coordinate)
        }
        guard coords.count >= 2 else { return }
        let name: String
        if let first = waypoints.first, let last = waypoints.last, waypoints.count >= 2 {
            name = "\(first.title) → \(last.title)"
        } else {
            name = "Planned walk"
        }
        let row = PlannedRoute(
            name: name,
            sourceRaw: "planned",
            distanceMeters: meters,
            expectedTravelSeconds: seconds,
            coordinatesJSON: PlannedRoute.encode(coords)
        )
        modelContext.insert(row)
        try? modelContext.save()
        lastSavedURL = row.walkingMapsURL
        status = "Saved on this iPhone. Share the walking plan — GPS stays here."
    }

    private func summaryLine(_ route: PlannedRoute) -> String {
        let miles = route.distanceMeters / 1609.34
        let minutes = Int(route.expectedTravelSeconds / 60)
        let kind = route.sourceRaw == "recorded" ? "Recorded" : "Plan"
        return String(format: "%@ · %.2f mi · %d min", kind, miles, minutes)
    }
}

private struct SavedRouteDetailView: View {
    let route: PlannedRoute

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                CadenceRouteMap(
                    coordinates: route.coordinates,
                    presentation: .full,
                    showsOpenInMaps: route.coordinates.count >= 2
                )
                .frame(height: 240)

                Text(summaryLine)
                    .font(.subheadline)
                    .foregroundStyle(CadenceTheme.mutedText)

                if let url = route.walkingMapsURL {
                    ShareLink(
                        item: url,
                        subject: Text(route.name),
                        message: Text(route.sharePlanText)
                    ) {
                        Text("Share plan")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(CadencePrimaryButtonStyle())
                }

            }
            .padding(16)
        }
        .background(CadenceTheme.backgroundGradient.ignoresSafeArea())
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var summaryLine: String {
        let miles = route.distanceMeters / 1609.34
        let minutes = Int(route.expectedTravelSeconds / 60)
        let kind = route.sourceRaw == "recorded" ? "Recorded" : "Plan"
        return String(format: "%@ · %.2f mi · %d min", kind, miles, minutes)
    }
}

private struct RouteWaypoint: Identifiable {
    let id = UUID()
    let title: String
    let coordinate: CLLocationCoordinate2D
}

@MainActor
final class PlaceSearchCompleter: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(query: String) {
        completer.queryFragment = query
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            results = []
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let next = completer.results
        Task { @MainActor in
            self.results = next
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.results = []
        }
    }
}
