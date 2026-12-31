import Foundation
import MultipeerConnectivity
import Observation

/// Connects two iPhones or iPads directly, also without internet or Wi-Fi router.
/// Everybody speaks into their own device and reads the translation there.
/// The connection is encrypted.
@MainActor
@Observable
final class PeerSession: NSObject {
    enum Status: Equatable {
        case off
        case searching
        case connecting(String)
        case connected([String])
    }

    struct NearbyDevice: Identifiable, Equatable {
        var id: String { peer.displayName + String(peer.hash) }
        let peer: MCPeerID
        var name: String { peer.displayName }
    }

    struct Invitation: Identifiable {
        let id = UUID()
        let name: String
        let answer: (Bool) -> Void
    }

    /// One finished sentence as it travels between the devices.
    struct Message: Codable {
        var id: UUID
        var original: String
        var translation: String
        var source: String
        var target: String
        var date: Date
    }

    private(set) var status: Status = .off
    private(set) var nearby: [NearbyDevice] = []
    /// Somebody wants to connect. The interface asks the person before anything is shared.
    var invitation: Invitation?

    @ObservationIgnored var onMessage: ((Message, _ sender: String) -> Void)?

    /// Key of the name that the person entered for shared sessions.
    static let nameKey = "deviceName"

    /// Must match NSBonjourServices in Config/App-Info.plist.
    private static let serviceType = "mostik-live"

    @ObservationIgnored private var session: MCSession?
    @ObservationIgnored private var advertiser: MCNearbyServiceAdvertiser?
    @ObservationIgnored private var browser: MCNearbyServiceBrowser?

    var isConnected: Bool {
        if case .connected = status { return true }
        return false
    }

    // MARK: Control

    /// Becomes visible for other devices and looks for them at the same time.
    func start(name: String) {
        guard status == .off else { return }
        let peer = MCPeerID(displayName: Self.displayName(from: name))
        let session = MCSession(peer: peer, securityIdentity: nil, encryptionPreference: .required)
        session.delegate = self
        self.session = session

        let advertiser = MCNearbyServiceAdvertiser(peer: peer, discoveryInfo: nil, serviceType: Self.serviceType)
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        self.advertiser = advertiser

        let browser = MCNearbyServiceBrowser(peer: peer, serviceType: Self.serviceType)
        browser.delegate = self
        browser.startBrowsingForPeers()
        self.browser = browser
        status = .searching
    }

    /// iOS stops the app if this name is empty or longer than 63 bytes.
    static func displayName(from name: String) -> String {
        var result = name.trimmed
        while result.utf8.count > 60 { result.removeLast() }
        return result.isEmpty ? "iPhone" : result
    }

    func stop() {
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        session?.disconnect()
        advertiser = nil
        browser = nil
        session = nil
        nearby = []
        invitation = nil
        status = .off
    }

    func invite(_ device: NearbyDevice) {
        guard let session, let browser else { return }
        status = .connecting(device.name)
        browser.invitePeer(device.peer, to: session, withContext: nil, timeout: 30)
    }

    func send(_ message: Message) {
        guard let session, !session.connectedPeers.isEmpty,
              let data = try? JSONEncoder().encode(message) else { return }
        try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }

    // MARK: Events

    private func updateStatus() {
        guard let session else { return }
        let names = session.connectedPeers.map(\.displayName)
        if !names.isEmpty {
            status = .connected(names)
        } else if status != .off {
            status = .searching
        }
    }

    private func received(_ data: Data, from name: String) {
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else { return }
        onMessage?(message, name)
    }

    private func found(_ peer: MCPeerID) {
        guard !nearby.contains(where: { $0.peer == peer }) else { return }
        nearby.append(NearbyDevice(peer: peer))
    }

    private func lost(_ peer: MCPeerID) {
        nearby.removeAll { $0.peer == peer }
    }

    private func invited(by name: String, answer: @escaping (Bool, MCSession?) -> Void) {
        invitation = Invitation(name: name) { [weak self] isAccepted in
            answer(isAccepted, isAccepted ? self?.session : nil)
            self?.invitation = nil
        }
    }

    private func failed() {
        stop()
    }
}

// The framework calls its delegates on private queues, so every method hops to the main actor.

extension PeerSession: MCSessionDelegate {
    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        guard state != .connecting else { return }
        Task { @MainActor in self.updateStatus() }
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        let name = peerID.displayName
        Task { @MainActor in self.received(data, from: name) }
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}

    nonisolated func session(
        _ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress
    ) {}

    nonisolated func session(
        _ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?
    ) {}
}

extension PeerSession: MCNearbyServiceAdvertiserDelegate {
    nonisolated func advertiser(
        _ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?,
        invitationHandler: @escaping (Bool, MCSession?) -> Void
    ) {
        let name = peerID.displayName
        Task { @MainActor in self.invited(by: name, answer: invitationHandler) }
    }

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        Task { @MainActor in self.failed() }
    }
}

extension PeerSession: MCNearbyServiceBrowserDelegate {
    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        Task { @MainActor in self.found(peerID) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {
        Task { @MainActor in self.lost(peerID) }
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        Task { @MainActor in self.failed() }
    }
}
