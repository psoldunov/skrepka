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
}
