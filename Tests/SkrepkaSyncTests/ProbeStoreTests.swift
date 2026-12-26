import Foundation
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaProbe

/// The history rules through ``ProbeStore``'s local edits, which
/// `HistoryStoring` has no words for.
@Suite("Probe store", .temporaryFolders)
struct ProbeStoreTests {
    /// Verifies async teardown finishes while files exist on both normal and throwing exits.
    /// - Parameter throwing: Whether the scoped body exits by throwing.
    @Test("Temporary folders await cleanup before removal", arguments: [false, true])
    func awaitsCleanup(throwing: Bool) async throws {
        enum End: Error { case body }
        let marker = TemporaryFolders.path("cleanup-marker")
        let test = try #require(Test.current)
        do {
            try await TemporaryFolders.temporaryFolders.provideScope(for: test, testCase: nil) {
                let file = TemporaryFolders.path("held")
                try Data([1]).write(to: file)
                TemporaryFolders.atEnd {
                    await Task.yield()
                    #expect(try Data(contentsOf: file) == Data([1]))
                    try Data([2]).write(to: marker)
                }
                if throwing { throw End.body }
            }
        } catch End.body {
            #expect(throwing)
        }
        #expect(try Data(contentsOf: marker) == Data([2]))
    }

    typealias Contract = HistoryStoringContractTests

    /// A store whose history is in the test's folder.
    ///
    /// - Returns: The store.
    /// - Throws: What `ProbeStore.init` throws.
    private static func store() throws -> ProbeStore {
        try ProbeStore(
            url: TemporaryFolders.path("probe").appending(path: "history.json"))
    }

    @Test("An offer never fills a row held as concealed")
    func concealedRowIsNotFilled() async throws {
        let store = try Self.store()
        let secret = Data("hunter2".utf8)
        try await store.add(Contract.meta("hunter2", bytes: secret, isConcealed: true), payloads: [:])

        let offer = Contract.meta("hunter2", bytes: secret)
        #expect(try await !store.capture(offer, payloads: [Contract.key: secret]))

        #expect(await store.heldPayloads(for: offer.contentHash).isEmpty)
        #expect(await store.syncIndex(since: nil).isEmpty)
    }

    @Test("Deleting a row dated ahead of this clock still covers it")
    func deletionCoversAFastPeersRow() async throws {
        let store = try Self.store()
        let ahead = Contract.meta("fast", bytes: Data(), at: Contract.epoch.addingTimeInterval(120))
        try await store.capture(ahead, payloads: [:])

        _ = try await store.delete(
            contentHash: ahead.contentHash, deviceID: Contract.device, at: Contract.epoch)

        #expect(await store.tombstones(since: nil).map(\.deletedAt) == [ahead.createdAt])
    }

    @Test("An edit keeps the number of files a row stands for")
    func editsKeepTheFileCount() async throws {
        let store = try Self.store()
        let meta = SyncClipMeta(
            contentHash: String(repeating: "a", count: 64),
            kind: "file",
            preview: "three files",
            createdAt: Contract.epoch,
            isPinned: LWWRegister(value: false, timestamp: Contract.epoch, deviceID: Contract.device),
            originDeviceID: Contract.device,
            fileCount: 3)
        try await store.applyRemote([.insert(meta)])

        #expect(
            try await store.setPin(
                true, contentHash: meta.contentHash, deviceID: Contract.device, at: Contract.epoch))

        #expect(await store.syncIndex(since: nil).first?.fileCount == 3)
    }
}
