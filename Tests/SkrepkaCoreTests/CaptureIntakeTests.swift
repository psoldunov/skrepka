import Foundation
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaCore

/// What happens to a copy between the decision and the peers.
@Suite("Capture intake", .temporaryFolders)
struct CaptureIntakeTests {
    private let intake = CaptureIntake()
    private let sink = FakeCaptureSink()

    @Test("a copy is stored, then offered")
    func recordsThenOffers() async {
        let text = item(.text, "hello")

        let outcome = await intake.take(.captured(text), into: sink).value

        #expect(outcome == .recorded(contentHash: text.contentHash))
        #expect(await sink.events == [.noted, .stored("hello"), .offered("hello")])
    }

    @Test("a copy the store lost is not offered")
    func storeFailureIsNotOffered() async {
        await sink.failStoring()

        #expect(await intake.take(.captured(item(.text, "hello")), into: sink).value == .storeFailed)
        #expect(await sink.events == [.noted])
    }

    @Test("a refused copy ends a waiting push; an emptied clipboard does not")
    func refusedCopyIsNoted() async {
        #expect(await intake.take(.rejectedPrivacyMarker, into: sink).value == .refused)
        #expect(await intake.take(.rejectedEmpty, into: sink).value == .refused)
        #expect(await sink.events == [.refused])
    }

    @Test("a file still being read holds up nothing, and loses its offer to a newer copy")
    func slowFileDoesNotBlock() async {
        await sink.hold("slow")
        let slow = await intake.take(.captured(item(.file, "slow")), into: sink)
        await sink.gate.waitForFirstEntry()

        _ = await intake.take(.captured(item(.text, "newer")), into: sink)
        #expect(await sink.events.suffix(2) == [.stored("newer"), .offered("newer")])

        await sink.gate.open()
        #expect(await slow.value == .recorded(contentHash: item(.file, "slow").contentHash))
        #expect(await sink.events.last == .stored("slow"))
    }

    @Test("a refused copy takes the offer from a file still being read")
    func refusedCopyWinsOverFile() async {
        await sink.hold("slow")
        let slow = await intake.take(.captured(item(.file, "slow")), into: sink)
        await sink.gate.waitForFirstEntry()
        await intake.take(.rejectedPrivacyMarker, into: sink)
        await sink.gate.open()
        _ = await slow.value

        #expect(await sink.events == [.noted, .refused, .stored("slow")])
    }

