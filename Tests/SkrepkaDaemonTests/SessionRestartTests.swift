import Foundation
import SkrepkaIPC
import SkrepkaLinuxPlatform
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// Clipboard sessions keep retrying until the daemon stops.
@Suite("Rebuilding the clipboard session", .temporaryFolders)
struct SessionRestartTests {
    /// A started daemon with nothing to watch, so no retry is running yet.
    private static func idleDaemon() async throws -> Daemon {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("session-restart")
        let daemon = try Daemon(options: options, environment: [:])
        try await daemon.start()
        return daemon
    }

    @Test("an answering unsupported compositor does not schedule another probe")
    func unsupportedDesktopDoesNotRetry() async throws {
        let daemon = try await Self.idleDaemon()
        let report = SessionProbe.decide(
            waylandGlobals: ["wl_compositor", "wl_seat"],
            waylandDisplay: "wayland-0",
            x11Display: nil,
            desktop: "GNOME"
        )
        await daemon.clipboardUnavailable(report, attempt: 0)
        #expect(await daemon.captureTask == nil)
        await daemon.stop()
    }

    @Test(
        "a display that is late starts retries and is named truthfully in doctor",
        arguments: [["DISPLAY": ":65432"], ["WAYLAND_DISPLAY": "/nonexistent/skdaem-wayland"]])
    func lateDisplayIsRetried(_ environment: [String: String]) async throws {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("late-display")
        let daemon = try Daemon(options: options, environment: environment)
        try await daemon.start()
        let report = await daemon.sessionSection()
        #expect(report.x11Display == environment["DISPLAY"])
        #expect(report.waylandDisplay == environment["WAYLAND_DISPLAY"])
        #expect(report.problem?.contains("No clipboard display is answering") == true)
        #expect(await daemon.captureTask != nil)
        await daemon.stop()
    }

    @Test("a backend that timed out is retried past the delay list, even before any capture")
    func timeoutKeepsRetrying() async throws {
        let daemon = try await Self.idleDaemon()
        #expect(await daemon.captureTask == nil)
        await daemon.scheduleSessionRestart(attempt: Daemon.sessionRetryDelays.count)
        #expect(await daemon.captureTask != nil)
        await daemon.stop()
    }

    @Test("a failed backend keeps retrying past the delay list")
    func refusalKeepsRetrying() async throws {
        let daemon = try await Self.idleDaemon()
        await daemon.scheduleSessionRestart(attempt: Daemon.sessionRetryDelays.count)
        #expect(await daemon.captureTask != nil)
        await daemon.stop()
    }

}
