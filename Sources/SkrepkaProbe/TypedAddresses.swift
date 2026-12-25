import Foundation
import SkrepkaSync

/// The probe's discovery: peers whose addresses were typed in, in front of
/// whatever this platform finds by itself.
///
/// On Linux that is nothing, which is the point — two probes in a container
/// with no mDNS still reach each other. On a Mac it is Bonjour, so the runbook
/// can have the app find the probe and the probe find the app.
actor TypedAddresses: PeerDiscovery {
    private let automatic: (any PeerDiscovery)?
    private var typed: [SyncDeviceID: ResolvedPeer] = [:]
    private var browsers: [AsyncStream<DiscoveryEvent>.Continuation] = []

    init() {
        #if canImport(Network) && canImport(dnssd)
            automatic = BonjourDiscovery()
        #else
            automatic = nil
        #endif
    }

    /// Records where a device is.
    ///
    /// - Parameters:
    ///   - syncPort: the pinned listener's port.
    ///   - pairingPort: the pairing listener's, which is a different one, or
    ///     nil for a device that is paired already.
    func place(_ deviceID: SyncDeviceID, at host: String, syncPort: UInt16, pairingPort: UInt16?) {
        let advertisement = PeerAdvertisement(
            deviceID: deviceID,
            displayName: nil,
            platform: .unknown,
            protocolVersion: .current,
            pairingPort: pairingPort
        )
        let peer = DiscoveredPeer(
            instanceName: deviceID.fingerprint,
            serviceType: ServiceDescriptor.serviceType,
            domain: "local.",
            interfaceIndex: nil,
            advertisement: .read(advertisement)
        )
        typed[deviceID] = ResolvedPeer(
            peer: peer, host: host, port: syncPort, advertisement: advertisement)
        for browser in browsers { browser.yield(.appeared(peer)) }
    }

    // MARK: - Browsing

    func startBrowsing() -> AsyncStream<DiscoveryEvent> {
        let (stream, browser) = AsyncStream<DiscoveryEvent>.makeStream()
        browsers.append(browser)
        guard let automatic else {
            browser.yield(.ready)
            return stream
        }
        Task {
            do {
                for await event in try await automatic.startBrowsing() where !isTyped(event) {
                    browser.yield(event)
                }
            } catch {
                browser.yield(.failed(.browsingFailed(reason: String(describing: error))))
            }
        }
        return stream
    }

    /// Whether an event is about a device whose address was typed in: somebody
    /// who typed one meant it.
    private func isTyped(_ event: DiscoveryEvent) -> Bool {
        switch event {
        case .appeared(let peer), .changed(let peer), .disappeared(let peer):
            guard case .read(let advertisement) = peer.advertisement else { return false }
            return typed[advertisement.deviceID] != nil
        case .ready, .stalled, .failed: return false
        }
    }

    func resolve(_ peer: DiscoveredPeer, timeout: Duration) async throws -> ResolvedPeer {
        if case .read(let advertisement) = peer.advertisement, let known = typed[advertisement.deviceID] {
            return known
        }
        guard let automatic else {
            throw DiscoveryError.resolutionFailed(peer: peer.instanceName, reason: "no address was typed in")
        }
        return try await automatic.resolve(peer, timeout: timeout)
    }

    func stopBrowsing() {
        for browser in browsers { browser.finish() }
        browsers = []
        Task { await automatic?.stopBrowsing() }
    }

    // MARK: - Advertising

    /// What Bonjour granted is not this type's to say.
    nonisolated var registration: ServiceRegistration? { nil }

    func startAdvertising(_ descriptor: ServiceDescriptor) async throws {
        try await automatic?.startAdvertising(descriptor)
    }

    func updateAdvertisement(_ descriptor: ServiceDescriptor) async throws {
        try await automatic?.updateAdvertisement(descriptor)
    }

    /// Never reports one: a probe whose record is lost is restarted by hand.
    func advertisementFailures() -> AsyncStream<DiscoveryError> {
        AsyncStream { $0.finish() }
    }

    func stopAdvertising() {
        Task { await automatic?.stopAdvertising() }
    }

    func stopEverything() async {
        stopBrowsing()
        await automatic?.stopEverything()
    }
}
