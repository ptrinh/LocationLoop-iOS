// Derived from LocSim (https://github.com/Rockykln/locsim), MIT, (c) 2026 rockykln. See NOTICE.md.
import CoreLocation
import Foundation

/// Runs coarse location updates so iOS keeps the app (and the DVT channel) alive
/// in the background. A fix is only compared with the simulated location, never stored:
/// one far from it means something reset the simulation.
/// With "Always" permission iOS shows no blue pill for these updates; with "While Using"
/// it always does. So the upgrade to Always is asked for once the first permission is given.
/// No CLBackgroundActivitySession: its system assertion can outlive the process, which
/// leaves the blue indicator on screen until the device restarts.
final class KeepAlive: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private(set) var isRunning = false

    var onStatus: ((String) -> Void)?
    var onDeniedChange: ((Bool) -> Void)?
    var onFix: ((CLLocation) -> Void)?

    /// Farther than this from the simulated location counts as reset.
    static let jump: CLLocationDistance = 200

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        // Quiet while the simulated location holds; a jump back to the real one reports.
        manager.distanceFilter = Self.jump
        manager.pausesLocationUpdatesAutomatically = false
        // Only has an effect with Always permission.
        manager.showsBackgroundLocationIndicator = false
        // Stop updates the system may have resumed from a previous run.
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            onStatus?("Location permission denied, background keep-alive off")
            onDeniedChange?(true)
        default:
            begin()
        }
    }

    func requestPermission() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        onDeniedChange?(false)
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        onStatus?("keep-alive off")
    }

    private func begin() {
        onDeniedChange?(false)
        // iOS shows this upgrade prompt once; later calls do nothing.
        if manager.authorizationStatus == .authorizedWhenInUse { manager.requestAlwaysAuthorization() }
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
        onStatus?("keep-alive on")
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard isRunning else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            begin()
        case .denied, .restricted:
            onStatus?("Location permission denied, background keep-alive off")
            onDeniedChange?(true)
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let last = locations.last { onFix?(last) }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
