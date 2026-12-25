import Foundation
import SkrepkaCore
import SkrepkaSync
import Testing

@Suite("A copy as a live push")
struct ClipItemLivePushTests {
    private let device = SyncDeviceID(certificateDER: Data("this device".utf8))
    private let storedAt = Date(timeIntervalSince1970: 1_800_000_000)

    private func item(_ representations: [String: Data]) -> ClipItem {
        ClipItem(
            kind: .file,
            text: "shot.png",
            payload: ClipPayload(representations: representations),
            createdAt: storedAt.addingTimeInterval(60)
        )
    }

    private var stored: ClipSummary {
        ClipSummary(
            id: UUID(),
            kind: .imageFile,
            text: "shot.png",
            sourceBundleID: nil,
            createdAt: storedAt,
            isPinned: false,
            isConcealed: false,
            imageSize: nil,
            byteCount: nil,
            fileCount: 1,
            hasThumbnail: false
        )
    }

    @Test("the bytes are the copy's; the kind, the time and the file count are the stored row's")
    func describesTheStoredRow() throws {
        let text = Data("shot".utf8)
        let push = try #require(
            item(["public.utf8-plain-text": text, "com.apple.flat-rtfd": Data([1])])
                .livePush(storedAs: stored, from: device))

        #expect(Array(push.payloads.values) == [text])
        #expect(push.meta.representations.map(\.byteCount) == [text.count])
        #expect(push.meta.kind == ClipKind.imageFile.rawValue)
        #expect(push.meta.createdAt == storedAt)
        #expect(push.meta.fileCount == 1)
        #expect(push.meta.originDeviceID == device)
    }

    @Test("a copy no other platform has a name for is not pushed")
    func nothingToName() {
        #expect(item(["com.apple.flat-rtfd": Data([1])]).livePush(storedAs: stored, from: device) == nil)
    }
}
