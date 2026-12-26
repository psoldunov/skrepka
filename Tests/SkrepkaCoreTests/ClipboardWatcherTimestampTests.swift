import Foundation
import Testing

@testable import SkrepkaCore

@Suite("Clipboard watcher capture time")
struct ClipboardWatcherTimestampTests {
    private actor SourceObservation {
        private(set) var sampledAt = Date.distantPast

        /// Records the app lookup boundary and returns an unknown source app.
        /// - Returns: An empty source observation.
        func observe() -> ClipboardWatcher.SourceObservation {
            sampledAt = Date()
            return (nil, [])
        }
    }

    /// Checks that lookup cannot advance capture time or replace an earlier detection.
    /// - Parameter capturedAt: The detection or completion time reported by the backend.
    @Test(
        "Capture predates app lookup and preserves earlier detection",
        arguments: [Date.distantPast, Date.distantFuture])
    func capturePredatesSourceLookup(capturedAt: Date) async throws {
        let source = FakeClipboardSource(pushes: true)
        let observation = SourceObservation()
        let watcher = ClipboardWatcher(source: source, sourceProvider: { await observation.observe() })
        let stream = await watcher.start()
        await source.put(
            .contents(
                PasteboardSnapshot(
                    representations: [PasteboardType.string: Data("copy".utf8)],
                    declaredTypes: [PasteboardType.string],
                    capturedAt: capturedAt
                )))
        await watcher.checkForChange()
        await watcher.stop()
        var decisions = stream.makeAsyncIterator()
        let decision = await decisions.next()
        let item = try #require(decision?.item)
        let sampledAt = await observation.sampledAt
        #expect(item.createdAt <= sampledAt)
        if capturedAt == .distantPast {
            #expect(item.createdAt == .distantPast)
        }
    }
}
