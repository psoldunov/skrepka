import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("Concealed picture layers", .temporaryFolders)
struct ConcealedPreviewLayerTests {
    /// Checks that a concealed multi-file picture gives a reason and exposes no layer bytes.
    @Test("concealed picture selections do not expose layer bytes")
    func concealedLayersAreUnavailable() async throws {
        let (daemon, directory) = try ForeignFileWriteTests.daemon()
        let files = [directory.appending(path: "shot.png"), directory.appending(path: "loop.gif")]
        try PictureFilePreviewTests.png.write(to: files[0])
        try PictureFilePreviewTests.gif.write(to: files[1])
        let item = ClipItem(
            kind: .imageFile,
            text: "2 pictures",
            payload: ClipPayload(representations: [:]),
            isConcealed: true,
            fileURLs: files
        )
        try #require(await daemon.store.capture(item))

        let layer = await daemon.previewLayer(.hash(item.contentHash), index: 1, maxBytes: 0)
        #expect(layer.bytes == nil)
        #expect(layer.detail == "that entry is concealed")
    }
}
