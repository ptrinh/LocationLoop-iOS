import CoreLocation
import Foundation

/// The location iOS reports to apps right now, for the dot on the map: the simulated one
/// while the loop holds, the real one otherwise. Watched only while the app is on screen, and
/// never stored or logged.
@MainActor
final class SystemLocation: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var coordinate: CLLocationCoordinate2D?

    private let manager = CLLocationManager()
    private var watching = false

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 2
    }

    func watch(_ on: Bool) {
        watching = on
        guard on else { return manager.stopUpdatingLocation() }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
        default: coordinate = nil
        }
    }

    /// After the simulation is cleared iOS can go on reporting the simulated spot until it has
    /// a fresh fix of its own. Asking at the highest accuracy for a while brings that sooner.
    func hurry(for seconds: Double = 90) {
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            self?.manager.desiredAccuracy = kCLLocationAccuracyBest
            self?.manager.distanceFilter = 2
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in if self.watching { self.watch(true) } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last?.coordinate else { return }
        Task { @MainActor in if self.watching { self.coordinate = last } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
