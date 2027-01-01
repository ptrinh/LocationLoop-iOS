import Combine
import LoopCore
import MapKit
import SwiftUI

struct MainView: View {
    @EnvironmentObject private var store: RoutineStore
    @EnvironmentObject private var session: LoopSession
    @StateObject private var systemLocation = SystemLocation()

    enum Panel: String, Identifiable {
        case today, places, schedule, setup
        var id: String { rawValue }
    }

    /// Choosing a spot on the map: for a new place, or to move one.
    enum Placing: Equatable {
        case new
        case move(String)
        /// Where to be in manual mode.
        case manual
    }

    @State private var camera: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var panel: Panel?
    @State private var placing: Placing?
    @State private var edited: Place?
    @State private var search = ""
    @State private var searchFailed = false
    @State private var now = Date()
    @State private var didFrame = false

    @AppStorage(SettingsKey.debug) private var debug = false
    @AppStorage(SettingsKey.keepScreenOn) private var keepScreenOn = false

    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Map(position: $camera) {
            ForEach(store.routine.places) { place in
                Annotation(place.name, coordinate: place.coordinate.location, anchor: .center) {
                    PlaceBadge(kind: place.kind, isHome: place.id == store.routine.home)
                }
            }
            ForEach(Array(todaysPaths.enumerated()), id: \.offset) { _, path in
                MapPolyline(coordinates: path)
                    .stroke(Color.accentColor.opacity(0.75),
                            style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
            }
            if session.state == .running, let shown, placing == nil {
                Annotation("", coordinate: shown.coordinate.location, anchor: .center) { PersonaDot() }
            } else if let planned, placing == nil {
                // Not sending yet: where the loop would put the phone.
                Annotation("", coordinate: planned.location, anchor: .center) {
                    SmallDot(tint: .green, label: "Where the loop would be")
                }
            }
            // Where the phone really was when the app last saw a real fix. Off the loop the live dot shows it.
            if let real = systemLocation.lastReal, session.state == .running, placing == nil {
                Annotation(realTitle(real.time), coordinate: real.coordinate, anchor: .center) {
                    SmallDot(tint: .red, label: "Last real location the app saw")
                }
            }
            // On top: what iOS reports now, simulated or real.
            if let live = systemLocation.coordinate, placing == nil {
                Annotation("", coordinate: live, anchor: .center) {
                    LiveDot(simulated: session.state == .running, paused: scenePhase != .active)
                }
            }
        }
        .onMapCameraChange(frequency: .onEnd) { context in region = context.region }
        .overlay { if placing != nil { crosshair } }
        .safeAreaInset(edge: .top) { if placing != nil { searchBar } }
        .safeAreaInset(edge: .bottom) {
            if placing != nil { placingBar } else { statusPanel }
        }
        // The clock for the dot and the "sent ... ago" text runs only while the screen shows the
        // app: in the background it would wake the app every 2 s for nothing.
        .task(id: scenePhase) {
            systemLocation.watch(scenePhase == .active)
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(2), tolerance: .seconds(0.5))
            }
        }
        .onChange(of: debug && keepScreenOn, initial: true) { _, on in
            UIApplication.shared.isIdleTimerDisabled = on
        }
        .onAppear {
            frameOnce()
            #if DEBUG
            // For screenshots: -uiPanel today|places|schedule|setup
            if let name = UserDefaults.standard.string(forKey: "uiPanel") { panel = Panel(rawValue: name) }
            #endif
        }
        .onChange(of: store.routine.places.count) { _, _ in if !didFrame { frameOnce() } }
        .sheet(item: $panel) { panel in
            switch panel {
            case .today: TodayView()
            case .places:
                PlacesView(
                    onAdd: { begin(.new) },
                    onMove: { begin(.move($0)) })
            case .schedule: ScheduleView()
            case .setup: SetupView()
            }
        }
        .sheet(item: $edited) { place in
            NavigationStack {
                PlaceEditor(place: place, onMove: { begin(.move($0)) })
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { edited = nil } }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    // MARK: - Map content

    /// What the dot shows: the position last sent, or where the person would be right now.
    private var shown: Fix? {
        if session.state.isOn, let fix = session.fix { return fix }
        return store.guide?.fix(at: now)
    }

    /// Where the loop would be while it is not sending. In manual mode the chosen spot itself,
    /// without the noise a sent position carries.
    private var planned: Coordinate? {
        if store.mode == .manual, let spot = store.manualCoordinate { return spot }
        return shown?.coordinate
    }

    private var todaysPaths: [[CLLocationCoordinate2D]] {
        guard store.mode == .autopilot, let plan = store.persona?.plan(for: now) else { return [] }
        return plan.segments.compactMap { segment in
            guard case .travel(let trip, _, _) = segment.kind else { return nil }
            return trip.path.points.map(\.location)
        }
    }

    private func frameOnce() {
        let places = store.routine.places
        guard !didFrame, !places.isEmpty else { return }
        didFrame = true
        let latitudes = places.map(\.latitude), longitudes = places.map(\.longitude)
        let center = CLLocationCoordinate2D(
            latitude: (latitudes.min()! + latitudes.max()!) / 2,
            longitude: (longitudes.min()! + longitudes.max()!) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.008, (latitudes.max()! - latitudes.min()!) * 1.6),
            longitudeDelta: max(0.008, (longitudes.max()! - longitudes.min()!) * 1.6))
        camera = .region(MKCoordinateRegion(center: center, span: span))
    }

    // MARK: - Status

    private var statusPanel: some View {
        VStack(spacing: 14) {
            Picker("Mode", selection: $store.mode) {
                ForEach(PilotMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)

            Button(action: showCurrent) {
              HStack(alignment: .top, spacing: 12) {
                Image(systemName: status.symbol)
                    .font(.title2)
                    .foregroundStyle(status.tint)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.title).font(.headline)
                    Text(status.detail).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
              }
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows the current location on the map")

            if session.needsTakeover {
                Button("Resume", action: session.takeOver)
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if store.mode == .manual {
                Menu {
                    ForEach(store.routine.places) { place in
                        Button {
                            store.setManual(place.coordinate, placeID: place.id)
                        } label: {
                            if store.manualPlaceID == place.id {
                                Label(place.name, systemImage: "checkmark")
                            } else {
                                Text(place.name)
                            }
                        }
                    }
                    Divider()
                    Button { begin(.manual) } label: { Label("Choose on the map", systemImage: "scope") }
                } label: {
                    Label("Set location", systemImage: "mappin.and.ellipse")
                        .frame(maxWidth: .infinity, minHeight: 30)
                }
                .buttonStyle(.bordered)
            }

            Button(action: toggle) {
                Text(session.state.isOn ? "Stop" : "Start")
                    .font(.headline)
                    // White on the dark-mode accent is too faint; this colour follows the mode.
                    .foregroundStyle(session.state.isOn ? Color.white : Color("OnAccent"))
                    .frame(maxWidth: .infinity, minHeight: 30)
            }
            .buttonStyle(.borderedProminent)
            .tint(session.state.isOn ? Color(.systemGray) : Color.accentColor)
            .disabled(!session.state.isOn && store.guide == nil)

            HStack(spacing: 0) {
                panelButton(.today, "Today", "calendar.day.timeline.left")
                panelButton(.places, "Places", "mappin.and.ellipse")
                panelButton(.schedule, "Schedule", "clock")
                panelButton(.setup, "Setup", "gearshape")
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    private func panelButton(_ target: Panel, _ title: String, _ symbol: String) -> some View {
        Button { panel = target } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 18))
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
    }

    private var status: (symbol: String, tint: Color, title: String, detail: String) {
        switch session.state {
        case .idle:
            if let problem = store.startProblem {
                return ("exclamationmark.circle", .orange, "Not ready", problem)
            }
            if stillAtSimulatedSpot {
                return ("hourglass", .orange, "Loop is off — iOS still shows the simulated spot",
                        "iOS keeps it until it has a fresh fix of its own, often a few minutes. Switching Location Services off and on in Settings forces it.")
            }
            return ("pause.circle", .secondary, "Loop is off", "Your real location is visible. \(whereabouts(shown, preview: true))")
        case .connecting(let step):
            return ("arrow.triangle.2.circlepath", .accentColor, step, "Wi-Fi must be joined to connect.")
        case .running:
            return ("location.fill", .accentColor, whereabouts(session.fix, preview: false), sentText)
        case .reconnecting(let message):
            return ("exclamationmark.triangle.fill", .orange, "Reconnecting — real location visible", message)
        case .failed(let message):
            return ("xmark.octagon.fill", .red, "Stopped — real location visible", message)
        }
    }

    /// The loop is off, yet the phone still reports the place it last simulated.
    private var stillAtSimulatedSpot: Bool {
        guard let left = session.leftBehind, let live = systemLocation.coordinate else { return false }
        return Coordinate(live).distance(to: left) < 80
    }

    private func whereabouts(_ fix: Fix?, preview: Bool) -> String {
        guard let fix else { return "" }
        if let id = fix.placeID, let place = store.routine.place(id) {
            return preview ? "The loop would be at \(place.name)." : "At \(place.name)"
        }
        if let id = fix.destinationID, let place = store.routine.place(id) {
            return preview ? "The loop would be on the way to \(place.name)." : "On the way to \(place.name)"
        }
        if store.mode == .manual {
            return preview ? "The loop would be at the spot you chose." : "At the spot you chose"
        }
        return ""
    }

    private func realTitle(_ time: Date) -> String {
        let day: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(time) ? .omitted : .abbreviated
        return "Real location, \(time.formatted(date: day, time: .shortened))"
    }

    private var sentText: String {
        guard let sent = session.lastSent else { return "" }
        let seconds = max(0, Int(now.timeIntervalSince(sent)))
        return seconds < 5 ? "Position sent just now" : "Position sent \(seconds) s ago"
    }

    /// Centres the map, zoomed in, on where the phone is now: what iOS reports, else the loop's dot.
    private func showCurrent() {
        guard let target = systemLocation.coordinate ?? shown?.coordinate.location else { return }
        withAnimation {
            camera = .region(MKCoordinateRegion(
                center: target, span: MKCoordinateSpan(latitudeDelta: 0.003, longitudeDelta: 0.003)))
        }
    }

    private func toggle() {
        if session.state.isOn {
            systemLocation.hurry()
            Task { await session.stop() }
        } else if let guide = store.guide {
            // Trips are straight lines until their streets are known; fetch what is missing.
            if store.mode == .autopilot, store.missingRoutes > 0 { store.fetchRoutes() }
            session.start(guide, byOwner: true)
        }
    }

    // MARK: - Placing

    private func begin(_ target: Placing) {
        panel = nil
        edited = nil
        search = ""
        searchFailed = false
        placing = target
    }

    private var crosshair: some View {
        Image(systemName: "plus")
            .font(.system(size: 28, weight: .light))
            .foregroundStyle(Color.accentColor)
            .shadow(color: .white, radius: 1)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search for an address or place", text: $search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(runSearch)
            }
            .padding(12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if searchFailed {
                Text("Nothing found. Try a street name, or move the map.")
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
            }
        }
        .padding(.horizontal, 10)
    }

    private var placingBar: some View {
        VStack(spacing: 12) {
            Text(placing == .new ? "Move the map until the cross is on the place."
                 : placing == .manual ? "Move the map until the cross is where you want to be."
                 : "Move the map to the new spot.")
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 12) {
                Button("Cancel") { placing = nil }
                    .buttonStyle(.bordered)
                    .frame(maxWidth: .infinity)
                Button(placing == .new ? "Add place here" : placing == .manual ? "Be here" : "Move here",
                       action: confirmPlacing)
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity)
                    .disabled(region == nil)
            }
            .controlSize(.large)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.bottom, 4)
    }

    private func confirmPlacing() {
        guard let center = region?.center, let target = placing else { return }
        placing = nil
        switch target {
        case .new:
            let first = store.routine.places.isEmpty
            edited = store.addPlace(named: first ? "Home" : "New place", kind: first ? .home : .other,
                                    at: Coordinate(center))
        case .move(let id):
            guard var place = store.routine.place(id) else { return }
            place.latitude = center.latitude
            place.longitude = center.longitude
            store.update(place)
            edited = place
        case .manual:
            store.setManual(Coordinate(center))
        }
    }

    private func runSearch() {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let region { request.region = region }
        Task {
            let found = try? await MKLocalSearch(request: request).start()
            guard let item = found?.mapItems.first else {
                searchFailed = true
                return
            }
            searchFailed = false
            let coordinate: CLLocationCoordinate2D
            if #available(iOS 26.0, *) {
                coordinate = item.location.coordinate
            } else {
                coordinate = item.placemark.coordinate
            }
            withAnimation {
                camera = .region(MKCoordinateRegion(
                    center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.004, longitudeDelta: 0.004)))
            }
        }
    }
}
