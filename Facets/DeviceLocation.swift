import CoreLocation

/// This Mac's location, for the pages in WebKit panes: WebKit on the Mac gives apps' web views no location of its
/// own, so Facets reads it, as Safari does. macOS asks the person the first time.
final class DeviceLocation: NSObject {
    static let shared = DeviceLocation()

    private let manager = CLLocationManager()
    private var waiting: [(CLLocation?) -> Void] = []

    override private init() {
        super.init()
        manager.delegate = self
    }

    /// Finds where the Mac is; `reply` gets nil when it can't be found or isn't allowed.
    func locate(_ reply: @escaping (CLLocation?) -> Void) {
        waiting.append(reply)
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        } else {
            manager.requestLocation()
        }
    }

    private func answer(_ location: CLLocation?) {
        let replies = waiting
        waiting = []
        replies.forEach { $0(location) }
    }
}

extension DeviceLocation: @preconcurrency CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard !waiting.isEmpty else { return }
        switch manager.authorizationStatus {
        case .notDetermined: break
        case .denied, .restricted: answer(nil)
        default: manager.requestLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        answer(locations.last)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        answer(nil)
    }
}
