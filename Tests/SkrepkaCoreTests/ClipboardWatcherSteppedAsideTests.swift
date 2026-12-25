import Dispatch
import Testing

@testable import SkrepkaCore

/// A paste that found something newer on the clipboard and wrote nothing.
@Suite("Clipboard watcher, when an own write steps aside")
struct ClipboardWatcherSteppedAsideTests {
    @Test("The copy it stepped aside for is captured")
    func newerCopyIsCaptured() async throws {
        let source = FakeClipboardSource(pushes: true)
        let watcher = ClipboardWatcher(source: source)
        let stream = await watcher.start()
        await source.put(text: "copied by the user")

        await watcher.makeOwnWrite { _ in (changeCount: nil, answer: ()) }
        await watcher.checkForChange()
        await watcher.stop()

        var decisions = stream.makeAsyncIterator()
        #expect(await decisions.next()?.item?.text == "copied by the user")
    }

    @Test("So is one a check had picked up when the write began")
    func copyOfAnInterruptedCheckIsCaptured() async {
        #expect(await decisionAfterInterruptedCheck(activated: [])?.item?.text == "copied by the user")
    }

    @Test("Unless that check saw an excluded app, which the next one is no longer told of")
    func excludedAppOfAnInterruptedCheckIsRemembered() async {
        let rejected = CaptureDecision.rejectedExcludedApp(bundleID: Self.vault)
        #expect(await decisionAfterInterruptedCheck(activated: [Self.vault]) == rejected)
        #expect(
            await decisionAfterInterruptedCheck(activated: [Self.vault], thenCopying: "hunter2")
                == rejected)
    }

    @Test("A copy no check has dealt with is unseen, and so is one still being checked")
    func unseenCopies() async throws {
        let source = FakeClipboardSource(pushes: true)
        let gate = CheckGate()
        let watcher = ClipboardWatcher(
            source: source,
            sourceProvider: {
                guard await source.changeCount() != 0 else { return (nil, []) }
                await gate.enter()
                return (nil, [])
            }
        )
        let stream = await watcher.start()
        #expect(await Self.hasSeen(0, by: watcher))
        await source.put(text: "copied by the user")
        #expect(await Self.hasSeen(1, by: watcher) == false)

        let check = Task { await watcher.checkForChange() }
        await gate.waitForFirstEntry()
        #expect(await Self.hasSeen(1, by: watcher) == false)
        await gate.open()
        await check.value

        #expect(await Self.hasSeen(1, by: watcher))
        var decisions = stream.makeAsyncIterator()
        #expect(await decisions.next()?.item?.text == "copied by the user")
    }

    @Test("Nothing counts as unseen while capture is off, whatever was written meanwhile")
    func nothingIsUnseenWhenStopped() async {
        let source = FakeClipboardSource(pushes: true)
        let watcher = ClipboardWatcher(source: source)
        _ = await watcher.start()
        await watcher.stop()
        await watcher.makeOwnWrite { _ in (changeCount: 1, answer: ()) }
        #expect(await Self.hasSeen(2, by: watcher))
    }

    /// Asks as a write does whether `watcher` has dealt with a change, and writes nothing.
    private static func hasSeen(_ changeCount: Int, by watcher: ClipboardWatcher) async -> Bool {
        await watcher.makeOwnWrite { hasSeen in (changeCount: nil, answer: hasSeen(changeCount)) }
    }

    private static let vault = "com.example.vault"

    /// The apps activated since the last look, handed out once.
    private actor Activations {
        private var pending: Set<String>

        init(_ pending: Set<String>) { self.pending = pending }

        func take() -> Set<String> {
            defer { pending = [] }
            return pending
        }
    }

    /// Resumes a check while a write that steps aside is being made, then looks again,
    /// after a further copy if `nextCopy` names one.
    ///
    /// The write blocks the main actor until the check is over, which is the only
    /// way to hold a synchronous write open.
    private func decisionAfterInterruptedCheck(
        activated: Set<String>,
        thenCopying nextCopy: String? = nil
    ) async -> CaptureDecision? {
        let source = FakeClipboardSource(pushes: true)
        let gate = CheckGate()
        let activations = Activations(activated)
        let watcher = ClipboardWatcher(
            source: source,
            rules: CaptureRules(excludedBundleIDs: [Self.vault]),
            sourceProvider: {
                guard await source.changeCount() != 0 else { return (nil, []) }
                let activated = await activations.take()
                await gate.enter()
                return (nil, activated)
            }
        )
        let stream = await watcher.start()
        await source.put(text: "copied by the user")
        let checkEnded = DispatchSemaphore(value: 0)
        Task {
            await watcher.checkForChange()
            checkEnded.signal()
        }
        await gate.waitForFirstEntry()

        await watcher.makeOwnWrite { _ in
            Task.detached { await gate.open() }
            checkEnded.wait()
            return (changeCount: nil, answer: ())
        }
        if let nextCopy { await source.put(text: nextCopy) }
        await watcher.checkForChange()
        await watcher.stop()

        var decisions = stream.makeAsyncIterator()
        return await decisions.next()
    }
}
