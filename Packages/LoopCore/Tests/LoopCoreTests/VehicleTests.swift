import XCTest
@testable import LoopCore

final class VehicleTests: XCTestCase {
    /// Whoever walked away from the motorbike walks back to it before riding again.
    func testVehicleIsFetchedWhereItWasParked() throws {
        let helper = RoutineTests()
        let routine = try helper.sample()
        let persona = Persona(routine: routine, routes: helper.routes(for: routine))
        let first = helper.date("2026-12-01T05:00:00Z")
        var fetched = 0
        for day in 0..<200 {
            let plan = persona.plan(for: first.addingTimeInterval(Double(day) * 86_400))
            var parked = routine.home
            for segment in plan.segments {
                guard case .travel(let trip, let from, let to) = segment.kind else { continue }
                if trip.mode.isVehicle {
                    XCTAssertEqual(parked, from.id, "day \(day): rode from \(from.id), vehicle was at \(parked)")
                    parked = to.id
                } else if to.id == parked, from.id != routine.home {
                    fetched += 1
                }
            }
        }
        XCTAssertGreaterThan(fetched, 0, "the sample has walks away from the vehicle")
    }

    func testWalkingRoutineNeverRides() throws {
        let helper = RoutineTests()
        var routine = try helper.sample()
        routine.vehicle = .walk
        let persona = Persona(routine: routine, routes: helper.routes(for: routine))
        let plan = persona.plan(for: helper.date("2026-12-15T05:00:00Z"))
        for segment in plan.segments {
            if case .travel(let trip, _, _) = segment.kind { XCTAssertEqual(trip.mode, .walk) }
        }
        XCTAssertTrue(routine.possibleTrips().allSatisfy { $0.mode == .walk })
    }
}
