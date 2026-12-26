import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

/// What a session holds, and what makes it let go.
@Suite("SyncSession lifecycle", .temporaryFolders)
struct SyncSessionLifecycleTests {
    @Test("Nothing is published, resolved or dialled before the network allows it")
    func waitsForAccess() async throws {
        let network = FakeNetwork()
        let alpha = try SessionDevice("alpha", on: network)
        let beta = try SessionDevice("beta", on: network)
        for device in [alpha, beta] { try await device.session.setEnabled(true) }
        try await alpha.when { $0.peer(beta.deviceID)?.sighting != nil }
        try await alpha.pair(with: beta)
        try await alpha.session.setEnabled(false)
        try await beta.session.setEnabled(false)

        let denied = FakeDiscovery(on: network, hasAccess: false)
        let again = alpha.restarted(with: denied)
        try await beta.session.setEnabled(true)
        try await again.setEnabled(true)
        try await again.when { $0.peer(beta.deviceID)?.sighting != nil }
        #expect(await again.resync() == 0)
        #expect(await denied.resolutions == 0)
        #expect(await denied.publishAttempts == 0)

        await denied.grantAccess()
        try await again.when { $0.isPublished && $0.peer(beta.deviceID)?.activity.lastSyncedAt != nil }
        #expect(await denied.browses == 1)
        try await again.setEnabled(false)
    }

    @Test("A peer that has to be resolved for its record is read once the network allows it")
    func readsUnreadRecords() async throws {
        let network = FakeNetwork()
        let beta = try SessionDevice("beta", on: network)
        try await beta.session.setEnabled(true)
        try await beta.when { $0.isPublished }
        let blind = FakeDiscovery(on: network, hasAccess: false, carriesRecords: false)
        let alpha = beta.restarted(with: blind, as: try DeviceCertificate.generate())
        try await alpha.setEnabled(true)
        #expect(await blind.resolutions == 0)

        await blind.grantAccess()
        try await alpha.when { $0.peer(beta.deviceID)?.name == "beta" }
        let window = try await beta.session.openPairing(for: .seconds(60))
        try await alpha.when {
            $0.peer(beta.deviceID)?.sighting?.advertisement.pairingPort == UInt16(window.port)
        }
        try await beta.session.setEnabled(false)
        try await alpha.when { $0.peers.isEmpty }
        try await alpha.setEnabled(false)
    }

    /// The daemon compared the paired set with its links, which a browse event
    /// had already changed, and so never pinned the new device.
    @Test("A browse event between a save and the rebind does not lose the pin")
    func pinsThroughABrowseEvent() async throws {
        let (alpha, beta) = try await twoDevices()
        await beta.trust.beforeSaving { [discovery = beta.discovery, session = beta.session] in
            await discovery.grantAccess()
            Task { await session.resync() }
        }
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        #expect(await beta.session.state.peer(alpha.deviceID)?.activity.hasDialledIn == true)
    }

