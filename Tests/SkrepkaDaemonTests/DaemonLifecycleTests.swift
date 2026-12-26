import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

@Suite("The daemon lifecycle is ordered", .temporaryFolders)
struct DaemonLifecycleTests {
    /// A daemon with sync off, its data in the test's folder.
    ///
    /// - Returns: The daemon, not started.
    /// - Throws: What `Daemon.init` throws.
    static func daemon() throws -> Daemon {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("lifecycle")
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        return daemon
    }

    /// `start()` runs on the same queue as `stop()`, so a start that loses the
    /// race finds the daemon already stopped and brings nothing up.
    ///
    /// ``Daemon/sessionReport`` is the tell: ``Daemon/startClipboard()`` writes
    /// it before its first `await`, so a nil one means bring-up did not begin.
    @Test("a start that arrives after a stop does not bring the daemon back up")
    func startAfterStopStaysDown() async throws {
        let daemon = try Self.daemon()
        await daemon.stop()
        try await daemon.start()
        #expect(await daemon.sessionReport == nil)
        #expect(await daemon.captureTask == nil)
    }
}
