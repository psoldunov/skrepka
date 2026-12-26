import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

/// The ways a pairing this device started comes to nothing, and what each one
/// leaves behind.
@Suite("SyncSession pairings that fail", .temporaryFolders)
struct SyncSessionPairingEndTests {
    @Test("A dial that never completes ends at the limit, with its connection closed")
    func timesOut() async throws {
        let (alpha, beta) = try await twoDevices { $0.pairingLimit = .seconds(1) }
        let silent = try await SilentListener()
        defer { silent.stop() }
        try await beta.acceptPairing(from: alpha)
        await alpha.discovery.misdirect(beta.deviceID, to: silent.port)

        await #expect { try await alpha.session.pair(beta.deviceID) } throws: {
            if case SyncSessionError.timedOut = $0 { true } else { false }
        }
        try await silent.closures.next()
        #expect(await alpha.session.state.oneSided.isEmpty)
    }

    @Test("A peer whose user takes too long is hung up on, and cannot have saved anything")
    func timesOutOnThePeersUser() async throws {
        let (alpha, beta) = try await twoDevices { $0.pairingLimit = .seconds(3) }
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let asked = try await beta.whenAsked()

        await #expect { try await offer.value } throws: {
            if case SyncSessionError.timedOut = $0 { true } else { false }
        }
        try await beta.when { $0.proposals.isEmpty }
        await #expect(throws: SyncSessionError.self) {
            try await beta.session.answer(asked.id, accept: true)
        }
        #expect(await alpha.session.state.oneSided.isEmpty)
    }

    /// Awake again, the peer's accept arrives while this side is hanging up.
    /// Still asleep, nothing tells this side what the peer has saved.
    @Test("An accept that only this device missed is warned about", arguments: [true, false])
    func warnsAfterAMissedAccept(wakes: Bool) async throws {
        let (alpha, beta) = try await twoDevices { $0.pairingLimit = .seconds(3) }
        try await beta.acceptPairing(from: alpha)
        let window = try #require(await beta.session.state.window)
        let relay = try await SleepyRelay(to: window.port)
        await alpha.discovery.misdirect(beta.deviceID, to: relay.port)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        let asked = try await beta.whenAsked()
        try await relay.sleep()
        try await beta.session.answer(asked.id, accept: true)
        #expect(await beta.session.state.isPaired(with: alpha))

        await #expect { try await offer.value } throws: {
            if case SyncSessionError.timedOut = $0 { true } else { false }
        }
        if wakes { relay.wake() }
        try await alpha.when { $0.oneSided == [beta.deviceID] }
    }

    @Test("Off ends a dial at once and leaves nothing dialling")
    func offEndsADial() async throws {
        let (alpha, beta) = try await twoDevices()
        let silent = try await SilentListener()
        defer { silent.stop() }
        try await beta.acceptPairing(from: alpha)
        await alpha.discovery.misdirect(beta.deviceID, to: silent.port)

        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        try await silent.arrivals.next()
        try await alpha.session.setEnabled(false)
        await #expect {
            try await offer.value
        } throws: {
            if case SyncSessionError.off = $0 { true } else { false }
        }
        try await silent.closures.next()
        let state = await alpha.session.state
        #expect(!state.isOn)
        #expect(state.proposals.isEmpty)
        #expect(await alpha.discovery.published == nil)
    }

    @Test("Turning an accepted offer down on purpose raises no warning")
    func quietAfterRefusing() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        try await beta.session.answer(try await beta.whenAsked().id, accept: true)
        try await alpha.session.answer(try await offer.value.id, accept: false)
        let state = await alpha.session.state
        #expect(state.oneSided.isEmpty)
        #expect(state.proposals.isEmpty)
    }

    @Test("An accepted offer nobody here answered warns until the device is forgotten")
    func warnsAfterNoAnswer() async throws {
        let network = FakeNetwork()
        let alpha = try SessionDevice("alpha", on: network) { $0.answerLimit = .milliseconds(200) }
        let beta = try SessionDevice("beta", on: network)
        for device in [alpha, beta] { try await device.session.setEnabled(true) }
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        try await beta.session.answer(try await beta.whenAsked().id, accept: true)
        _ = try await offer.value
        try await alpha.when { $0.oneSided == [beta.deviceID] }

        try await alpha.session.unpair(beta.deviceID)
        #expect(await alpha.session.state.oneSided.isEmpty)
    }

    @Test("Turning sync off under an accepted offer warns until the two pair")
    func warnsAfterOff() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        try await beta.session.answer(try await beta.whenAsked().id, accept: true)
        _ = try await offer.value
        try await alpha.session.setEnabled(false)
        #expect(await alpha.session.state.oneSided == [beta.deviceID])

        try await alpha.session.setEnabled(true)
        try await alpha.pair(with: beta)
        #expect(await alpha.session.state.oneSided.isEmpty)
    }

    @Test("An offer that cannot be saved is an error with the same warning")
    func warnsAfterAFailedSave() async throws {
        let (alpha, beta) = try await twoDevices()
        await alpha.trust.failSaves()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        try await beta.session.answer(try await beta.whenAsked().id, accept: true)
        let offered = try await offer.value
        await #expect { try await alpha.session.answer(offered.id, accept: true) } throws: {
            if case SyncSessionError.notRecorded = $0 { true } else { false }
        }
        let state = await alpha.session.state
        #expect(state.oneSided == [beta.deviceID])
        #expect(!state.isPaired(with: beta))
    }

    @Test("Hanging up on a user who has not decided takes their prompt away")
    func hangsUp() async throws {
        let (alpha, beta) = try await twoDevices()
        try await beta.acceptPairing(from: alpha)
        let offer = Task { try await alpha.session.pair(beta.deviceID) }
        _ = try await beta.whenAsked()
        let offered = try await alpha.when { $0.proposals.first }
        try await alpha.session.answer(offered.id, accept: false)
        await #expect {
            try await offer.value
        } throws: {
            if case SyncSessionError.proposalGone = $0 { true } else { false }
        }
        try await beta.when { $0.proposals.isEmpty }
    }

    @Test("One prompt at a time turns away a second, from either direction")
    func oneAtATime() async throws {
        let network = FakeNetwork()
        let busy = try SessionDevice("busy", on: network) { $0.prompts = .oneAtATime }
        let first = try SessionDevice("first", on: network)
        let second = try SessionDevice("second", on: network)
        for device in [busy, first, second] { try await device.session.setEnabled(true) }
        try await busy.acceptPairing(from: first)
        try await busy.when { $0.peer(second.deviceID)?.sighting != nil }
        try await second.when { $0.peer(busy.deviceID)?.sighting?.advertisement.isAcceptingPairing == true }

        let offer = Task { try await first.session.pair(busy.deviceID) }
        let asked = try await busy.whenAsked()
        await #expect(throws: PairingError.rejectedByPeer) {
            try await second.session.pair(busy.deviceID)
        }
        try await second.acceptPairing(from: busy)
        await #expect {
            try await busy.session.pair(second.deviceID)
        } throws: {
            if case SyncSessionError.busy = $0 { true } else { false }
        }
        #expect(await busy.session.state.proposals.map(\.id) == [asked.id])
        try await busy.session.answer(asked.id, accept: true)
        _ = try await offer.value
    }
}