    @Test("A forgotten device is unpinned, and its links end")
    func unpairs() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)

        try await beta.session.unpair(alpha.deviceID)
        #expect(await beta.session.state.isPaired(with: alpha) == false)
        #expect(await beta.session.resync() == 0)
        #expect(await alpha.session.resync() == 1)
        try await alpha.when { state in
            if case .failed = state.peer(beta.deviceID)?.activity.link { true } else { false }
        }
    }

    @Test("Off closes everything, and on again takes the same port and finds its peers")
    func restarts() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        try await alpha.session.setEnabled(false)

        let off = await alpha.session.state
        #expect(!off.isOn)
        #expect(off.syncPort == nil)
        #expect(off.isPaired(with: beta))
        #expect(off.peer(beta.deviceID)?.sighting == nil)
        #expect(await alpha.session.resync() == 0)
        try await beta.when { $0.peer(alpha.deviceID)?.sighting == nil }

        try await alpha.session.setEnabled(true)
        try await alpha.whenSynced(with: beta)
    }

    @Test("Quick flips of the switch end where the last one left it")
    func flips() async throws {
        let device = try SessionDevice("alone", on: FakeNetwork())
        let on = Task { try await device.session.setEnabled(true) }
        try await device.when { $0.isOn }
        try await device.session.setEnabled(false)
        async let again: Void = device.session.setEnabled(true)
        try await again
        _ = await on.result
        #expect(await device.session.state.isOn)
        try await device.session.setEnabled(false)
        #expect(await device.session.state.isOn == false)
    }

    @Test("Off does not return while a listener being replaced is still closing")
    func offWaitsForARebind() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        let relay = try await alpha.relayedLink(to: beta)
        try await relay.sleep()
        let rebind = Task { try await beta.session.unpair(alpha.deviceID) }
        while await beta.session.state.syncPort != nil { await Task.yield() }

        let off = Task {
            try await beta.session.setEnabled(false)
            return relay.isAwake
        }
        _ = try? await Deadline.run(.milliseconds(300), expiry: HarnessTimeout()) { try await off.value }
        #expect(await beta.session.state.isOn == false)
        relay.wake()
        #expect(try await off.value)
        try await rebind.value
    }

    @Test("A slow resolve does not undo what a record that arrived whole has said since")
    func ignoresAStaleResolve() async throws {
        let network = FakeNetwork()
        let beta = try SessionDevice("beta", on: network)
        try await beta.session.setEnabled(true)
        try await beta.when { $0.isPublished }
        let alpha = try SessionDevice("alpha", on: network, carriesRecords: false)
        let slow = Checkpoint()
        await alpha.discovery.slowResolving(at: slow)
        try await alpha.session.setEnabled(true)
        await slow.reached()

        await alpha.discovery.carryRecords(true)
        try await beta.acceptPairing(from: alpha)
        await slow.open()
        await alpha.discovery.carryRecords(false)
        let gamma = try SessionDevice("gamma", on: network)
        try await gamma.session.setEnabled(true)
        try await alpha.when { $0.peer(gamma.deviceID)?.sighting != nil }
        let sighting = await alpha.session.state.peer(beta.deviceID)?.sighting
        #expect(sighting?.advertisement.isAcceptingPairing == true)
    }

    @Test("A roster that cannot be read once keeps sync off, and the next try pairs nobody anew")
    func survivesAFailedRead() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.session.setEnabled(false)

        await alpha.trust.failReads(1)
        let again = alpha.restarted(with: alpha.discovery)
        await #expect(throws: FaultyTrustStore.Fault.self) { try await again.setEnabled(true) }
        try await again.setEnabled(true)
        let state = await again.state
        #expect(state.isPaired(with: beta))
        #expect(state.problems.isEmpty)
        try await again.setEnabled(false)
    }

    @Test("A port that could not be opened stays a problem until the next try, or until sync is off")
    func keepsWhyItIsDown() async throws {
        let network = FakeNetwork()
        let holder = try SessionDevice("holder", on: network)
        try await holder.session.setEnabled(true)
        let held = try #require(await holder.session.state.syncPort)
        let late = try SessionDevice("late", on: network) {
            $0.ports = ListenerPorts(sync: held, mayFallBack: false)
        }

        await #expect(throws: (any Error).self) { try await late.session.setEnabled(true) }
        let down = await late.session.state
        #expect(!down.isOn)
        #expect(down.isListenerBlamed)

        try await late.session.setEnabled(false)
        #expect(await late.session.state.problems.isEmpty)

        await #expect(throws: (any Error).self) { try await late.session.setEnabled(true) }
        try await holder.session.setEnabled(false)
        try await late.session.setEnabled(true)
        #expect(await late.session.state.problems.isEmpty)
        try await late.session.setEnabled(false)
    }

    @Test("A store that stops answering while sync is on costs no pairing")
    func readsOnlyOnce() async throws {
        let (alpha, beta) = try await twoDevices()
        await beta.trust.failReads(.max)
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
    }

    @Test("Pairings and settings can be changed with sync off")
    func worksWhileOff() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.session.setEnabled(false)
        #expect(try await alpha.session.setLivePush(.off, for: beta.deviceID).isOn == false)
        #expect(await alpha.trust.livePushChoice(for: beta.deviceID) == .off)
        try await alpha.session.unpair(beta.deviceID)
        #expect(await alpha.session.state.peers.isEmpty)
    }
}

extension SessionDevice {
    /// The same device after a relaunch — its stores and a new session — or
    /// another device altogether, given an `identity` of its own.
    /// - Parameters:
    ///   - discovery: The replacement session's network discovery.
    ///   - identity: A replacement identity, or nil to reuse this device's trust store.
    /// - Returns: A session registered for teardown before the test's files are removed.
    func restarted(with discovery: FakeDiscovery, as identity: DeviceCertificate? = nil) -> SyncSession {
        var policy = SyncPolicy.linux(ports: .any)
        policy.listenHost = LoopbackHarness.host
        let session = SyncSession(
            name: "relaunched",
            policy: policy,
            trust: identity.map { InMemoryTrustStore(identity: $0) } ?? trust,
            history: store,
            fileSync: FileSyncPolicy(),
            transfers: TransferMonitor(),
            discovery: { discovery },
            clipboard: { _, _, _ in nil },
            log: { _ in }
        )
        TemporaryFolders.atEnd { try await session.setEnabled(false) }
        return session
    }
}

extension SyncState {
    /// Whether the one thing wrong is a listener that could not bind.
    fileprivate var isListenerBlamed: Bool {
        guard problems.count == 1, case .listener = problems[0] else { return false }
        return true
    }
}
