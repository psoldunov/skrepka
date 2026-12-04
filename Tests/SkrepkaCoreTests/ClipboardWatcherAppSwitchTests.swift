import Foundation
import Testing

@testable import SkrepkaCore

/// A copy made just before the user switches apps, found by the next look.
///
/// The source is built with `pushes: true` so that no polling loop runs and
/// every look is one the test asked for.
@Suite("Clipboard watcher, across an app switch")
struct ClipboardWatcherAppSwitchTests {
    private static let vault = "com.example.vault"
    private static let editor = "com.example.editor"
    private static let browser = "com.example.browser"

    /// The frontmost app, as the test says it is.
    private actor Frontmost {
        private var bundleID: String?
        private var activated: Set<String> = []

        /// Brings `bundleID` to the front.
        func activate(_ bundleID: String) {
            self.bundleID = bundleID
            activated = activated.union([bundleID])
        }

        /// Returns the frontmost app and drains the interval's activations.
        func observe() -> ClipboardWatcher.SourceObservation {
            let observation = (bundleID, activated)
            activated = []
            return observation
        }
    }

    /// Returns the decision for a copy found with `after` in front after observing `before`.
    ///
    /// Skip `settleBeforeCopy` to copy before the first tick. Pass `activatingBeforeCopy`
    /// to briefly bring a different app forward immediately before writing the copy.
    private func decision(
        copiedFrom before: String,
        foundIn after: String,
        settleBeforeCopy: Bool = true,
        activatingBeforeCopy: String? = nil
    ) async -> CaptureDecision? {
        let source = FakeClipboardSource(pushes: true)
        let frontmost = Frontmost()
        let watcher = ClipboardWatcher(
            source: source,
            rules: CaptureRules(excludedBundleIDs: [Self.vault]),
            sourceProvider: { await frontmost.observe() }
        )
        await frontmost.activate(before)
        let stream = await watcher.start()
        if settleBeforeCopy { await watcher.checkForChange() }

        if let activatingBeforeCopy { await frontmost.activate(activatingBeforeCopy) }
        await source.put(text: "hunter2")
        await frontmost.activate(after)
        await watcher.checkForChange()

        var iterator = stream.makeAsyncIterator()
        return await iterator.next()
    }

    @Test("A copy straddling a switch away from an excluded app is rejected")
    func switchingAwayFromAnExcludedAppRejects() async {
        #expect(
            await decision(copiedFrom: Self.vault, foundIn: Self.editor)
                == .rejectedExcludedApp(bundleID: Self.vault))
    }

    @Test("Starting in an excluded app protects a copy before the first tick")
    func firstCopyFromExcludedAppIsRejected() async {
        #expect(
            await decision(copiedFrom: Self.vault, foundIn: Self.editor, settleBeforeCopy: false)
                == .rejectedExcludedApp(bundleID: Self.vault))
    }

    @Test("A copy straddling a switch into an excluded app is rejected")
    func switchingIntoAnExcludedAppRejects() async {
        #expect(
            await decision(copiedFrom: Self.editor, foundIn: Self.vault)
                == .rejectedExcludedApp(bundleID: Self.vault))
    }

    @Test("An excluded app that activates and leaves between observations has its copy rejected")
    func excludedActivationBetweenObservationsRejects() async {
        let result = await decision(
            copiedFrom: Self.editor, foundIn: Self.editor, activatingBeforeCopy: Self.vault)
        #expect(result == .rejectedExcludedApp(bundleID: Self.vault))
    }

    @Test("An overwrite after app sampling is checked in the next interval")
    func overwriteAfterSamplingIsCheckedInTheNextInterval() async {
        let source = FakeClipboardSource(pushes: true)
        let frontmost = Frontmost()
        await frontmost.activate(Self.editor)
        let watcher = ClipboardWatcher(
            source: source,
            rules: CaptureRules(excludedBundleIDs: [Self.vault]),
            sourceProvider: {
                let observation = await frontmost.observe()
                if await source.changeCount() == 1 {
                    await frontmost.activate(Self.vault)
                    await source.put(text: "vault copy")
                    await frontmost.activate(Self.editor)
                }
                return observation
            }
        )
        let stream = await watcher.start()

        await source.put(text: "editor copy")
        await watcher.checkForChange()
        await watcher.checkForChange()
        await watcher.stop()

        var decisions = stream.makeAsyncIterator()
        #expect(await decisions.next() == .rejectedExcludedApp(bundleID: Self.vault))
        #expect(await decisions.next() == nil)
    }

    @Test("A switch between apps nobody excluded credits the app in front")
    func switchingBetweenOtherAppsCaptures() async {
        let decision = await decision(copiedFrom: Self.browser, foundIn: Self.editor)
        #expect(decision?.item?.sourceBundleID == Self.editor)
    }
}
