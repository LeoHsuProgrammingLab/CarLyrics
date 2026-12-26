import Foundation
#if canImport(Network)
import Network
#endif

/// Monitors whether the device is currently on unmetered Wi-Fi (so batch library pre-caching never burns cellular data).
@MainActor
public final class WiFiMonitor: ObservableObject {
    @Published public private(set) var isOnWiFi: Bool = false

    #if canImport(Network)
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.local.carlyrics.wifimonitor")
    #endif

    public init() {
        #if canImport(Network)
        monitor.pathUpdateHandler = { [weak self] path in
            let wifiAvailable = path.status == .satisfied
                && path.usesInterfaceType(.wifi)
                && !path.isExpensive
            Task { @MainActor [weak self] in
                self?.isOnWiFi = wifiAvailable
            }
        }
        monitor.start(queue: queue)
        #endif
    }

    deinit {
        #if canImport(Network)
        monitor.cancel()
        #endif
    }
}
