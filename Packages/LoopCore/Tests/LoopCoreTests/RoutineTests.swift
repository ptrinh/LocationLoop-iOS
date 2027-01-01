import XCTest
@testable import LoopCore

final class RoutineTests: XCTestCase {
    static let sampleURL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Examples/routine.sample.json")

    func sample() throws -> Routine {
        try JSONDecoder().decode(Routine.self, from: Data(contentsOf: Self.sampleURL))
    }

    func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: text)!
    }

    /// A dog-leg road between every pair, so trips have corners like real ones.
    func routes(for routine: Routine) -> RouteBook {
        var book = RouteBook()
        for trip in routine.possibleTrips() {
            let a = trip.from.coordinate, b = trip.to.coordinate
            let corner = Coordinate(latitude: a.latitude, longitude: b.longitude)
            book.store([a, Coordinate.lerp(a, corner, 0.5), corner, Coordinate.lerp(corner, b, 0.5), b],
                       from: trip.from, to: trip.to, mode: trip.mode)
        }
        return book
    }

    func testSampleIsValid() throws {
        try sample().validate()
    }

    func testValidationCatchesMistakes() throws {
        var routine = try sample()
        routine.home = "nowhere"
        XCTAssertThrowsError(try routine.validate()) { XCTAssertEqual($0 as? RoutineError, .noHome) }

        routine = try sample()
        routine.weekday[0].candidates = ["moon"]
        XCTAssertThrowsError(try routine.validate()) {
            XCTAssertEqual($0 as? RoutineError, .unknownPlace("moon", "weekday #1"))
        }

        routine = try sample()
        routine.weekday.swapAt(0, 1)
        XCTAssertThrowsError(try routine.validate()) { XCTAssertEqual($0 as? RoutineError, .outOfOrder("weekday #2")) }

        routine = try sample()
        routine.places[1].latitude = 10.77
        XCTAssertThrowsError(try routine.validate()) {
            XCTAssertEqual($0 as? RoutineError, .tooFar("Office"))
        }

        routine = try sample()
        routine.places.append(routine.places[0])
        XCTAssertThrowsError(try routine.validate()) { XCTAssertEqual($0 as? RoutineError, .duplicatePlace("home")) }
    }

    func testRoutineSurvivesEncoding() throws {
        let routine = try sample()
        let again = try JSONDecoder().decode(Routine.self, from: JSONEncoder().encode(routine))
        XCTAssertEqual(routine, again)
    }

    func testRouteBookRoundTripAndStamp() throws {
        var routine = try sample()
        let book = routes(for: routine)
        let again = try JSONDecoder().decode(RouteBook.self, from: JSONEncoder().encode(book))
        XCTAssertEqual(book, again)
        XCTAssertTrue(book.missing(for: routine).isEmpty)

        // Moving a place makes its routes count as missing.
        routine.places[1].latitude += 0.001
        let missing = book.missing(for: routine)
        XCTAssertFalse(missing.isEmpty)
        XCTAssertTrue(missing.allSatisfy { $0.from.id == "work" || $0.to.id == "work" })
    }

    func testPlanCoversTheDayAndEndsAtHome() throws {
        let routine = try sample()
        let persona = Persona(routine: routine, routes: routes(for: routine))
        let first = date("2026-12-01T05:00:00Z")
        for day in 0..<120 {
            let plan = persona.plan(for: first.addingTimeInterval(Double(day) * 86_400))
            XCTAssertEqual(plan.length, 86_400)
            XCTAssertEqual(plan.segments.first?.start, 0)
            XCTAssertEqual(plan.segments.last?.end, plan.length)
            guard case .stay(let firstPlace)? = plan.segments.first?.kind,
                  case .stay(let lastPlace)? = plan.segments.last?.kind else {
                return XCTFail("day \(day) does not start and end with a stay")
            }
            XCTAssertEqual(firstPlace.id, "home")
            XCTAssertEqual(lastPlace.id, "home")
            for (a, b) in zip(plan.segments, plan.segments.dropFirst()) {
                XCTAssertEqual(a.end, b.start, accuracy: 1e-6, "gap on day \(day)")
                XCTAssertNotEqual(a.isTravel, b.isTravel, "stays and journeys must alternate")
            }
            for segment in plan.segments {
                XCTAssertGreaterThanOrEqual(segment.end, segment.start)
                if case .travel(let trip, _, _) = segment.kind {
                    XCTAssertEqual(segment.end - segment.start, trip.duration, accuracy: 1e-6)
                }
            }
        }
    }

    func testDaysDiffer() throws {
        let routine = try sample()
        let persona = Persona(routine: routine, routes: routes(for: routine))
        let first = date("2026-12-07T05:00:00Z")
        let shapes = Set((0..<5).map { day -> String in
            persona.plan(for: first.addingTimeInterval(Double(day) * 86_400)).segments
                .map { "\(Int($0.start / 60))" }.joined(separator: ",")
        })
        XCTAssertGreaterThan(shapes.count, 3, "weekdays should not repeat to the minute")
    }

    func testWeekendUsesWeekendBlocks() throws {
        let routine = try sample()
        let planner = Planner(routine: routine, routes: RouteBook())
        // 19 December 2026 is a Saturday in Hanoi; 18:30 UTC on the 18th is already the 19th there.
        XCTAssertTrue(planner.plan(for: date("2026-12-18T18:30:00Z")).isWeekend)
        XCTAssertFalse(planner.plan(for: date("2026-12-18T10:00:00Z")).isWeekend)
    }

    func testSameMomentSameFix() throws {
        let routine = try sample()
        let book = routes(for: routine)
        let moment = date("2026-12-15T02:13:20Z")
        let a = Persona(routine: routine, routes: book).fix(at: moment)
        let b = Persona(routine: routine, routes: book).fix(at: moment)
        XCTAssertNotNil(a)
        XCTAssertEqual(a, b)

        var other = routine
        other.seed += 1
        let noon = date("2026-12-15T05:00:00Z")
        let moments = (0..<600).map { noon.addingTimeInterval(Double($0) * 60) }
        let same = Persona(routine: routine, routes: book), changed = Persona(routine: other, routes: book)
        XCTAssertTrue(moments.contains { same.fix(at: $0) != changed.fix(at: $0) })
    }

    /// The invariant the tool exists for: the position never jumps, at any second of any day.
    func testNoTeleporting() throws {
        let routine = try sample()
        let persona = Persona(routine: routine, routes: routes(for: routine))
        let start = date("2026-12-18T17:00:00Z")   // Saturday 00:00 in Hanoi; runs through Monday
        let noise = 4.0
        var previous = try XCTUnwrap(persona.fix(at: start))
        var moving = 0
        var farthest = 0.0
        for second in 1...(3 * 86_400) {
            let fix = try XCTUnwrap(persona.fix(at: start.addingTimeInterval(Double(second))))
            let step = fix.coordinate.distance(to: previous.coordinate)
            let limit = (fix.isMoving || previous.isMoving ? TravelMode.motorbike.topSpeed : 1) + noise
            XCTAssertLessThan(step, limit, "jump of \(step) m at second \(second)")
            if step >= limit { return }
            farthest = max(farthest, step)
            if fix.isMoving { moving += 1 }
            previous = fix
        }
        XCTAssertGreaterThan(moving, 600, "three days should include some travel")
        XCTAssertGreaterThan(farthest, 3, "vehicles should actually move")
    }

    func testDriftWandersWithoutJumping() throws {
        let routine = try sample()
        let book = routes(for: routine)
        let still = Persona(routine: routine, routes: book)
        let drifting = Persona(routine: routine, routes: book, driftMeters: 50)
        let start = date("2026-12-14T17:00:00Z")
        var previous = try XCTUnwrap(drifting.fix(at: start))
        var farthest = 0.0
        for second in 1...86_400 {
            let moment = start.addingTimeInterval(Double(second))
            let fix = try XCTUnwrap(drifting.fix(at: moment))
            let base = try XCTUnwrap(still.fix(at: moment))
            let off = fix.coordinate.distance(to: base.coordinate)
            XCTAssertLessThanOrEqual(off, 50.5, "drift of \(off) m at second \(second)")
            if fix.isMoving { XCTAssertLessThan(off, 0.01, "no drift on the road") }
            let step = fix.coordinate.distance(to: previous.coordinate)
            let limit = (fix.isMoving || previous.isMoving ? TravelMode.motorbike.topSpeed : 1) + 5
            XCTAssertLessThan(step, limit, "jump of \(step) m at second \(second)")
            if off > 50.5 || step >= limit { return }
            farthest = max(farthest, off)
            previous = fix
        }
        XCTAssertGreaterThan(farthest, 20, "a 50 m setting should wander well away from the spot")
    }

    func testManualSpotHoldsItsPlace() throws {
        let center = Coordinate(latitude: 21.0312, longitude: 105.8189)
        let spot = ManualSpot(coordinate: center, placeID: "cafe", seed: 7, driftMeters: 30)
        let start = date("2026-12-14T03:00:00Z")
        var previous = spot.fix(at: start)
        var farthest = 0.0
        for second in 1...7_200 {
            let moment = start.addingTimeInterval(Double(second))
            let fix = spot.fix(at: moment)
            XCTAssertEqual(fix, spot.fix(at: moment))
            XCTAssertFalse(fix.isMoving)
            XCTAssertEqual(fix.placeID, "cafe")
            let off = fix.coordinate.distance(to: center)
            XCTAssertLessThan(off, 35, "strayed \(off) m")
            XCTAssertLessThan(fix.coordinate.distance(to: previous.coordinate), 2)
            farthest = max(farthest, off)
            previous = fix
        }
        XCTAssertGreaterThan(farthest, 8)
        XCTAssertEqual(Cadence.interval(for: previous).seconds, Cadence.defaultStay)
        XCTAssertNotNil(Guide.manual(spot).fix(at: start))
    }

    func testStaysInsideThePlace() throws {
        let routine = try sample()
        let persona = Persona(routine: routine, routes: routes(for: routine))
        let start = date("2026-12-14T17:00:00Z")
        for step in 0..<(86_400 / 7) {
            let fix = try XCTUnwrap(persona.fix(at: start.addingTimeInterval(Double(step) * 7)))
            guard let id = fix.placeID, let place = routine.place(id) else { continue }
            let away = fix.coordinate.distance(to: place.coordinate)
            // Both jitter axes at their limit lie 3 * sqrt(2) m out.
            XCTAssertLessThanOrEqual(away, Persona.spotShare * place.radiusMeters + 4.3, "\(id)")
        }
    }

    func testTripTiming() throws {
        let routine = try sample()
        let home = try XCTUnwrap(routine.place("home")), work = try XCTUnwrap(routine.place("work"))
        let book = routes(for: routine)
        let trip = Trip.build(from: home, to: work, mode: .motorbike,
                              route: book.route(from: home, to: work, mode: .motorbike), seed: 7)
        XCTAssertTrue(trip.hasRoute)
        XCTAssertEqual(trip.steps.reduce(0) { $0 + $1.duration }, trip.duration, accuracy: 1e-6)
        XCTAssertEqual(trip.state(at: 0).distance, 0)
        XCTAssertEqual(trip.state(at: trip.duration).distance, trip.path.length, accuracy: 0.01)
        XCTAssertEqual(trip.state(at: trip.duration + 100).speed, 0)
        // About 950 m at 18 to 29 km/h, plus stops.
        XCTAssertGreaterThan(trip.duration, trip.path.length / TravelMode.motorbike.topSpeed)
        XCTAssertLessThan(trip.duration, 15 * 60)
        var last = 0.0
        for second in stride(from: 0.0, through: trip.duration, by: 0.5) {
            let distance = trip.state(at: second).distance
            XCTAssertGreaterThanOrEqual(distance, last - 1e-9, "never backwards")
            last = distance
        }
        XCTAssertEqual(trip, Trip.build(from: home, to: work, mode: .motorbike,
                                        route: book.route(from: home, to: work, mode: .motorbike), seed: 7))
    }

    func testShortTripsAreWalked() throws {
        let routine = try sample()
        let work = try XCTUnwrap(routine.place("work")), shop = try XCTUnwrap(routine.place("shop"))
        XCTAssertEqual(routine.mode(from: work, to: shop), .walk)
        let home = try XCTUnwrap(routine.place("home"))
        XCTAssertEqual(routine.mode(from: home, to: work), .motorbike)
    }

    func testCadence() {
        var fix = Fix(coordinate: Coordinate(latitude: 0, longitude: 0), isMoving: false, speed: 0, mode: nil,
                      placeID: "home", destinationID: nil, untilChange: 3600)
        XCTAssertEqual(Cadence.interval(for: fix).seconds, Cadence.defaultStay)
        XCTAssertEqual(Cadence.interval(for: fix, stay: 500).seconds, 300)
        fix.untilChange = 10
        XCTAssertEqual(Cadence.interval(for: fix).seconds, 10.2, accuracy: 1e-9)
        fix.untilChange = 0
        XCTAssertEqual(Cadence.interval(for: fix).seconds, 1)
        fix = Fix(coordinate: fix.coordinate, isMoving: true, speed: 6, mode: .motorbike, placeID: nil,
                  destinationID: "work", untilChange: 300)
        XCTAssertEqual(Cadence.interval(for: fix).seconds, 4)
        XCTAssertEqual(Cadence.jumpThreshold(for: fix), 400)
        fix.mode = .walk
        XCTAssertEqual(Cadence.interval(for: fix).seconds, 8)
        XCTAssertEqual(Cadence.jumpThreshold(for: fix), 200)
        XCTAssertEqual([1, 2, 3, 4, 5, 6, 20].map(Cadence.retryDelay), [3, 6, 12, 24, 48, 60, 60])
    }

    func testEmptyRoutineHasNoFix() {
        let persona = Persona(routine: .empty(seed: 1, timeZone: "Asia/Ho_Chi_Minh"), routes: RouteBook())
        XCTAssertNil(persona.fix(at: Date()))
    }

    func testPathLookup() {
        let a = Coordinate(latitude: 21.03, longitude: 105.82)
        let b = a.offset(north: 100, east: 0)
        let c = b.offset(north: 0, east: 100)
        let path = Path([a, b, c])
        XCTAssertEqual(path.length, 200, accuracy: 0.5)
        XCTAssertEqual(path.point(at: 50).coordinate.distance(to: a), 50, accuracy: 0.5)
        XCTAssertEqual(path.point(at: 150).coordinate.distance(to: c), 50, accuracy: 0.5)
        XCTAssertEqual(path.point(at: 150).heading, .pi / 2, accuracy: 0.01)
        XCTAssertEqual(path.point(at: 999).coordinate.distance(to: c), 0, accuracy: 0.01)
        XCTAssertEqual(path.turns().first?.angle ?? 0, .pi / 2, accuracy: 0.01)
    }
}
