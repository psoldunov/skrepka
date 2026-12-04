import Foundation
import Testing

@testable import SkrepkaCore

/// A push source whose notifications end, as an X11 or Wayland backend's do
/// when its display server goes away. The daemon rebuilds its session only once
/// the decisions stream ends, so the end has to reach it.
@Suite("Clipboard watcher, when its source ends")
struct ClipboardWatcherSourceEndTests {
    /// Verifies consumers can detect a disconnected push source.
    @Test("A disconnected push source ends the decisions stream")
    func sourceEndFinishesTheStream() async {
        let source = FakeClipboardSource(pushes: true)
        let watcher = ClipboardWatcher(
            source: source,
            rules: CaptureRules(),
            pollInterval: .seconds(3600),
            sourceProvider: { (nil, []) }
        )
        let stream = await watcher.start()
        await source.finishNotifications()
        let ended = await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var iterator = stream.makeAsyncIterator()
                return await iterator.next() == nil && !Task.isCancelled
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(ended)
        await watcher.stop()
    }
}
