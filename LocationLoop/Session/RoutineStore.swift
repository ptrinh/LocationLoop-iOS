import Foundation
import LoopCore
import MapKit

enum PilotMode: String, CaseIterable, Identifiable {
    case autopilot, manual
    var id: String { rawValue }
    var label: String { self == .autopilot ? "Autopilot" : "Manual" }
}

/// The routine and its routes on this device. Both live in Application Support and are never
/// part of the repository.
@MainActor
final class RoutineStore: ObservableObject {
    @Published var routine: Routine { didSet { if routine != oldValue { routineChanged() } } }
    @Published private(set) var routes: RouteBook
    /// Why the routine cannot run, in words for the owner; nil when it can.
    @Published private(set) var problem: String?
    @Published private(set) var persona: Persona?
    /// Autopilot follows the routine; manual holds the spot the owner chose.
    @Published var mode: PilotMode {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode.rawValue, forKey: SettingsKey.pilotMode)
            rebuildGuide()
        }
    }
    @Published private(set) var manualCoordinate: Coordinate?
    @Published private(set) var manualPlaceID: String?
    /// What the loop sends from in the current mode; nil while that mode cannot run.
    @Published private(set) var guide: Guide?
    /// Routes fetched and still to fetch while a fetch runs.
    @Published private(set) var fetching: (done: Int, total: Int)?
    @Published private(set) var fetchError: String?

    private static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }
    private static var routineURL: URL { folder.appendingPathComponent("routine.json") }
    private static var routesURL: URL { folder.appendingPathComponent("routes.json") }

    private var fetchTask: Task<Void, Never>?

    init() {
        let decoder = JSONDecoder()
        if let data = try? Data(contentsOf: Self.routineURL),
           let stored = try? decoder.decode(Routine.self, from: data) {
            routine = stored
        } else {
            routine = .empty(seed: UInt64.random(in: 1...9_999_999), timeZone: TimeZone.current.identifier)
        }
        let defaults = UserDefaults.standard
        mode = PilotMode(rawValue: defaults.string(forKey: SettingsKey.pilotMode) ?? "") ?? .autopilot
        if defaults.object(forKey: SettingsKey.manualLatitude) != nil {
            manualCoordinate = Coordinate(latitude: defaults.double(forKey: SettingsKey.manualLatitude),
                                          longitude: defaults.double(forKey: SettingsKey.manualLongitude))
            manualPlaceID = defaults.string(forKey: SettingsKey.manualPlace)
        }
        routes = (try? Data(contentsOf: Self.routesURL)).flatMap { try? decoder.decode(RouteBook.self, from: $0) }
            ?? RouteBook()
        rebuild()
        #if DEBUG
        // For screenshots and UI checks: -uiSample YES starts with the sample routine.
        if UserDefaults.standard.bool(forKey: "uiSample"), routine.places.isEmpty {
            loadSample()
            fetchRoutes()
        }
        #endif
    }

    var missingRoutes: Int { routes.missing(for: routine).count }
    var neededRoutes: Int { routine.possibleTrips().count }

    private func routineChanged() {
        save(routine, to: Self.routineURL)
        rebuild()
    }

    /// A setting the persona is built from changed.
    func settingsChanged() { rebuild() }

    private func rebuild() {
        do {
            try routine.validate()
            problem = nil
            persona = Persona(routine: routine, routes: routes,
                              driftMeters: UserDefaults.standard.double(forKey: SettingsKey.driftMeters))
        } catch {
            problem = routine.places.isEmpty ? "Add your places to begin." : "\(error)"
            persona = nil
        }
        rebuildGuide()
    }

    private func rebuildGuide() {
        switch mode {
        case .autopilot:
            guide = persona.map(Guide.autopilot)
        case .manual:
            guide = manualCoordinate.map {
                .manual(ManualSpot(coordinate: $0, placeID: manualPlaceID, seed: routine.seed,
                                   driftMeters: UserDefaults.standard.double(forKey: SettingsKey.driftMeters)))
            }
        }
    }

    /// Why Start cannot be used in the current mode; nil when it can.
    var startProblem: String? {
        switch mode {
        case .autopilot: return problem
        case .manual: return manualCoordinate == nil ? "Choose where to be with Set location." : nil
        }
    }

    /// The owner's choice in manual mode: a place of the routine, or any point.
    func setManual(_ coordinate: Coordinate, placeID: String? = nil) {
        manualCoordinate = coordinate
        manualPlaceID = placeID
        let defaults = UserDefaults.standard
        defaults.set(coordinate.latitude, forKey: SettingsKey.manualLatitude)
        defaults.set(coordinate.longitude, forKey: SettingsKey.manualLongitude)
        defaults.set(placeID, forKey: SettingsKey.manualPlace)
        rebuildGuide()
    }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return }
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: - Import and export

    func loadSample() {
        guard let url = Bundle.main.url(forResource: "routine.sample", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let sample = try? JSONDecoder().decode(Routine.self, from: data) else { return }
        routine = sample
    }

    /// Returns what is wrong with the file, or nil when it was taken over.
    func importRoutine(from url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard data.count < 2_000_000 else { return "The file is too large for a routine." }
            let imported = try JSONDecoder().decode(Routine.self, from: data)
            try imported.validate()
            routine = imported
            return nil
        } catch let error as RoutineError {
            return "\(error)"
        } catch {
            return "Not a routine file: \(error.localizedDescription)"
        }
    }

    /// A copy in the temporary folder to hand to the share sheet.
    func exportFile() -> URL? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(routine) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("routine.json")
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    // MARK: - Editing

    func addPlace(named name: String, kind: PlaceKind, at coordinate: Coordinate) -> Place {
        var id: String
        repeat { id = String(UUID().uuidString.prefix(8)).lowercased() } while routine.place(id) != nil
        let place = Place(id: id, name: name, kind: kind, latitude: coordinate.latitude,
                          longitude: coordinate.longitude, radiusMeters: kind == .park ? 40 : 12)
        var changed = routine
        changed.places.append(place)
        if changed.place(changed.home) == nil, kind == .home || changed.places.count == 1 { changed.home = id }
        routine = changed
        return place
    }

    func update(_ place: Place) {
        guard let index = routine.places.firstIndex(where: { $0.id == place.id }) else { return }
        routine.places[index] = place
    }

    /// Blocks lose the place; a block with nowhere left to go is removed.
    func deletePlace(_ id: String) {
        var changed = routine
        changed.places.removeAll { $0.id == id }
        func cleaned(_ blocks: [Block]) -> [Block] {
            blocks.compactMap { block in
                var block = block
                block.candidates.removeAll { $0 == id }
                return block.candidates.isEmpty ? nil : block
            }
        }
        changed.weekday = cleaned(changed.weekday)
        changed.weekend = cleaned(changed.weekend)
        if changed.home == id { changed.home = changed.places.first { $0.kind == .home }?.id ?? "" }
        routine = changed
    }

    // MARK: - Routes

    func fetchRoutes() {
        guard fetchTask == nil else { return }
        fetchTask = Task { [weak self] in
            await self?.runFetch()
            self?.fetchTask = nil
        }
    }

    private func runFetch() async {
        fetchError = nil
        var book = routes
        book.prune(for: routine)
        let missing = book.missing(for: routine)
        guard !missing.isEmpty else {
            if book != routes { apply(book) }
            return
        }
        fetching = (0, missing.count)
        defer { fetching = nil }
        for (index, trip) in missing.enumerated() {
            guard !Task.isCancelled else { break }
            do {
                let points = try await RoutePlanner.route(from: trip.from, to: trip.to, mode: trip.mode)
                book.store(points, from: trip.from, to: trip.to, mode: trip.mode)
            } catch let error as MKError where error.code == .loadingThrottled {
                fetchError = "Maps limits how many routes can be asked for at once. Try again in a minute."
                break
            } catch {
                fetchError = "No route from \(trip.from.name) to \(trip.to.name): \(error.localizedDescription)"
            }
            fetching = (index + 1, missing.count)
            // Kept as they arrive, so an interrupted fetch does not start over.
            if (index + 1) % 8 == 0 { apply(book) }
            // MapKit allows about 50 requests a minute.
            try? await Task.sleep(for: .milliseconds(1300))
        }
        apply(book)
    }

    private func apply(_ book: RouteBook) {
        routes = book
        save(book, to: Self.routesURL)
        rebuild()
    }
}
