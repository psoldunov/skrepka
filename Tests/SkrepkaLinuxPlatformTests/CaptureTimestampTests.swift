import CX11
import Foundation
import SkrepkaCore
import SkrepkaTestSupport
import Testing

@testable import SkrepkaLinuxPlatform

#if canImport(Glibc)
    import Glibc
#endif

/// A capture is dated when the change is seen, not when its owner has finished
/// answering: a history clear made during a slow read has to cover it.
///
/// Both tests hold the owner's answer back until they have noted a time after
/// the reader asked for the data, so neither depends on how fast anything runs.
@Suite("Capture timestamps", .serialized, .temporaryFolders)
struct CaptureTimestampTests {
    /// `wl-copy` runs `cat` once to take stdin and again for every paste, so a
    /// `cat` on its path that waits from the second run on is a late owner.
    @Test("a late Wayland owner", .enabled(if: HeadlessSession.isAvailable(.sway)))
    func wayland() async throws {
        try await BackendHarness.withWayland("stamp") { session, reader in
            let asked = TemporaryFolders.path("asked")
            let release = TemporaryFolders.path("release")
            let copied = TemporaryFolders.path("copied")
            let bin = TemporaryFolders.path("bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: false)
            let cat = bin.appendingPathComponent("cat")
            try Data(
                """
                #!/bin/sh
                if [ -e '\(copied.path)' ]; then
                    : > '\(asked.path)'
                    while [ ! -e '\(release.path)' ]; do sleep 0.02; done
                fi
                : > '\(copied.path)'
                exec /bin/cat "$@"

                """.utf8
            ).write(to: cat)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cat.path)
            var environment = session.childEnvironment
            environment["PATH"] = "\(bin.path):\(environment["PATH"] ?? "/usr/bin:/bin")"

            let before = await reader.changeCount()
            let held = TemporaryFolders.path("held")
            try Data("held".utf8).write(to: held)
            let owner = try Subprocess.spawn(
                "/bin/sh",
                arguments: ["-c", "exec wl-copy --foreground < '\(held.path)'"],
                environment: environment
            ).process
            defer { owner.terminate() }

            try #require(await Self.poll { FileManager.default.fileExists(atPath: asked.path) })
            let whileReading = Date()
            try Data().write(to: release)
            try await expectStamp(on: reader, past: before, noLaterThan: whileReading)
        }
    }

    /// The test owns the selection and refuses the conversion only afterwards.
    @Test("a late X11 owner", .enabled(if: HeadlessSession.isAvailable(.xvfb)))
    func x11() async throws {
        try await BackendHarness.withX11("stamp") { session, reader in
            let display = try #require(XOpenDisplay(session.x11Display))
            defer { XCloseDisplay(display) }
            let window = XCreateSimpleWindow(display, XDefaultRootWindow(display), 0, 0, 1, 1, 0, 0, 0)
            let before = await reader.changeCount()
            XSetSelectionOwner(display, XInternAtom(display, "CLIPBOARD", 0), window, 0)
            XFlush(display)

            var event = XEvent()
            try #require(
                await Self.poll {
                    XCheckTypedEvent(display, SelectionRequest, &event) != 0
                })
            let whileReading = Date()
            let request = event.xselectionrequest
            var reply = XEvent()
            reply.xselection.type = SelectionNotify
            reply.xselection.requestor = request.requestor
            reply.xselection.selection = request.selection
            reply.xselection.target = request.target
            reply.xselection.time = request.time
            XSendEvent(display, request.requestor, 0, 0, &reply)
            XFlush(display)
            try await expectStamp(on: reader, past: before, noLaterThan: whileReading)
        }
    }

    /// Waits for a condition the other process brings about.
    ///
    /// - Parameter condition: Checked until it holds.
    /// - Returns: Whether it held within ten seconds.
    private static func poll(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Checks the date of the capture the released owner completes.
    ///
    /// - Parameters:
    ///   - reader: The running backend under test.
    ///   - before: Its change count before the copy.
    ///   - limit: A time at which the read was still waiting.
    private func expectStamp(
        on reader: some HeadlessReader, past before: Int, noLaterThan limit: Date
    ) async throws {
        try #require(await BackendHarness.waitForChange(past: before, on: reader) != nil)
        guard case .contents(let snapshot) = await reader.read(sourceBundleID: nil) else {
            Issue.record("expected a snapshot")
            return
        }
        #expect(snapshot.capturedAt <= limit)
    }
}
