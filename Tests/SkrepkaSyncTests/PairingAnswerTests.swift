import Foundation
import Testing

@testable import SkrepkaSync

/// The checks ``SyncInitiator`` runs on the answer a peer gives it.
///
/// Every one of them is a `guard` over a value the peer chose, which is the
/// class of code that works perfectly and protects nothing: invert
/// `expected == remoteString` in ``SyncInitiator/pair(at:)`` and a pairing still
/// completes, a string still appears on screen, and no test that only exercises
/// the happy path notices. So each guard gets a peer that lies in exactly one
/// way and nothing else.
///
/// The lying peer is built out of ``SyncConnection/sendUnframed(_:)`` on the far
/// end of a real loopback tunnel, so what is under test is the initiator's own
/// logic rather than a mock's. The mirror-image rule on the responder — that a
/// pairing is bound to the certificate the tunnel presented — is in
/// ``TunnelBindingTests``.
@Suite("Pairing answers")
struct PairingAnswerTests {
    /// Checks that a trust-store write failure leaves the initiator without a confirmation.
    @Test("A failed pin save prevents pairing confirmation")
    func failedPinSavePreventsConfirmation() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)
        let trust = PairingTestTrustStore(identity: harness.serverIdentity, failsOnSave: true)
        let responder = harness.responder(for: pair.serverSide, trust: trust)
        try await pair.client.send(Self.request(from: harness))

        await #expect(throws: PairingTestTrustStore.Failure.cannotWrite) {
            try await responder.serve()
        }
        await pair.serverSide.close()
        #expect(try await pair.client.receive() == nil)
        #expect(await trust.pairedPeers().isEmpty)
        await pair.close()
    }

    /// Checks that a broken confirmation write rolls back only a pin created by that attempt.
    @Test("A failed confirmation send removes a new pin and keeps an existing pin", arguments: [false, true])
    func failedConfirmationRollsBackNewPin(previouslyPaired: Bool) async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)
        let trust = PairingTestTrustStore(identity: harness.serverIdentity)
        let deviceID = harness.clientIdentity.deviceID
        if previouslyPaired {
            try await trust.savePairedPeer(
                PairedPeer(
                    certificateDER: harness.clientIdentity.certificateDER,
                    deviceName: "already paired",
                    platform: .linux,
                    pairedAt: harness.now.addingTimeInterval(-60)
                )
            )
        }
        let savesBeforePairing = await trust.saveCount
        let responder = harness.responder(for: pair.serverSide, trust: trust) { _ in
            await pair.serverSide.close()
            return true
        }
        try await pair.client.send(Self.request(from: harness))

        await #expect(throws: (any Error).self) { try await responder.serve() }
        #expect(await trust.saveCount == savesBeforePairing + 1)
        #expect((await trust.pairedPeer(deviceID) != nil) == previouslyPaired)
        await pair.close()
    }

    /// Builds the loopback client's pairing request from the identity bound to its tunnel.
    private static func request(from harness: LoopbackHarness) -> SyncMessage {
        .pairRequest(
            PairRequest(
                deviceID: harness.clientIdentity.deviceID,
                deviceName: "client",
                platform: .linux,
                certificateDER: harness.clientIdentity.certificateDER,
                pairedAt: harness.now
            )
        )
    }

    @Test("A pairConfirm carrying a different short authentication string is refused")
    func refusesAMismatchedShortAuthenticationString() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)

        let expected = ShortAuthString.derive(
            publicKeys: [
                harness.clientIdentity.publicKeyBytes,
                harness.serverIdentity.publicKeyBytes,
            ],
            pairedAt: harness.now
        )
        let lie = "0000-0000"
        try await pair.serverSide.sendUnframed(
            Array(
                FrameCodec.encode(
                    .pairConfirm(
                        deviceID: harness.serverIdentity.deviceID,
                        accepted: true,
                        shortAuthenticationString: lie
                    )
                )
            )
        )

        let initiator = try harness.initiator(for: pair.client, expecting: nil)
        let pairedAt = harness.now
        await #expect(
            throws: PairingError.shortAuthenticationStringMismatch(local: expected, remote: lie)
        ) {
            _ = try await initiator.pair(at: pairedAt)
        }
        await pair.close()
    }

    @Test("A pairConfirm naming a device other than the tunnel's is refused")
    func refusesAConfirmFromAnotherDevice() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)

        // A relay's shape: the confirm is well formed and the string in it is
        // even correct, but it claims to come from a device that is not the one
        // holding the other end of this tunnel.
        let expected = ShortAuthString.derive(
            publicKeys: [
                harness.clientIdentity.publicKeyBytes,
                harness.serverIdentity.publicKeyBytes,
            ],
            pairedAt: harness.now
        )
        try await pair.serverSide.sendUnframed(
            Array(
                FrameCodec.encode(
                    .pairConfirm(
                        deviceID: harness.clientIdentity.deviceID,
                        accepted: true,
                        shortAuthenticationString: expected
                    )
                )
            )
        )

        let initiator = try harness.initiator(for: pair.client, expecting: nil)
        let pairedAt = harness.now
        await #expect(
            throws: PairingError.identityChangedInsideTunnel(
                before: harness.serverIdentity.deviceID,
                after: harness.clientIdentity.deviceID
            )
        ) {
            _ = try await initiator.pair(at: pairedAt)
        }
        await pair.close()
    }

    @Test("A peer that declines is reported as declining rather than as a fault")
    func reportsARefusalByThePeer() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)

        try await pair.serverSide.sendUnframed(
            Array(
                FrameCodec.encode(
                    .pairConfirm(
                        deviceID: harness.serverIdentity.deviceID,
                        accepted: false,
                        shortAuthenticationString: "0000-0000"
                    )
                )
            )
        )

        let initiator = try harness.initiator(for: pair.client, expecting: nil)
        let pairedAt = harness.now
        await #expect(throws: PairingError.rejectedByPeer) {
            _ = try await initiator.pair(at: pairedAt)
        }
        await pair.close()
    }

    @Test("An initiator pointed at one device refuses a tunnel to another")
    func refusesATunnelToTheWrongPairedPeer() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID])
        )

        // What a spoofed Bonjour answer buys an attacker: the tunnel lands on a
        // device that is genuinely paired, just not the one that was dialled.
        // Every layer below notices nothing, because `.pinned` carries the whole
        // paired set and this peer is in it.
        let elsewhere = try DeviceCertificate.generate()
        #expect(
            throws: PairingError.reachedTheWrongPeer(
                expected: elsewhere.deviceID,
                reached: harness.serverIdentity.deviceID
            )
        ) {
            _ = try harness.initiator(for: pair.client, expecting: elsewhere.deviceID)
        }
        await pair.close()
    }
}

