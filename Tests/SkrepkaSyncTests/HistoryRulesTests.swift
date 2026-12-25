import Foundation
import Testing

@testable import SkrepkaSync

/// Every decision ``HistoryRules`` makes about one row, with no store.
@Suite("History rules")
struct HistoryRulesTests {
    static let now = Date(timeIntervalSince1970: 1_700_000_000)
    static let hash = String(repeating: "a", count: 64)
    static let here = SyncFixtures.deviceA
    static let peer = SyncFixtures.deviceB

    static func at(_ offset: TimeInterval) -> Date { now.addingTimeInterval(offset) }

    static func offer(
        kind: String = "text", at date: Date = now, concealed: Bool = false, fileCount: Int? = nil
    ) -> SyncClipMeta {
        SyncClipMeta(
            contentHash: hash,
            kind: kind,
            preview: "offered",
            createdAt: date,
            isPinned: LWWRegister(value: false, timestamp: date, deviceID: peer),
            isConcealed: concealed,
            originDeviceID: peer,
            fileCount: fileCount
        )
    }

    /// A copy made here, before anything else touched the row.
    static func copy(
        kind: String = "text", at date: Date = now, concealed: Bool = false, files: [String]? = nil
    ) -> ClipState {
        var clip = ClipState(offer(kind: kind, at: date, concealed: concealed))
        clip.text = "copied"
        clip.pinnedAt = nil
        clip.pinnedBy = nil
        clip.originDeviceID = here.hex
        clip.fileURLStrings = files
        return clip
    }

    /// ``HistoryRules/copied(_:provenKind:onto:deletion:now:)`` at ``now``.
    private static func copied(
        _ copy: ClipState,
        provenKind: String? = nil,
        onto held: ClipState? = nil,
        deletion: Tombstone? = nil
    ) -> ClipState {
        HistoryRules.copied(copy, provenKind: provenKind, onto: held, deletion: deletion, now: now)
    }

    static func deletion(at date: Date) -> Tombstone {
        Tombstone(contentHash: hash, deletedAt: date, deviceID: peer)
    }

    // MARK: - Copies

    @Test(
        "A copy is dated after a live deletion of the same content",
        arguments: [
            (deletedAt: nil, expected: 0),
            (deletedAt: -1, expected: 0),
            (deletedAt: 0, expected: 0.001),
            (deletedAt: 60, expected: 60.001),
        ] as [(deletedAt: TimeInterval?, expected: TimeInterval)])
    func copyOutlivesADeletion(deletedAt: TimeInterval?, expected: TimeInterval) {
        for held in [nil, Self.copy(at: Self.at(-100))] {
            let clip = Self.copied(
                Self.copy(), onto: held, deletion: deletedAt.map { Self.deletion(at: Self.at($0)) })
            #expect(WireTimestamp(clip.createdAt) == WireTimestamp(Self.at(expected)))
        }
    }

    @Test("An expired deletion does not redate a copy")
    func expiredDeletionIsIgnored() {
        let old = Self.at(-SyncLimits.tombstoneRetention)
        let clip = Self.copied(Self.copy(at: old), deletion: Self.deletion(at: old))
        #expect(clip.createdAt == old)
    }

    @Test(
        "A repeat copy relabels a row only when something read the files",
        arguments: [
            (held: "file", proven: "folder", expected: "folder"),
            (held: "file", proven: "imageFile", expected: "imageFile"),
            (held: "imageFile", proven: nil, expected: "imageFile"),
            (held: "folder", proven: nil, expected: "folder"),
            (held: "folder", proven: "file", expected: "file"),
        ] as [(held: String, proven: String?, expected: String)])
    func provenKindWins(held: String, proven: String?, expected: String) {
        let clip = Self.copied(Self.copy(kind: "file"), provenKind: proven, onto: Self.copy(kind: held))
        #expect(clip.kind == expected)
    }

    @Test("A repeat copy fills what the row lacks and keeps what it has")
    func repeatCopyCoalesces() {
        var held = Self.copy()
        held.sourceBundleID = "first.app"
        held.imageWidth = 640
        var again = Self.copy()
        again.imageWidth = 8
        again.imageHeight = 480

        let clip = Self.copied(again, onto: held)
        #expect(clip.sourceBundleID == "first.app")
        #expect(clip.imageWidth == 640)
        #expect(clip.imageHeight == 480)

        again.sourceBundleID = "second.app"
        let named = Self.copied(again, onto: held)
        #expect(named.sourceBundleID == "second.app")
    }

