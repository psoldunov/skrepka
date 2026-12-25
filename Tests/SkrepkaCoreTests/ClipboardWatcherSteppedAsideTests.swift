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

        await watcher.makeOwnWrite { (changeCount: nil, answer: ()) }
        await watcher.checkForChange()
        await watcher.stop()

        var decisions = stream.makeAsyncIterator()
        #expect(await decisions.next()?.item?.text == "copied by the user")
    }

    @Test("So is one a check had picked up when the write began")
    func copyOfAnInterruptedCheckIsCaptured() async {
        #expect(await decisionAfterInterruptedCheck(activated: [])?.item?.text == "copied by the user")
    }

    @Test("Unless that check saw an excluded app, which the next one no longer hears of")
    func excludedCopyOfAnInterruptedCheckIsNotCaptured() async {
        #expect(await decisionAfterInterruptedCheck(activated: [Self.vault]) == nil)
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

    /// Resumes a check while a write that steps aside is being made, then looks again.
    ///
    /// The write blocks the main actor until the check is over, which is the only
    /// way to hold a synchronous write open.
    private func decisionAfterInterruptedCheck(activated: Set<String>) async -> CaptureDecision? {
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

        await watcher.makeOwnWrite {
            Task.detached { await gate.open() }
            checkEnded.wait()
            return (changeCount: nil, answer: ())
        }
        await watcher.checkForChange()
        await watcher.stop()

        var decisions = stream.makeAsyncIterator()
        return await decisions.next()
    }
}
