import Foundation
import SkrepkaCore
import SkrepkaSync
import Testing

@testable import SkrepkaDaemon

/// A link relayed to a Mac by Universal Clipboard reached Linux with no bytes,
/// and the picker answered "nothing in that entry can be written to a Linux
/// clipboard".
@Suite("A pushed link is handed over as its URL")
struct LinkWriteTests {
    static let url =
        "https://www.inherence.dev/admin/intent/edit/id=a2f359826b8646c2bfe117236028a5f5;type=resource"
    /// The identity the Mac gave that row: its kind and its text, hashed.
    static let hash = "4053b993622769695e2e10baedb7349e36fce4737f0673517cffb3fbbff4d060"

    @Test("a pushed link with no bytes is handed over as its URL")
    func pushedBareLinkIsHandedOver() async throws {
        let (daemon, _) = try ForeignFileWriteTests.daemon()
        let device = try #require(SyncDeviceID(hex: String(repeating: "c", count: SyncDeviceID.hexLength)))
        let stamp = Date()
        let meta = SyncClipMeta(
            contentHash: Self.hash,
            kind: ClipKind.link.rawValue,
            preview: Self.url,
            createdAt: stamp,
            isPinned: LWWRegister(value: false, timestamp: stamp, deviceID: device),
            originDeviceID: device,
            representations: []
        )
        let generation = await daemon.syncGeneration
        await daemon.awaitBytes(meta.contentHash)

        let targets = await daemon.handoffTargets(
            meta, payloads: [:], generation: generation, requiringClipboard: false)

        #expect(targets == ["text/plain;charset=utf-8": Data(Self.url.utf8)])
    }
}
