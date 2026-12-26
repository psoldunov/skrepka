import Foundation
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaCore

/// Clear boundaries shared by the persistence engines and capture intake.
@Suite("Copies pending at clear", .temporaryFolders)
struct HistoryClearCaptureTests {
    /// A delayed file preparation must not resurrect cleared history or offer it.
    /// - Parameters:
    ///   - engine: The persistence engine under test.
    ///   - keepingPinned: Whether clear preserves pinned rows.
    @Test(arguments: HistoryStoreEngine.all, [true, false])
    func delayedFile(engine: HistoryStoreEngine, keepingPinned: Bool) async throws {
        let store = try await HistoryStoringTests.makeStore(engine)
        let sink = ClearingCaptureSink(store: store)
        let intake = CaptureIntake()
        let url = TemporaryFolders.path("pending.txt")
        try Data("pending".utf8).write(to: url)
        let file = ClipItem(
            kind: .file,
            text: "pending",
            payload: ClipPayload(representations: [PasteboardType.fileURL: Data(url.absoluteString.utf8)]))
        let pending = await intake.take(.captured(file), into: sink)
        await sink.gate.waitForFirstEntry()
        await store.clear(keepingPinned: keepingPinned)
        await sink.gate.open()

        #expect(await pending.value == .storeFailed)
        #expect(try await store.summaries().isEmpty)
        #expect(await sink.offered.isEmpty)

        let later = ClipItem(kind: .text, text: "later", payload: ClipPayload(representations: [:]))
        #expect(
            await intake.take(.captured(later), into: sink).value == .recorded(contentHash: later.contentHash)
        )
        #expect(try await store.summaries().map(\.text) == ["later"])
        #expect(await sink.offered == ["later"])
    }
}

/// Holds file preparation before persisting through the real history store.
private actor ClearingCaptureSink: CaptureSink {
    let store: any HistoryStoreConforming
    let gate = CheckGate()
    private(set) var offered: [String] = []
    var fileLimit: Int { 0 }

    /// Creates a sink backed by the supplied persistence engine.
    /// - Parameter store: The real store receiving captures.
    init(store: any HistoryStoreConforming) { self.store = store }

    /// Creates a ticket for a newly observed copy.
    /// - Parameter contentHash: The copied content identity.
    /// - Returns: A fresh offer ticket.
    func noteCopy(_ contentHash: String) -> UUID { UUID() }

    /// Accepts notice of refused content without storing it.
    func noteRefusedCopy() {}

    /// Holds file preparation, then asks the store to persist the copy.
    /// - Parameter item: The captured content.
    /// - Returns: The item only when the real store accepts it.
    func record(_ item: ClipItem) async -> ClipItem? {
        if item.kind.isFileSystemEntry { await gate.enter() }
        let prepared = await ImageFileProbe.refining(item)
        return await store.capture(prepared) ? prepared : nil
    }

    /// Stores a displaced file without preparing it.
    /// - Parameter item: The displaced copy.
    /// - Returns: The stored item, or nil when refused.
    func recordUnread(_ item: ClipItem) async -> ClipItem? {
        await store.capture(item) ? item : nil
    }

    /// Records a peer offer after successful persistence.
    /// - Parameters:
    ///   - item: The stored content.
    ///   - ticket: The copy's offer ticket.
    func offer(_ item: ClipItem, ticket: UUID) { offered.append(item.text) }
}
