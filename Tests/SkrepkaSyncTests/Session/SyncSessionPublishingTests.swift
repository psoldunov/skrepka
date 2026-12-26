import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaProbe
@testable import SkrepkaSync

/// Being found: the record goes up, comes back, and goes away.
@Suite("SyncSession publishing", .temporaryFolders)
struct SyncSessionPublishingTests {
    private static let refusal = DiscoveryError.advertisingFailed(reason: "a test said no")

    @Test("A refused publish is tried again without another browse event")
    func retries() async throws {
        let device = try SessionDevice("alone", on: FakeNetwork())
        await device.discovery.refusePublishing(with: Self.refusal)
        try await device.session.setEnabled(true)
        try await device.when { state in
            state.problems.contains {
                if case .publishing = $0 { true } else { false }
            }
        }
        try await device.when { $0.isPublished && $0.problems.isEmpty }
        #expect(await device.discovery.publishAttempts == 2)
    }

    @Test("A record the responder drops is put back")
    func republishesALostRecord() async throws {
        let device = try SessionDevice("alone", on: FakeNetwork())
        try await device.session.setEnabled(true)
        try await device.when { $0.isPublished }
        for _ in 1...2 {
            await device.discovery.loseAdvertisement()
            try await device.when { !$0.isPublished }
            try await device.when { $0.isPublished }
            #expect(await device.discovery.published?.deviceID == device.deviceID)
        }
    }

    @Test("A record lost as soon as it was confirmed is a failed publish, tried again later")
    func republishesARecordLostAtOnce() async throws {
        let device = try SessionDevice("alone", on: FakeNetwork())
        await device.discovery.loseNextConfirmed()
        try await device.session.setEnabled(true)
        try await device.when { state in
            state.problems.contains {
                if case .publishing = $0 { true } else { false }
            }
        }
        try await device.when { $0.isPublished && $0.problems.isEmpty }
        #expect(await device.discovery.published != nil)
        #expect(await device.discovery.publishAttempts == 2)
    }

    @Test("A refused permission is waited out rather than asked again")
    func waitsOutADenial() async throws {
        let device = try SessionDevice("alone", on: FakeNetwork())
        await device.discovery.refusePublishing(with: .localNetworkDenied)
        try await device.session.setEnabled(true)
        try await device.when { !$0.problems.isEmpty }
        #expect(await device.discovery.publishAttempts == 1)
        await device.discovery.grantAccess()
        try await device.when { $0.isPublished && $0.problems.isEmpty }
    }

    @Test("Off does not wait for a slow publish, which is withdrawn when it lands")
    func offOvertakesAPublish() async throws {
        let network = FakeNetwork()
        let device = try SessionDevice("alone", on: network)
        let slow = Checkpoint()
        await device.discovery.slowPublishing(at: slow)
        try await device.session.setEnabled(true)
        await slow.reached()
        try await device.session.setEnabled(false)
        #expect(await device.session.state.isOn == false)

        let watcher = FakeDiscovery(on: network)
        let events = await watcher.startBrowsing()
        await slow.open()
        try await Deadline.run(.seconds(20), expiry: HarnessTimeout()) {
            for await event in events { if case .disappeared = event { break } }
        }
        #expect(await device.discovery.published == nil)
    }

