import Foundation
import SkrepkaTestSupport
import Testing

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
                if case .publishing(_, willRetry: true) = $0 { true } else { false }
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
        await device.discovery.loseAdvertisement()
        try await device.when { !$0.isPublished }
        try await device.when { $0.isPublished }
        #expect(await device.discovery.published?.deviceID == device.deviceID)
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
        var policy = SyncPolicy.linux(ports: .any)
        policy.listenHost = LoopbackHarness.host
        let session = SyncSession(
            name: "deaf",
            policy: policy,
            trust: InMemoryTrustStore(),
            history: FakeHistoryStore(),
            fileSync: FileSyncPolicy(),
            transfers: TransferMonitor(),
            discovery: { throw unavailable },
            clipboard: { _, _ in nil },
            log: { _ in }
        )
        try await session.setEnabled(true)
        let reason = try await session.when { state in
            if case .discovery(let error)? = state.problems.first { error as? DiscoveryError } else { nil }
        }
        #expect(reason == unavailable)
        #expect(await session.state.syncPort != nil)
        try await session.setEnabled(false)
    }
}
