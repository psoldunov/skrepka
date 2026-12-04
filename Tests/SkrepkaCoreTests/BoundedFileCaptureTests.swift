import Foundation
import Testing

@testable import SkrepkaCore

@Suite("Bounded file capture")
@MainActor
struct BoundedFileCaptureTests {
    @Test("A blocked file leaves text capture free and skips the next file")
    func blockedFileDoesNotDelayText() async throws {
        let lane = BoundedFileCapture()
        let gate = CheckGate()
        let file = item(.file, "old-file")
        let dropped = item(.file, "next-file")
        let text = item(.text, "new-text")
        var offered: [String] = []
        var skipped: [String?] = []

        let pending = await lane.process(
            .captured(file),
            fileLimit: 0,
            capture: { _ in
                await gate.enter()
                return true
            },
            offer: { offered.append($0.text) },
            unrecorded: { skipped.append($0) })
        let worker = try #require(pending)
        await gate.waitForFirstEntry()
        await lane.process(
            .captured(dropped),
            fileLimit: 0,
            capture: { _ in
                Issue.record("A second file reached the store while the first was blocked")
                return true
            },
            offer: { offered.append($0.text) },
            unrecorded: { skipped.append($0) })
        await lane.process(
            .captured(text),
            fileLimit: 0,
            capture: { _ in true },
            offer: { offered.append($0.text) },
            unrecorded: { skipped.append($0) })
        #expect(offered == ["new-text"])
        #expect(skipped == [dropped.contentHash])

        await gate.open()
        await worker.value
        #expect(offered == ["new-text"])
        #expect(skipped == [dropped.contentHash])
    }

    @Test("A refused copy supersedes a pending file's live push")
    func refusedCopySupersedesFile() async throws {
        let lane = BoundedFileCapture()
        let gate = CheckGate()
        var offered: [String] = []
        var skipped: [String?] = []
        let pending = await lane.process(
            .captured(item(.file, "old-file")),
            fileLimit: 0,
            capture: { _ in
                await gate.enter()
                return true
            },
            offer: { offered.append($0.text) },
            unrecorded: { skipped.append($0) })
        let worker = try #require(pending)
        await gate.waitForFirstEntry()
        await lane.process(
            .rejectedPrivacyMarker,
            fileLimit: 0,
            capture: { _ in true },
            offer: { offered.append($0.text) },
            unrecorded: { skipped.append($0) })
        await gate.open()
        await worker.value

        #expect(offered.isEmpty)
        #expect(skipped == [nil])
    }

    @Test("A bounded watcher retains only the newest decisions while capture is busy")
    func watcherKeepsOnlyNewestDecisions() async {
        let source = FakeClipboardSource(pushes: true)
        let watcher = ClipboardWatcher(source: source)
        let stream = await watcher.start(maximumPendingDecisions: 2)
        for text in ["first", "second", "third"] {
            await source.put(text: text)
            await watcher.checkForChange()
        }
        await watcher.stop()

        var copies: [String] = []
        for await decision in stream {
            if let item = decision.item { copies.append(item.text) }
        }
        #expect(copies == ["second", "third"])
    }

    @Test("Delayed file offers use the clipboard count the watcher observed")
    func fileDecisionCarriesItsObservedCount() async throws {
        let source = FakeClipboardSource(pushes: true)
        let watcher = ClipboardWatcher(source: source)
        let stream = await watcher.start()
        await source.put(
            .contents(
                PasteboardSnapshot(
                    representations: [PasteboardType.fileURL: Data("file:///a".utf8)],
                    declaredTypes: [PasteboardType.fileURL]
                )
            ))
        await watcher.checkForChange()
        var iterator = stream.makeAsyncIterator()
        let decision = await iterator.next()
        let file = try #require(decision?.item)
        #expect(await watcher.observedChangeCount(forFile: file.id) == 1)

        await source.put(text: "later copy")
        await watcher.checkForChange()
        #expect(await watcher.observedChangeCount(forFile: file.id) == nil)
        await watcher.stop()
    }

    @Test("File URL metadata counts toward the capture limit")
    func boundsFileURLMetadata() throws {
        let first = try #require(URL(string: "file:///a"))
        let second = try #require(URL(string: "file:///b"))
        let copied = PasteboardSnapshot(
            representations: [PasteboardType.fileURL: Data("file:///a".utf8)],
            declaredTypes: [PasteboardType.fileURL],
            fileURLs: [first, second]
        )
        #expect(CaptureRules(maximumItemBytes: 27).decide(copied).item?.fileURLs == [first, second])
        #expect(
            CaptureRules(maximumItemBytes: 26).decide(copied) == .rejectedTooLarge(byteCount: 27))
    }

    #if canImport(SwiftData)
        @Test("A stored concealed row blocks a plain repeat's live push")
        func storedConcealmentBlocksLivePush() async throws {
            let store = try HistoryStore(location: nil)
            let plain = item(.text, "private text")
            let concealed = ClipItem(
                kind: plain.kind,
                text: plain.text,
                payload: plain.payload,
                isConcealed: true
            )
            #expect(!store.mayOfferLivePush(forContentHash: plain.contentHash))
            #expect(await store.capture(concealed))
            #expect(await store.capture(plain))
            #expect(!store.mayOfferLivePush(forContentHash: plain.contentHash))

            let ordinary = item(.text, "ordinary text")
            #expect(await store.capture(ordinary))
            #expect(store.mayOfferLivePush(forContentHash: ordinary.contentHash))
        }
    #endif

    /// Makes a copy of the given kind and text for the intake seam.
    private func item(_ kind: ClipKind, _ text: String) -> ClipItem {
        ClipItem(
            kind: kind,
            text: text,
            payload: ClipPayload(representations: [PasteboardType.string: Data(text.utf8)]))
    }
}