    @Test(
        "a file copy displaced while it waits is stored at once, without its contents",
        .timeLimit(.minutes(1)))
    func displacedFileIsStored() async throws {
        let names = ["first", "second", "third"]
        let files = names.map { TemporaryFolders.path($0) }
        for file in files { try Data("contents".utf8).write(to: file) }
        await sink.keepFiles(upTo: 1024)
        await sink.hold(files[0].absoluteString)

        let first = await intake.take(.captured(item(.file, files[0].absoluteString)), into: sink)
        await sink.gate.waitForFirstEntry()
        let second = await intake.take(.captured(item(.file, files[1].absoluteString)), into: sink)
        let third = await intake.take(.captured(item(.file, files[2].absoluteString)), into: sink)
        _ = await second.value
        await sink.gate.open()
        for copy in [first, third] { _ = await copy.value }

        #expect(await sink.stored.map(\.text) == [files[1], files[0], files[2]].map(\.absoluteString))
        #expect(await sink.unread == [files[1].absoluteString])
        #expect(
            await sink.stored.map { $0.payload.data(forType: FileBundle.storageType) != nil }
                == [false, true, true])
    }

    @Test(
        "one file copy waits behind the one being read, and only the newest is offered",
        .timeLimit(.minutes(1)))
    func newestFileWaits() async {
        await sink.hold("first")
        let first = await intake.take(.captured(item(.file, "first")), into: sink)
        await sink.gate.waitForFirstEntry()
        let second = await intake.take(.captured(item(.file, "second")), into: sink)
        let third = await intake.take(.captured(item(.file, "third")), into: sink)
        #expect(await second.value == .recorded(contentHash: item(.file, "second").contentHash))
        await sink.gate.open()

        #expect(await first.value == .recorded(contentHash: item(.file, "first").contentHash))
        #expect(await third.value == .recorded(contentHash: item(.file, "third").contentHash))
        #expect(
            await sink.events.suffix(4) == [
                .stored("second"), .stored("first"), .stored("third"), .offered("third"),
            ])
    }

    @Test(
        "file reads respect both the copied and current limits",
        arguments: [[0, 1024], [4, 1024], [1024, 0]])
    func fileLimitAtCopyIsRespected(_ limits: [Int]) async throws {
        let file = TemporaryFolders.path("waiting.txt")
        try Data("contents".utf8).write(to: file)
        await sink.keepFiles(upTo: limits[0])
        await sink.hold("first")
        let first = await intake.take(.captured(item(.file, "first")), into: sink)
        await sink.gate.waitForFirstEntry()
        let waiting = await intake.take(.captured(item(.file, file.absoluteString)), into: sink)
        await sink.keepFiles(upTo: limits[1])
        await sink.gate.open()
        _ = await first.value
        _ = await waiting.value
        let stored = try #require(await sink.stored.last)
        #expect(stored.payload.data(forType: FileBundle.storageType) == nil)
    }

    @Test("an own write is stored without being mistaken for a real copy")
    func ownWriteDoesNotNoteRealCopy() async throws {
        let source = FakeClipboardSource(pushes: true)
        let watcher = ClipboardWatcher(source: source)
        let stream = await watcher.start()
        let snapshot = PasteboardSnapshot(
            representations: [PasteboardType.string: Data("picked".utf8)], declaredTypes: [])
        await source.put(.ownWrite(snapshot))
        await watcher.checkForChange()
        var decisions = stream.makeAsyncIterator()
        await intake.take(try #require(await decisions.next()), from: watcher, into: sink)
        #expect(await sink.events == [.own, .stored("picked"), .offered("picked")])
        await watcher.stop()
    }

    @Test("the queue is free again once it has drained")
    func queueDrains() async {
        for name in ["first", "second"] {
            let outcome = await intake.take(.captured(item(.file, name)), into: sink).value
            #expect(outcome == .recorded(contentHash: item(.file, name).contentHash))
        }
    }

    @Test("stopping drops the file copy that was waiting")
    func stopDropsWaiting() async {
        await sink.hold("first")
        let first = await intake.take(.captured(item(.file, "first")), into: sink)
        await sink.gate.waitForFirstEntry()
        let second = await intake.take(.captured(item(.file, "second")), into: sink)
        await intake.stop()
        await sink.gate.open()

        _ = await first.value
        #expect(await second.value == .dropped)
    }

    /// Verifies clearing before storage and during cancellable store preparation.
    /// - Parameter duringStore: Whether the sink has begun preparing the stored row.
    @Test("clearing drops current and queued file reads but later copies survive", arguments: [false, true])
    func clearingInvalidatesFiles(duringStore: Bool) async {
        if duringStore { await sink.hold("current") } else { await sink.holdNextRead() }
        let current = await intake.take(.captured(item(.file, "current")), into: sink)
        if duringStore {
            await sink.gate.waitForFirstEntry()
        } else {
            await sink.readGate.waitForFirstEntry()
        }
        let queued = await intake.take(.captured(item(.file, "queued")), into: sink)

        await intake.invalidate()
        let later = await intake.take(.captured(item(.file, "later")), into: sink)
        await sink.readGate.open()
        await sink.gate.open()

        #expect(await current.value == .dropped)
        #expect(await queued.value == .dropped)
        #expect(await later.value == .recorded(contentHash: item(.file, "later").contentHash))
        #expect(await sink.stored.map(\.text) == ["later"])
        #expect(await sink.events.last == .offered("later"))
    }

    /// Verifies clearing cancels image and text preparation before persistence.
    /// - Parameter kind: The non-file copy kind whose sink preparation is suspended.
    @Test(
        "clearing cancels non-file preparation and later copies survive", arguments: [ClipKind.text, .image])
    func clearingInvalidatesNonFiles(kind: ClipKind) async {
        await sink.hold("current")
        let current = Task { await intake.take(.captured(item(kind, "current")), into: sink).value }
        await sink.gate.waitForFirstEntry()

        await intake.invalidate()
        let later = await intake.take(.captured(item(kind, "later")), into: sink)
        await sink.gate.open()

        #expect(await current.value == .dropped)
        #expect(await later.value == .recorded(contentHash: item(kind, "later").contentHash))
        #expect(await sink.stored.map(\.text) == ["later"])
    }

    @Test("copied files are stored and offered with their contents")
    func filesAreRead() async throws {
        let file = TemporaryFolders.path("intake.txt")
        try Data("contents".utf8).write(to: file)
        await sink.keepFiles(upTo: 1024)

        _ = await intake.take(.captured(item(.file, file.absoluteString)), into: sink).value

        let encoded = try #require(await sink.stored.last?.payload.data(forType: FileBundle.storageType))
        #expect(try FileBundle(encoded: encoded).files.map(\.bytes) == [Data("contents".utf8)])
    }

    @Test("a watched copy that is off the clipboard already is stored and never offered")
    func staleWatchedCopyIsNotOffered() async throws {
        let source = FakeClipboardSource(pushes: true)
        let watcher = ClipboardWatcher(source: source)
        let stream = await watcher.start()
        await source.put(text: "stale")
        await watcher.checkForChange()
        await source.put(text: "newer")
        await watcher.stop()
        var decisions = stream.makeAsyncIterator()

        await intake.take(try #require(await decisions.next()), from: watcher, into: sink)

        #expect(await sink.events == [.stored("stale")])
    }

    /// Makes a copy whose text and, for a file, path are `name`.
    private func item(_ kind: ClipKind, _ name: String) -> ClipItem {
        let type = kind.isFileSystemEntry ? PasteboardType.fileURL : PasteboardType.string
        let value = kind.isFileSystemEntry && !name.hasPrefix("file:") ? "file:///\(name)" : name
        return ClipItem(
            kind: kind, text: name, payload: ClipPayload(representations: [type: Data(value.utf8)]))
    }
}
