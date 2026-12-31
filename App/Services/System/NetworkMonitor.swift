import Foundation
import Network
import Observation

/// Knows whether the device is online. The app never needs the internet for its core features;
/// this only drives the status display, downloads and the optional cloud translation.
@MainActor
@Observable
final class NetworkMonitor {
    private(set) var isOnline = true

    @ObservationIgnored private let monitor = NWPathMonitor()

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let isOnline = path.status == .satisfied
            guard let self else { return }
            Task { @MainActor in self.isOnline = isOnline }
        }
        monitor.start(queue: DispatchQueue(label: "mostik.network"))
    }
}