    @Test("The record names a pairing port only while a window is open")
    func advertisesTheWindow() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        await beta.session.closePairing()
        try await alpha.when { $0.peer(beta.deviceID)?.sighting?.advertisement.isAcceptingPairing == false }
        await #expect {
            try await alpha.session.pair(beta.deviceID)
        } throws: {
            if case SyncSessionError.notAcceptingPairing = $0 { true } else { false }
        }
    }

    @Test("A device with no responder still listens, and says why it finds nobody")
    func listensWithoutAResponder() async throws {
        let unavailable = DiscoveryError.responderUnavailable(reason: "no avahi here")
        let session = Self.session { throw unavailable }
        try await session.setEnabled(true)
        let reason = try await session.when { state in
            if case .discovery(let error)? = state.problems.first { error as? DiscoveryError } else { nil }
        }
        #expect(reason == unavailable)
        #expect(await session.state.syncPort != nil)
        try await session.setEnabled(false)
    }

    @Test("A responder that starts after sync does is picked up by itself")
    func opensALateResponder() async throws {
        let late = FakeDiscovery(on: FakeNetwork())
        let missing = Countdown(2)
        let session = Self.session {
            if await missing.tick() { throw DiscoveryError.responderUnavailable(reason: "not yet") }
            return late
        }
        try await session.setEnabled(true)
        try await session.when { !$0.problems.isEmpty }
        try await session.when { $0.isPublished && $0.problems.isEmpty }
        try await session.setEnabled(false)
    }

    @Test("A browse that ends is started again, and forgets who left in between")
    func browsesAgain() async throws {
        let (alpha, beta) = try await twoDevices()
        await alpha.discovery.failBrowsing()
        try await beta.session.setEnabled(false)
        try await alpha.when { !$0.problems.isEmpty }
        try await alpha.when { $0.problems.isEmpty && $0.peer(beta.deviceID) == nil }
        #expect(await alpha.discovery.browses == 2)
    }

    @Test("A resolve that outlives its browse does not bring back who left", arguments: [true, false])
    func voidsResolvesOfAnEndedBrowse(sayingWhy: Bool) async throws {
        let network = FakeNetwork()
        let beta = try SessionDevice("beta", on: network)
        try await beta.session.setEnabled(true)
        try await beta.when { $0.isPublished }
        let alpha = try SessionDevice("alpha", on: network, carriesRecords: false)
        let slow = Checkpoint()
        await alpha.discovery.slowResolving(at: slow)
        try await alpha.session.setEnabled(true)
        await slow.reached()

        await alpha.discovery.failBrowsing(sayingWhy: sayingWhy)
        try await beta.session.setEnabled(false)
        await slow.open()
        let gamma = try SessionDevice("gamma", on: network)
        try await gamma.session.setEnabled(true)
        try await alpha.when { $0.peer(gamma.deviceID)?.sighting != nil }
        #expect(await alpha.session.state.peer(beta.deviceID) == nil)
    }

    @Test("The probe's browse ends with the one behind it, and the next reports the typed peers again")
    func typedPeersOutliveABrowse() async throws {
        let automatic = FakeDiscovery(on: FakeNetwork())
        let addresses = TypedAddresses(automatic: automatic)
        let typed = try DeviceCertificate.generate().deviceID
        await addresses.place(typed, at: LoopbackHarness.host, syncPort: 1, pairingPort: nil)
        for _ in 1...2 {
            let events = await addresses.startBrowsing()
            let sighted = try await Deadline.run(.seconds(20), expiry: HarnessTimeout()) {
                var sighted: [String] = []
                for await event in events {
                    if case .appeared(let peer) = event { sighted.append(peer.instanceName) }
                    if case .ready = event { await automatic.failBrowsing() }
                }
                return sighted
            }
            #expect(sighted == [typed.fingerprint])
        }
    }

    /// A device with no peers that finds the network through `discovery`.
    /// - Parameter discovery: Creates the session's network discovery.
    /// - Returns: A session registered for end-of-test teardown.
    private static func session(
        discovery: @escaping @Sendable () async throws -> any PeerDiscovery
    ) -> SyncSession {
        var policy = SyncPolicy.linux(ports: .any)
        policy.listenHost = LoopbackHarness.host
        let session = SyncSession(
            name: "alone",
            policy: policy,
            trust: InMemoryTrustStore(),
            history: FakeHistoryStore(),
            fileSync: FileSyncPolicy(),
            transfers: TransferMonitor(),
            discovery: discovery,
            clipboard: { _, _, _ in nil },
            log: { _ in }
        )
        TemporaryFolders.atEnd { try await session.setEnabled(false) }
        return session
    }
}

/// Says yes a set number of times.
private actor Countdown {
    private var left: Int

    init(_ count: Int) { left = count }

    func tick() -> Bool {
        left -= 1
        return left >= 0
    }
}
