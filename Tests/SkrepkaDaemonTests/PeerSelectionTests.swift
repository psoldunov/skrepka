import Foundation
// For `ActionDocument.ok` / `.detail`. Swift 6's MemberImportVisibility wants
// the module that declares a member imported here, not merely somewhere in the
// target.
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// A blank device selector must select nothing.
///
/// `hasPrefix("")` is true of every string, so an empty fingerprint used to
/// match the whole paired set and the whole sighted set: `skrepka unpair ""`
/// forgot the only paired peer, and `skrepka pair --peer ""` dialled whichever
/// device happened to be visible. Both selectors are asserted here rather than
/// in the CLI, because the daemon is the authority — anything on the session
/// bus can call these members.
@Suite("A blank fingerprint selects nothing", .temporaryFolders)
struct PeerSelectionTests {
    // MARK: - Dialling

    @Test(
        "no sighting matches a blank selector",
        arguments: ["", " ", "\t", "\n", "   \n "]
    )
    func aBlankSelectorMatchesNoSighting(_ blank: String) {
        let peer = SyncFixtures.stranger("a stranger", named: "a peer")
        #expect(Daemon.sighted(matching: blank, in: [peer]) == nil)
        // And the same table still resolves a real prefix, so the guard has not
        // simply broken matching.
        #expect(Daemon.sighted(matching: String(peer.id.hex.prefix(4)), in: [peer])?.id == peer.id)
    }

    @Test("a paired device that is not in sight cannot be dialled")
    func absentDeviceIsNotSighted() {
        let absent = SyncFixtures.peer(SyncFixtures.paired("a Mac", named: "BigMac"), isSighted: false)
        #expect(Daemon.sighted(matching: absent.id.fingerprint, in: [absent]) == nil)
    }

    @Test("a blank selector is refused before the network is consulted")
    func aBlankSelectorCannotBeDialled() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let refusal = await #expect(throws: PairError.self) {
            _ = try await daemon.pair(withFingerprint: "  ")
        }
        #expect(refusal?.description == PairError.noDeviceNamed.description)
    }

    // MARK: - Unpairing

    @Test(
        "unpairing with a blank selector forgets nothing",
        arguments: ["", " ", "\n"]
    )
    func aBlankSelectorForgetsNothing(_ blank: String) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let peer = LivePushMemberTests.peer(seed: 7)
        try await daemon.trust.savePairedPeer(peer)

        let answer = await daemon.unpair(fingerprint: blank)

        #expect(answer.ok == false)
        #expect(answer.detail == Daemon.blankSelectorDetail)
        // The point of the whole test: the peer is still paired.
        let remaining = try await daemon.trust.pairedPeers()
        #expect(remaining.count == 1)
    }

    /// The other half — the guard refuses blanks and nothing else.
    @Test("a real fingerprint still forgets the device it names")
    func aRealSelectorStillWorks() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let peer = LivePushMemberTests.peer(seed: 8)
        try await daemon.trust.savePairedPeer(peer)

        let answer = await daemon.unpair(fingerprint: peer.deviceID.fingerprint)

        #expect(answer.ok)
        let remaining = try await daemon.trust.pairedPeers()
        #expect(remaining.isEmpty)
    }

    @Test("a device that may only list this one can be forgotten too, which ends the warning")
    func aOneSidedDeviceCanBeForgotten() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let deck = LivePushMemberTests.peer(seed: 9).deviceID
        _ = await daemon.session.inTurn { $0.oneSided[deck] = "steamdeck" }

        let answer = await daemon.unpair(fingerprint: deck.fingerprint)

        #expect(answer.ok)
        #expect(answer.detail == "forgot steamdeck")
        #expect(await daemon.session.state.problems.isEmpty)
        #expect(await daemon.setLivePush(device: deck.fingerprint, choice: .on).ok == false)
    }
}
