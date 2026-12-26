import Dispatch
import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync
import SkrepkaTestSupport
import Synchronization
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaLinuxPlatform

@Suite("Which of two picks the clipboard ends up with", .temporaryFolders)
struct CopyOrderTests {
    @Test("a pick still being prepared steps aside for a newer one", .timeLimit(.minutes(1)))
    func newerPickWins() async throws {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("copy-order")
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let session = RecordingSession()
        await daemon.use(session)
        for text in ["older", "newer"] {
            let payload = ClipPayload(representations: [PasteboardType.string: Data(text.utf8)])
            await daemon.store.capture(ClipItem(kind: .text, text: text, payload: payload))
        }

        let release = DispatchSemaphore(value: 0)
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let older = Task { await daemon.copy(.position(2)) }
        while await daemon.latestPick < 1 { await Task.yield() }
        let newer = Task { await daemon.copy(.position(1)) }
        while await daemon.latestPick < 2 { await Task.yield() }
        release.signal()
        await hold.value

        #expect(await newer.value.ok)
        #expect(await !older.value.ok)
        #expect(await session.written == ["newer"])
    }

    /// A GNOME submission invalidates a pick before its bytes can be stored.
    @Test("a real copy outdates a pick still being prepared", .timeLimit(.minutes(1)))
    func realCopyWins() async throws {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("copy-order")
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let session = RecordingSession()
        await daemon.use(session)
        for text in ["older", "newer"] {
            let payload = ClipPayload(representations: [PasteboardType.string: Data(text.utf8)])
            await daemon.store.capture(ClipItem(kind: .text, text: text, payload: payload))
        }

        let release = DispatchSemaphore(value: 0)
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let older = Task { await daemon.copy(.position(2)) }
        while await daemon.latestPick < 1 { await Task.yield() }
        _ = await daemon.submit(SubmitRequest(representations: [:]))
        release.signal()
        await hold.value

        #expect(await !older.value.ok)
        #expect(await session.written.isEmpty)
    }

    /// Orders an ownership event independently of the transfer's completion.
    /// - Parameter beforePick: Whether the foreign transfer began before the pick.
    @Test("ownership is ordered before its bytes arrive", .timeLimit(.minutes(1)), arguments: [false, true])
    func ownershipBeforeRead(beforePick: Bool) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let session = RecordingSession()
        await daemon.use(session)
        let payload = ClipPayload(representations: [PasteboardType.string: Data("picked".utf8)])
        await daemon.store.capture(ClipItem(kind: .text, text: "picked", payload: payload))
        if beforePick { session.foreignOwnerChanged() }
        let release = DispatchSemaphore(value: 0)
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let pick = Task { await daemon.copy(.position(1)) }
        while await daemon.latestPick < 1 { await Task.yield() }
        if beforePick {
            _ = await daemon.noteCopy("older-transfer-finished")
        } else {
            session.foreignOwnerChanged()
        }
        release.signal()
        await hold.value
        #expect(await pick.value.ok == beforePick)
        #expect(await session.written == (beforePick ? ["picked"] : []))
    }

    /// A prepared peer push steps aside for ownership observed before delivery.
    @Test("a foreign transfer outdates a prepared push")
    func ownershipOutdatesPush() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let session = RecordingSession()
        await daemon.use(session)
        let device = SyncDeviceID(certificateDER: Data("peer".utf8))
        let meta = SyncClipMeta(
            contentHash: String(repeating: "a", count: 64),
            kind: "text",
            preview: "push",
            createdAt: Date(),
            isPinned: LWWRegister(value: false, timestamp: Date(), deviceID: device),
            originDeviceID: device,
            representations: [])
        let deliver = try #require(
            await daemon.handoff(
                meta,
                payloads: [
                    RepresentationKey(
                        canonical: "text/plain;charset=utf-8", origin: "public.utf8-plain-text"): Data(
                            "push".utf8)
                ]))
        session.foreignOwnerChanged()
        await deliver()
        #expect(await session.written.isEmpty)
    }

    @Test("an own write does not outdate a pick still being prepared", .timeLimit(.minutes(1)))
    func ownWriteDoesNotOutdatePick() async throws {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("copy-order")
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let session = RecordingSession()
        await daemon.use(session)
        for text in ["older", "newer"] {
            let payload = ClipPayload(representations: [PasteboardType.string: Data(text.utf8)])
            await daemon.store.capture(ClipItem(kind: .text, text: text, payload: payload))
        }

        let release = DispatchSemaphore(value: 0)
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let older = Task { await daemon.copy(.position(2)) }
        while await daemon.latestPick < 1 { await Task.yield() }
        _ = await daemon.noteOwnCopy("copied-in-another-app")
        release.signal()
        await hold.value

        #expect(await older.value.ok)
        #expect(await session.written == ["older"])
    }

    /// A file submission releases its caller while the store is still busy.
    @Test("a file submission answers before storage finishes", .timeLimit(.minutes(1)))
    func fileSubmissionDoesNotWaitForStorage() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let release = DispatchSemaphore(value: 0)
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let (answers, answered) = AsyncStream<Bool>.makeStream()
        let submission = Task {
            let answer = await daemon.submit(
                SubmitRequest(representations: [
                    "text/uri-list": Data("file:///nonexistent/slow.txt".utf8).base64EncodedString()
                ]))
            answered.yield(answer.ok)
        }
        let deadline = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            answered.yield(false)
        }
        let answeredBeforeStorage = await answers.first { _ in true }
        release.signal()
        deadline.cancel()
        await hold.value
        await submission.value
        #expect(answeredBeforeStorage == true)
    }

    @Test("picks made one after another are all written")
    func picksInTurn() async throws {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("copy-turn")
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let session = RecordingSession()
        await daemon.use(session)
        let payload = ClipPayload(representations: [PasteboardType.string: Data("text".utf8)])
        await daemon.store.capture(ClipItem(kind: .text, text: "text", payload: payload))

        for _ in 0..<2 { #expect(await daemon.copy(.position(1)).ok) }
        #expect(await session.written == ["text", "text"])
    }
}

extension Daemon {
    /// Writes to `session` instead of a real clipboard.
    fileprivate func use(_ session: any ClipboardSession) {
        clipboard = ClipboardBackend.Running(
            session: session, report: SessionProbe().run(environment: [:]))
    }
}

extension SQLiteHistoryStore {
    /// Answers nobody until `release` is signalled, and finishes `holding` once
    /// that is so.
    fileprivate func block(
        announcing holding: AsyncStream<Void>.Continuation, until release: DispatchSemaphore
    ) {
        holding.finish()
        release.wait()
    }
}

/// Runs a task that blocks on a thread outside the pool every other task shares.
private final class OwnThread: TaskExecutor {
    private let queue = DispatchQueue(label: "copy-order")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

/// A clipboard that only remembers the texts written to it.
private actor RecordingSession: ClipboardSession {
    private(set) var written: [String] = []
    private nonisolated let ownership = Mutex(0)
    nonisolated var foreignChangeCount: Int { ownership.withLock { $0 } }

    /// Reports ownership without completing a read.
    nonisolated func foreignOwnerChanged() { ownership.withLock { $0 += 1 } }

    func start() {}
    func stop() {}
    func changeCount() -> Int { written.count }
    func changeNotifications() -> AsyncStream<Void>? { nil }
    func read(sourceBundleID _: String?) -> PasteboardRead { .unreadable }

    func setSelection(_ payload: [String: Data]?, as _: SelectionWrite) {
        written.append(ForeignFileWriteTests.text(payload?["text/plain;charset=utf-8"]))
    }
}
