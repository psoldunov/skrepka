import Dispatch
import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("Only written picks supersede pushes", .temporaryFolders, .timeLimit(.minutes(1)))
struct PickHandoverTests {
    private static let imageKey = RepresentationKey(canonical: "image/png", origin: "public.png")

    /// Delivers pending bytes after a pick refused either a missing payload or an absent hash.
    /// - Parameter missingHash: Whether the selector names no row rather than the payloadless row.
    @Test(arguments: [false, true])
    func refusedPickPreservesPush(missingHash: Bool) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let clipboard = RecordingSession()
        await daemon.use(clipboard)
        let meta = Self.imageMeta()
        let arrivedAt = Date().addingTimeInterval(-2)
        await daemon.store.setLocalDeviceID(SyncDeviceID(certificateDER: Data("local".utf8)))
        try await daemon.store.mergeRemote(items: [meta], tombstones: [], receivedAt: arrivedAt)
        #expect(try await daemon.store.listing().count == 1)
        let hash = missingHash ? String(repeating: "f", count: 64) : meta.contentHash
        #expect(await !daemon.copy(.hash(hash)).ok)
        let deliver = try #require(
            await daemon.handoff(
                meta,
                payloads: [Self.imageKey: ForeignFileWriteTests.png],
                arrivedAt: arrivedAt))
        await deliver()
        #expect(await clipboard.payloads["image/png"] == ForeignFileWriteTests.png)
    }

    /// Writes an arriving push during preparation and then lets the user's pick replace it.
    @Test
    func preparingPickWinsAfterPush() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let clipboard = RecordingSession()
        await daemon.use(clipboard)
        let payload = ClipPayload(representations: [PasteboardType.string: Data("picked".utf8)])
        await daemon.store.capture(ClipItem(kind: .text, text: "picked", payload: payload))
        let arrivedAt = Date().addingTimeInterval(-2)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let pick = Task { await daemon.copy(.position(1)) }
        while await daemon.latestPick < 1 { await Task.yield() }
        let deliver = try #require(
            await daemon.handoff(
                Self.imageMeta(),
                payloads: [Self.imageKey: ForeignFileWriteTests.png],
                arrivedAt: arrivedAt))
        await deliver()
        #expect(await clipboard.payloads["image/png"] == ForeignFileWriteTests.png)
        release.signal()
        await hold.value
        #expect(await pick.value.ok)
        #expect(await clipboard.payloads["text/plain;charset=utf-8"] == Data("picked".utf8))
    }

    /// Describes a screenshot whose bytes arrive separately from its row.
    /// - Returns: Foreign image metadata with an advertised PNG representation.
    private static func imageMeta() -> SyncClipMeta {
        let device = SyncDeviceID(certificateDER: Data("peer".utf8))
        return SyncClipMeta(
            contentHash: String(repeating: "a", count: 64),
            kind: ClipKind.image.rawValue,
            preview: "screenshot",
            createdAt: Date(),
            isPinned: .neverPinned(on: device),
            originDeviceID: device,
            representations: [
                RepresentationDescriptor(key: imageKey, byteCount: ForeignFileWriteTests.png.count)
            ])
    }
}
