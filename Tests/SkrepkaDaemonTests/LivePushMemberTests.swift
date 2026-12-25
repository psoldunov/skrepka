import Foundation
import SkrepkaIPC
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// `SetLivePush`, and the two `PeerDocument` fields a settings window draws
/// its switch from.
@Suite("Live push per device, over the bus", .temporaryFolders)
struct LivePushMemberTests {
    static func peer(seed: UInt8, platform: PeerPlatform = .macos) -> PairedPeer {
        PairedPeer(
            certificateDER: Data(repeating: seed, count: 32),
            deviceName: "peer-\(seed)",
            platform: platform,
            pairedAt: Date()
        )
    }

    @Test("a choice is recorded against the device it names, and its row shows it")
    func choiceIsStoredAndShown() async throws {
        let daemon = try DaemonLifecycleTests.daemon()
        let peer = Self.peer(seed: 11)
        try await daemon.trust.savePairedPeer(peer)
        let before = try #require(await daemon.peersDocument().peers.first)
        #expect(before.livePush)
        #expect(before.livePushChoice == PeerDocument.LivePushChoiceName.followsPlatformDefault)

        let off = await daemon.setLivePush(device: peer.deviceID.fingerprint, choice: .off)
        #expect(off.ok)
        #expect(off.subject == peer.deviceID.fingerprint)
        #expect(off.detail == "live clipboard is off for peer-11")
        #expect(try await daemon.trust.livePushChoice(for: peer.deviceID) == .off)

        let after = try #require(await daemon.peersDocument().peers.first)
        #expect(!after.livePush)
        #expect(after.livePushChoice == PeerDocument.LivePushChoiceName.off)
    }

    @Test(
        "a selector that names no single paired device changes nothing",
        arguments: ["", "  ", "no-such-device"]
    )
    func unknownDeviceIsRefused(_ selector: String) async throws {
        let daemon = try DaemonLifecycleTests.daemon()
        let peer = Self.peer(seed: 12)
        try await daemon.trust.savePairedPeer(peer)

        let answer = await daemon.setLivePush(device: selector, choice: .off)
        let stored = try await daemon.trust.livePushChoice(for: peer.deviceID)

        #expect(answer.ok == false)
        #expect(stored == .followsPlatformDefault)
    }

    /// `SkrepkaIPC` cannot import `SkrepkaSync`, so its names are a second
    /// spelling of the sync core's; this is what keeps the two one list.
    @Test("the bus names are exactly the sync core's cases")
    func namesMatchTheSyncModel() {
        let choices: Set = [
            PeerDocument.LivePushChoiceName.followsPlatformDefault,
            PeerDocument.LivePushChoiceName.on,
            PeerDocument.LivePushChoiceName.off,
        ]
        #expect(choices == Set(LivePushChoice.allCases.map(\.rawValue)))

        let defaults: Set = [
            PeerDocument.LivePushDefaultName.on,
            PeerDocument.LivePushDefaultName.offBetweenAppleDevices,
            PeerDocument.LivePushDefaultName.offForUnrecognisedPlatform,
        ]
        #expect(defaults == Set(LivePushDefault.allCases.map(Daemon.wireName)))
    }

    @Test("a peer from a version-1 daemon still decodes, with no live-push detail")
    func olderDocumentDecodes() throws {
        let json = """
            {"deviceID":"ab","fingerprint":"AB","isAcceptingPairing":false,"isPaired":true,\
            "isSighted":true,"linkState":"synced","livePush":true,"name":"mac","platform":"macos"}
            """
        let decoded = try SkrepkaDocumentCoding.decoder().decode(PeerDocument.self, from: Data(json.utf8))
        #expect(decoded.livePush)
        #expect(decoded.livePushChoice == nil)
        #expect(decoded.livePushDefault == nil)
    }
}
