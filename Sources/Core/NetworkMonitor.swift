import Foundation
import Network
import SwiftUI

/// Whether the phone is on Wi-Fi right now, so the "仅 Wi-Fi 加载大图" setting can mean something.
///
/// The first path update arrives a moment after start, so before it lands this reports Wi-Fi and
/// nothing is held back. Updates land on the main queue, which is where the views read them.
final class NetworkMonitor: ObservableObject {
    static let shared = NetworkMonitor()

    @Published private(set) var isOnWiFi = true
    @Published private(set) var isConnected = true
    /// Bumped each time the connection comes back after being gone, so a
    /// page or picture that failed for want of it can load again by itself
    /// (upstream RetryOnReconnect). The first path update never bumps it.
    @Published private(set) var reconnectCount = 0
    private var sawPath = false

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "oolong.network.monitor")

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = path.status == .satisfied
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            DispatchQueue.main.async {
                guard let self else { return }
                if self.sawPath, !self.isConnected, connected { self.reconnectCount += 1 }
                self.sawPath = true
                self.isConnected = connected
                self.isOnWiFi = wifi
            }
        }
        monitor.start(queue: queue)
    }
}

/// Calls the action once the connection comes back, while enabled — what
/// failed for want of a connection loads by itself, once per failure, after
/// the new network has had half a second to settle.
struct RetryOnReconnectModifier: ViewModifier {
    let enabled: Bool
    let action: () -> Void
    @ObservedObject private var network = NetworkMonitor.shared
    @State private var retriedFor = -1

    func body(content: Content) -> some View {
        content.onChange(of: network.reconnectCount) { count in
            guard enabled, count > 0, retriedFor != count else { return }
            retriedFor = count
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                action()
            }
        }
    }
}

extension View {
    func retryOnReconnect(enabled: Bool = true, action: @escaping () -> Void) -> some View {
        modifier(RetryOnReconnectModifier(enabled: enabled, action: action))
    }
}
