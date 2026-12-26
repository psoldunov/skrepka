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
    enum CopyMoment: Sendable { case older, newer, future }
    enum PushChange: Sendable { case beforeBytes, afterBytes, pick }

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

    /// Dates a late GNOME submission at capture rather than delivery.
    /// - Parameter older: Whether the submitted copy predates the pick.
    @Test(
        "a submitted copy is ordered by its capture time", .timeLimit(.minutes(1)), arguments: [false, true])
    func realCopyWins(older: Bool) async throws {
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

        let capturedBeforePick = Date()
        let release = DispatchSemaphore(value: 0)
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let pick = Task { await daemon.copy(.position(2)) }
        while await daemon.latestPick < 1 { await Task.yield() }
        _ = await daemon.submit(
            SubmitRequest(
                representations: [:],
                isConcealed: true,
                capturedAt: (older ? capturedBeforePick : Date()).timeIntervalSince1970))
        release.signal()
        await hold.value

        #expect(await pick.value.ok == older)
        #expect(await session.written == (older ? ["older"] : []))
    }

    /// Orders an ownership event independently of the transfer's completion.
    /// - Parameter moment: Whether the owner changed before the pick, after it, or before clock rollback.
    @Test(
        "ownership is ordered before its bytes arrive", .timeLimit(.minutes(1)),
        arguments: [CopyMoment.older, .newer, .future])
    func ownershipBeforeRead(moment: CopyMoment) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let session = RecordingSession()
        await daemon.use(session)
        let payload = ClipPayload(representations: [PasteboardType.string: Data("picked".utf8)])
        await daemon.store.capture(ClipItem(kind: .text, text: "picked", payload: payload))
        if moment == .older { session.foreignOwnerChanged() }
        let release = DispatchSemaphore(value: 0)
        let (held, holding) = AsyncStream<Void>.makeStream()
        let hold = Task(executorPreference: OwnThread()) {
            await daemon.store.block(announcing: holding, until: release)
        }
        for await _ in held {}
        let pick = Task { await daemon.copy(.position(1)) }
        while await daemon.latestPick < 1 { await Task.yield() }
        if moment == .older {
            _ = await daemon.noteCopy("older-transfer-finished")
        } else {
            session.foreignOwnerChanged(at: moment == .future ? .distantFuture : Date())
        }
        release.signal()
        await hold.value
        #expect(await pick.value.ok == (moment != .newer))
        #expect(await session.written == (moment != .newer ? ["picked"] : []))
    }

    /// A prepared peer push steps aside for ownership observed before delivery.
    /// - Parameter change: What supersedes the push before delivery.
    @Test(
        "a foreign transfer or pick outdates an arrived push",
        arguments: [PushChange.beforeBytes, .afterBytes, .pick])
    func ownershipOutdatesPush(change: PushChange) async throws {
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
        let payload = ClipPayload(representations: [PasteboardType.string: Data("picked".utf8)])
        await daemon.store.capture(ClipItem(kind: .text, text: "picked", payload: payload))
        let arrivedAt = Date().addingTimeInterval(-2)
        if change == .beforeBytes {
            session.foreignOwnerChanged(at: arrivedAt.addingTimeInterval(1))
        }
        if change == .pick { #expect(await daemon.copy(.position(1)).ok) }
        let deliver = try #require(
            await daemon.handoff(
                meta,
                payloads: [
                    RepresentationKey(
                        canonical: "text/plain;charset=utf-8", origin: "public.utf8-plain-text"): Data(
                            "push".utf8)
                ], arrivedAt: arrivedAt))
        if change == .afterBytes { session.foreignOwnerChanged() }
        await deliver()
        #expect(await session.written == (change == .pick ? ["picked"] : []))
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
    /// - Parameter session: The clipboard sink used by ordering tests.
    func use(_ session: any ClipboardSession) {
        clipboard = ClipboardBackend.Running(
            session: session, report: SessionProbe().run(environment: [:]))
    }
}

extension SQLiteHistoryStore {
    /// Answers nobody until `release` is signalled, and finishes `holding` once
    /// that is so.
    /// - Parameters:
    ///   - holding: Finishes once the store is held.
    ///   - release: Unblocks the store when signalled.
    func block(
        announcing holding: AsyncStream<Void>.Continuation, until release: DispatchSemaphore
    ) {
        holding.finish()
        release.wait()
    }
}

/// Runs a task that blocks on a thread outside the pool every other task shares.
final class OwnThread: TaskExecutor {
    private let queue = DispatchQueue(label: "copy-order")

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}

/// A clipboard that records the payloads and texts written to it.
actor RecordingSession: ClipboardSession {
    private(set) var written: [String] = []
    private(set) var payloads: [String: Data] = [:]
    private nonisolated let observedAt = Mutex<Date?>(nil)
    nonisolated var lastForeignCopyAt: Date? { observedAt.withLock { $0 } }

    /// Reports ownership without completing a read.
    /// - Parameter date: When the foreign owner was observed.
    nonisolated func foreignOwnerChanged(at date: Date = Date()) {
        observedAt.withLock { $0 = date }
    }

    func start() {}
    func stop() {}
    func changeCount() -> Int { written.count }
    func changeNotifications() -> AsyncStream<Void>? { nil }
    func read(sourceBundleID _: String?) -> PasteboardRead { .unreadable }

    /// Records a selection for either write purpose.
    /// - Parameters:
    ///   - payload: Offered representations, or nil to clear them.
    ///   - write: The requested purpose, which this sink does not capture.
    func setSelection(_ payload: [String: Data]?, as write: SelectionWrite) {
        payloads = payload ?? [:]
        written.append(ForeignFileWriteTests.text(payload?["text/plain;charset=utf-8"]))
    }
}