/// A trust store that records successful writes and can reject a pin save.
private actor PairingTestTrustStore: TrustStore {
    enum Failure: Error {
        case cannotWrite
    }

    private let identity: DeviceCertificate
    private let failsOnSave: Bool
    private var peers: [SyncDeviceID: PairedPeer] = [:]
    private(set) var saveCount = 0

    /// Uses the server's certificate and optionally fails every pin save.
    init(identity: DeviceCertificate, failsOnSave: Bool = false) {
        self.identity = identity
        self.failsOnSave = failsOnSave
    }

    /// Returns the server's certificate.
    func localIdentity() -> DeviceCertificate { identity }

    /// Returns all pins currently held.
    func pairedPeers() -> [PairedPeer] { Array(peers.values) }

    /// Returns the pin for the given device, if held.
    func pairedPeer(_ deviceID: SyncDeviceID) -> PairedPeer? { peers[deviceID] }

    /// Records a successful write of the given pin, or throws the injected failure.
    func savePairedPeer(_ peer: PairedPeer) throws {
        guard !failsOnSave else { throw Failure.cannotWrite }
        peers[peer.deviceID] = peer
        saveCount += 1
    }

    /// Ignores proven identities because pairing carries none.
    func refreshPeerIdentity(_ identity: PeerIdentity) {}

    /// Removes the pin for the given device.
    func forgetPairedPeer(_ deviceID: SyncDeviceID) { peers[deviceID] = nil }

    /// Returns nil for every device because pairing does not read protocol marks.
    func highestProtocolVersion(for deviceID: SyncDeviceID) -> ProtocolVersion? { nil }

    /// Ignores protocol mark writes because pairing does not set them.
    func recordProtocolVersion(_ version: ProtocolVersion, for deviceID: SyncDeviceID) {}

    /// Returns the default live-push choice for any device.
    func livePushChoice(for deviceID: SyncDeviceID) -> LivePushChoice { .followsPlatformDefault }

    /// Ignores live-push preference writes because pairing does not set them.
    func setLivePushChoice(_ choice: LivePushChoice, for deviceID: SyncDeviceID) {}
}