    @Test(
        "Concealment sticks, whichever copy carried it",
        arguments: [(true, false), (false, true), (true, true)])
    func concealmentSticks(held: Bool, copy: Bool) {
        let clip = Self.copied(Self.copy(concealed: copy), onto: Self.copy(concealed: held))
        #expect(clip.isConcealed)
    }

    @Test("Only a file copy relists and renames the row")
    func fileCopyRelists() {
        var held = Self.copy(kind: "file")
        held.text = "old names"
        let files = Self.copy(kind: "file", files: ["file:///a", "file:///b"])
        let relisted = Self.copied(files, onto: held)
        #expect(relisted.fileURLStrings == files.fileURLStrings)
        #expect(relisted.text == "copied")

        let richText = Self.copy(kind: "richText", files: ["file:///a"])
        let kept = Self.copied(richText, onto: ClipState(Self.offer(kind: "richText")))
        #expect(kept.fileURLStrings == nil)
        #expect(kept.text == "offered")
    }

    // MARK: - Offers

    @Test("Concealed content is refused, offered or held")
    func concealedIsRefused() {
        #expect(HistoryRules.admits(Self.offer(), onto: nil, deletion: nil, now: Self.now))
        #expect(HistoryRules.admits(Self.offer(), onto: Self.copy(), deletion: nil, now: Self.now))
        #expect(!HistoryRules.admits(Self.offer(concealed: true), onto: nil, deletion: nil, now: Self.now))
        #expect(
            !HistoryRules.admits(Self.offer(), onto: Self.copy(concealed: true), deletion: nil, now: Self.now)
        )
    }

    @Test(
        "A live deletion refuses only the versions it covers",
        arguments: [
            (deletedAt: -1, admitted: true),
            (deletedAt: 0, admitted: false),
            (deletedAt: 1, admitted: false),
        ] as [(deletedAt: TimeInterval, admitted: Bool)])
    func deletionRefusesWhatItCovers(deletedAt: TimeInterval, admitted: Bool) {
        let deletion = Self.deletion(at: Self.at(deletedAt))
        #expect(
            HistoryRules.admits(Self.offer(), onto: nil, deletion: deletion, now: Self.now) == admitted)
        #expect(
            HistoryRules.admits(
                Self.offer(), onto: nil, deletion: deletion, now: Self.at(SyncLimits.tombstoneRetention + 2)))
    }

    @Test("An offer never moves a row back in time")
    func offerNeverMovesARowBack() {
        let held = Self.copy(at: Self.at(5))
        #expect(HistoryRules.received(Self.offer(), onto: held, picture: nil) == held)
        let newer = HistoryRules.received(Self.offer(at: Self.at(9)), onto: held, picture: nil)
        #expect(newer.createdAt == Self.at(9))
    }

    @Test(
        "A picture makes a lone file an image, and leaves other kinds alone",
        arguments: [
            (kind: "file", fileCount: nil, expected: "imageFile"),
            (kind: "file", fileCount: 1, expected: "imageFile"),
            (kind: "file", fileCount: 3, expected: "file"),
            (kind: "imageFile", fileCount: nil, expected: "imageFile"),
            (kind: "image", fileCount: nil, expected: "image"),
            (kind: "folder", fileCount: nil, expected: "folder"),
            (kind: "richText", fileCount: nil, expected: "richText"),
        ] as [(kind: String, fileCount: Int?, expected: String)])
    func pictureProvesAnImage(kind: String, fileCount: Int?, expected: String) {
        let isImage = expected.hasPrefix("image")
        let offer = Self.offer(kind: kind, fileCount: fileCount)
        // The row may know it holds several files when the peer's offer does not say.
        for (meta, held) in [(offer, nil), (Self.offer(kind: kind), ClipState(offer))] {
            let clip = HistoryRules.received(meta, onto: held, picture: (width: 12, height: 8))
            #expect(clip.kind == expected)
            #expect(clip.imageWidth == (isImage ? 12 : nil))
            #expect(clip.imageHeight == (isImage ? 8 : nil))
        }
    }

    // MARK: - Deletions

    @Test("A deletion is dated no earlier than its row, and never names a secret")
    func deletionTombstone() {
        func tombstone(createdAt: Date, isConcealed: Bool) -> Tombstone? {
            HistoryRules.tombstone(
                deleting: Self.hash,
                createdAt: createdAt,
                isConcealed: isConcealed,
                by: Self.here,
                now: Self.now
            )
        }
        #expect(tombstone(createdAt: Self.at(-5), isConcealed: false)?.deletedAt == Self.now)
        #expect(tombstone(createdAt: Self.at(120), isConcealed: false)?.deletedAt == Self.at(120))
        #expect(tombstone(createdAt: Self.at(-5), isConcealed: true) == nil)
    }
}
