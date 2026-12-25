import Foundation
import NIOCore
import NIOPosix
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

/// First contact through a session, from both sides at once.
@Suite("SyncSession pairing", .temporaryFolders)
struct SyncSessionPairingTests {
    @Test("Two devices show one code, pair, and reach each other")
    func pairs() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)

        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let asked = try await beta.whenAsked()
        let offered = try await alpha.when { $0.proposals.first }
        #expect(offered.stage == .waitingForPeer)
        #expect(offered.code == asked.code)
        #expect(asked.name == "alpha")

        try await beta.session.answer(asked.id, accept: true)
        #expect(await beta.trust.pairedPeer(alpha.deviceID) != nil)
        let accepted = try await offer.value
        #expect(accepted.id == offered.id)
        #expect(accepted.stage == .awaitingAnswer)
        try await alpha.session.answer(accepted.id, accept: true)

        try await alpha.whenSynced(with: beta)
        try await beta.whenSynced(with: alpha)
        let state = await alpha.session.state
        #expect(state.proposals.isEmpty)
        #expect(state.peer(beta.deviceID)?.name == "beta")
        #expect(await beta.session.state.window == nil)
    }

    @Test("Accepting before the other user has decided is refused, and asking twice is one proposal")
    func acceptsOnlyOnceThePeerHas() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let early = try await alpha.when { $0.proposals.first }
        await #expect { try await alpha.session.answer(early.id, accept: true) } throws: {
            if case SyncSessionError.peerHasNotAnswered = $0 { true } else { false }
        }

        try await beta.session.answer(try await beta.whenAsked().id, accept: true)
        let offered = try await offer.value
        #expect(try await alpha.session.pair(beta.deviceID).id == offered.id)
    }

    @Test("An incoming accept that cannot be saved is an error, and pairs nobody")
    func reportsAnUnsavedAccept() async throws {
        let (alpha, beta) = try await twoDevices()
        await beta.trust.failSaves()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let asked = try await beta.whenAsked()

        await #expect { try await beta.session.answer(asked.id, accept: true) } throws: {
            if case SyncSessionError.notRecorded(is FaultyTrustStore.Fault) = $0 { true } else { false }
        }
        await #expect(throws: (any Error).self) { try await offer.value }
        #expect(await beta.session.state.isPaired(with: alpha) == false)
        #expect(await alpha.session.state.isPaired(with: beta) == false)
    }

    @Test("A redial cannot swap the code a user is reading")
    func keepsTheProposalOnARedial() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let asked = try await beta.whenAsked()

        let window = try #require(await beta.session.state.window)
        await #expect(throws: PairingError.rejectedByPeer) {
            try await Self.dialAgain(as: alpha, port: window.port)
        }
        #expect(await beta.session.state.proposals == [asked])

        try await beta.session.answer(asked.id, accept: true)
        #expect(try await offer.value.code == asked.code)
    }

    @Test("The peer dialling in replaces this device's own offer to it, and the two pair")
    func incomingReplacesOwnOffer() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        try await beta.session.answer(try await beta.whenAsked().id, accept: true)
        let abandoned = try await offer.value
        try await beta.session.unpair(alpha.deviceID)

        try await alpha.acceptPairing(from: beta)
        let newer = Task { try await beta.session.pair(alpha.deviceID) }
        let asked = try await alpha.whenAsked()
        #expect(await alpha.session.state.proposals == [asked])
        await #expect { try await alpha.session.answer(abandoned.id, accept: true) } throws: {
            if case SyncSessionError.proposalGone = $0 { true } else { false }
        }
        try await alpha.session.answer(asked.id, accept: true)
        try await beta.session.answer(try await newer.value.id, accept: true)
        try await alpha.whenSynced(with: beta)
        #expect(await alpha.session.state.oneSided.isEmpty)
    }

    /// The unpair is given time to finish first, which only the wrong order
    /// lets it do.
    @Test("A device forgotten while its accept is still being saved stays forgotten")
    func unpairOutlastsAnAccept() async throws {
        let (alpha, beta) = try await twoDevices()
        let saving = Checkpoint()
        await beta.trust.beforeSaving { await saving.pass() }
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let asked = try await beta.whenAsked()
        let accept = Task { try await beta.session.answer(asked.id, accept: true) }
        await saving.reached()

        let forget = Task { try await beta.session.unpair(alpha.deviceID) }
        try? await Deadline.run(.milliseconds(300), expiry: HarnessTimeout()) { try await forget.value }
        await saving.open()
        try await accept.value
        try await forget.value
        _ = try await offer.value

        #expect(await beta.session.state.isPaired(with: alpha) == false)
        #expect(await beta.trust.pairedPeer(alpha.deviceID) == nil)
    }

    /// A second connection from `device`, made by hand beside its session.
    private static func dialAgain(as device: SessionDevice, port: Int) async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        defer { group.shutdownGracefully { _ in } }
        let identity = try await device.trust.localIdentity()
        let connection = try await SyncClient.connect(
            host: LoopbackHarness.host, port: port, identity: identity, policy: .pairing, group: group)
        let initiator = try SyncInitiator(
            connection: connection,
            session: PairingSession(
                localIdentity: PeerIdentity(
                    deviceID: identity.deviceID,
                    deviceName: "impostor",
                    platform: .linux,
                    protocolVersion: .current
                ),
                localCertificate: identity),
            trust: device.trust,
            expecting: nil)
        do {
            _ = try await initiator.pair(at: Date())
        } catch {
            await connection.close()
            throw error
        }
        await connection.close()
    }

    @Test("Closing the window refuses the proposal that came through it")
    func closingTheWindowRefuses() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let asked = try await beta.whenAsked()

        await beta.session.closePairing()
        await #expect { try await beta.session.answer(asked.id, accept: true) } throws: {
            if case SyncSessionError.proposalGone = $0 { true } else { false }
        }
        await #expect(throws: PairingError.rejectedByPeer) { try await offer.value }
        #expect(await alpha.session.state.oneSided.isEmpty)
        try await alpha.when { $0.peer(beta.deviceID)?.sighting?.advertisement.isAcceptingPairing == false }
    }

    @Test("A window refuses its proposals when it runs out, and reopening gives a new one")
    func windowsExpire() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha, for: .seconds(2))
        await #expect(throws: PairingError.rejectedByPeer) {
            try await alpha.session.pair(beta.deviceID)
        }
        #expect(await beta.session.state.window == nil)
        try await alpha.pair(with: beta)
        #expect(await beta.session.state.isPaired(with: alpha))
    }

    @Test("Opening an open window only ever extends it")
    func extendsTheWindow() async throws {
        let device = try SessionDevice("alone", on: FakeNetwork())
        try await device.session.setEnabled(true)
        let long = try await device.session.openPairing(for: .seconds(60))
        #expect(try await device.session.openPairing(for: .seconds(1)) == long)
        let longer = try await device.session.openPairing(for: .seconds(120))
        #expect(longer.port == long.port)
        #expect(longer.closesAt > long.closesAt)
    }

    @Test("Nobody answering is a refusal")
    func refusesByDefault() async throws {
        let (alpha, beta) = try await twoDevices { $0.answerLimit = .milliseconds(200) }
        try await beta.acceptPairing(from: alpha)
        await #expect(throws: PairingError.rejectedByPeer) {
            try await alpha.session.pair(beta.deviceID)
        }
        #expect(await beta.session.state.proposals.isEmpty)
    }

    @Test("A device answering for another's address is not asked to pair")
    func checksWhoAnswered() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let mallory = try SessionDevice("mallory", on: FakeNetwork())
        try await mallory.session.setEnabled(true)
        let trap = try await mallory.session.openPairing(for: .seconds(60))
        await alpha.discovery.misdirect(beta.deviceID, to: trap.port)

        await #expect(
            throws: PairingError.reachedTheWrongPeer(expected: beta.deviceID, reached: mallory.deviceID)
        ) { try await alpha.session.pair(beta.deviceID) }
        #expect(await mallory.session.state.proposals.isEmpty)
        #expect(await alpha.session.state.oneSided.isEmpty)
    }
}
