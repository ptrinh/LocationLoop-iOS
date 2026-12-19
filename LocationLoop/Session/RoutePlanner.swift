import CoreLocation
import LoopCore
import MapKit

/// Road geometry between two places from MapKit. Needs Internet; the result is kept in the route book.
enum RoutePlanner {
    static func route(from: Place, to: Place, mode: TravelMode) async throws -> [Coordinate] {
        let request = MKDirections.Request()
        request.source = item(from.coordinate)
        request.destination = item(to.coordinate)
        // Motorbikes follow the streets cars use.
        request.transportType = mode.isVehicle ? .automobile : .walking
        request.requestsAlternateRoutes = false
        let response = try await MKDirections(request: request).calculate()
        guard let polyline = response.routes.first?.polyline, polyline.pointCount > 1 else {
            throw MKError(.directionsNotFound)
        }
        var points = [CLLocationCoordinate2D](repeating: CLLocationCoordinate2D(), count: polyline.pointCount)
        polyline.getCoordinates(&points, range: NSRange(location: 0, length: polyline.pointCount))
        return points.map { Coordinate(latitude: $0.latitude, longitude: $0.longitude) }
    }

    private static func item(_ coordinate: Coordinate) -> MKMapItem {
        if #available(iOS 26.0, *) {
            return MKMapItem(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
                             address: nil)
        }
        return MKMapItem(placemark: MKPlacemark(coordinate: coordinate.location))
    }
}

extension Coordinate {
    var location: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }

    init(_ coordinate: CLLocationCoordinate2D) {
        self.init(latitude: coordinate.latitude, longitude: coordinate.longitude)
    }
}
