import Foundation
#if canImport(CoreLocation) && os(iOS)
import CoreLocation
#endif

/// Layer-2 background keep-alive using coarse CoreLocation (`kCLLocationAccuracyThreeKilometers`):
/// - Immune to Google Maps voice prompts, Siri, phone calls, and CarPlay audio route changes.
/// - Uses zero extra GPS power (coarse 3 km cell/cached fixes while Maps is already navigating).
/// - Location coordinates are immediately discarded — NEVER stored, logged, or transmitted.
/// - Starts only when Drive Mode is active and stops completely when Drive Mode ends.
@MainActor
public final class BackgroundLocationKeeper: NSObject, ObservableObject {
    @Published public private(set) var authorizationSummary: String = "Not Requested"
    @Published public private(set) var isAuthorizedForBackground: Bool = false

    #if canImport(CoreLocation) && os(iOS)
    private let manager = CLLocationManager()
    private var wantsActiveUpdates = false
    #endif

    public override init() {
        super.init()
        #if canImport(CoreLocation) && os(iOS)
        manager.delegate = self
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        manager.distanceFilter = 500
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        refreshAuthStatus()
        #endif
    }

    public func requestPermissionIfNeeded() {
        #if canImport(CoreLocation) && os(iOS)
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse:
            // Also offer Always upgrade so Shortcuts automation can start even if screen is locked
            manager.requestAlwaysAuthorization()
        default:
            break
        }
        refreshAuthStatus()
        #endif
    }

    public func start() {
        #if canImport(CoreLocation) && os(iOS)
        wantsActiveUpdates = true
        refreshAuthStatus()
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            manager.allowsBackgroundLocationUpdates = true
            manager.pausesLocationUpdatesAutomatically = false
            manager.startUpdatingLocation()
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
        #endif
    }

    public func stop() {
        #if canImport(CoreLocation) && os(iOS)
        wantsActiveUpdates = false
        manager.stopUpdatingLocation()
        #endif
    }

    #if canImport(CoreLocation) && os(iOS)
    private func refreshAuthStatus() {
        switch manager.authorizationStatus {
        case .authorizedAlways:
            authorizationSummary = "Always Allowed (Best for Google Maps & Lock Screen)"
            isAuthorizedForBackground = true
        case .authorizedWhenInUse:
            authorizationSummary = "While Using Allowed (Works with Google Maps)"
            isAuthorizedForBackground = true
        case .denied, .restricted:
            authorizationSummary = "Disabled — Enable in iPhone Settings → CarLyrics → Location"
            isAuthorizedForBackground = false
        case .notDetermined:
            authorizationSummary = "Not Enabled Yet (Tap Enable below)"
            isAuthorizedForBackground = false
        @unknown default:
            authorizationSummary = "Unknown"
            isAuthorizedForBackground = false
        }
    }
    #endif
}

#if canImport(CoreLocation) && os(iOS)
extension BackgroundLocationKeeper: CLLocationManagerDelegate {
    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.refreshAuthStatus()
            if self.wantsActiveUpdates && self.isAuthorizedForBackground {
                self.manager.allowsBackgroundLocationUpdates = true
                self.manager.pausesLocationUpdatesAutomatically = false
                self.manager.startUpdatingLocation()
            }
        }
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Coordinates are intentionally discarded — used strictly to hold iOS's background execution assertion while driving.
    }

    nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Ignore transient location errors; audio keeper remains active as backup.
    }
}
#endif
