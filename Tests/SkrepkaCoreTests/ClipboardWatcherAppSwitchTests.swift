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
        private(set) var bundleID: String?

        /// Brings `bundleID` to the front.
        func activate(_ bundleID: String) {
            self.bundleID = bundleID
        }
    }

    /// The decision for a copy that lands after a look saw `before` in front
    /// and is found with `after` in front.
    private func decision(
        copiedFrom before: String, foundIn after: String, settleBeforeCopy: Bool = true
    ) async -> CaptureDecision? {
        let source = FakeClipboardSource(pushes: true)
        let frontmost = Frontmost()
        let watcher = ClipboardWatcher(
            source: source,
            rules: CaptureRules(excludedBundleIDs: [Self.vault]),
            sourceProvider: { await frontmost.bundleID }
        )
        await frontmost.activate(before)
        let stream = await watcher.start()
        if settleBeforeCopy { await watcher.checkForChange() }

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

    @Test("A switch between apps nobody excluded credits the app in front")
    func switchingBetweenOtherAppsCaptures() async {
        let decision = await decision(copiedFrom: Self.browser, foundIn: Self.editor)
        #expect(decision?.item?.sourceBundleID == Self.editor)
    }
}
