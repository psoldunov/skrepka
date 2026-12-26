import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("The daemon lifecycle is ordered", .temporaryFolders)
struct DaemonLifecycleTests {
    /// `start()` runs on the same queue as `stop()`, so a start that loses the
    /// race finds the daemon already stopped and brings nothing up.
    ///
    /// ``Daemon/sessionReport`` is the tell: ``Daemon/startClipboard()`` writes
    /// it before its first `await`, so a nil one means bring-up did not begin.
    @Test("a start that arrives after a stop does not bring the daemon back up")
    func startAfterStopStaysDown() async throws {
        let daemon = try SubmitLimitTests.daemon()
        await daemon.stop()
        try await daemon.start()
        #expect(await daemon.sessionReport == nil)
        #expect(await daemon.captureTask == nil)
    }
}
