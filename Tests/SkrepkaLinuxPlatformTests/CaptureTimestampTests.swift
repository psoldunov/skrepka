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
    /// Checks that an existing X11 owner protects its copy before any ownership change.
    ///
    /// `xclip` exits before the child it forks has asked for the selection, so
    /// the copy is pasted back once before the reader starts: a reader that
    /// connects earlier finds no owner to date.
    @Test("an initial X11 owner dates the foreign copy", .enabled(if: HeadlessSession.isAvailable(.xvfb)))
    func initialX11Owner() async throws {
        try await BackendHarness.withX11("initial-stamp") { session, _ in
            try #require(session.copy("existing copy"))
            try #require(await BackendHarness.pasteUntil("existing copy", from: session) == "existing copy")
            try await expectInitialStamp(on: XFixesReader(displayName: session.x11Display))
        }
    }

    /// Checks that Wayland's initial offer has the same protection as later offers.
    @Test("an initial Wayland owner dates the foreign copy", .enabled(if: HeadlessSession.isAvailable(.sway)))
    func initialWaylandOwner() async throws {
        try await BackendHarness.withWayland("initial-stamp") { session, _ in
            try #require(session.copy("existing copy"))
            try await expectInitialStamp(
                on: DataControlReader(.wlrDataControl, displayName: session.waylandSocketPath))
        }
    }

    /// Reads an already-owned clipboard and checks its foreign-copy baseline.
    ///
    /// - Parameter reader: A reader that has not connected to the clipboard yet.
    private func expectInitialStamp(on reader: some ClipboardSession) async throws {
        do {
            try await reader.start()
            guard case .contents(let snapshot) = await reader.read(sourceBundleID: nil) else {
                Issue.record("expected the existing owner's snapshot")
                await reader.stop()
                return
            }
            #expect(snapshot.representations[PasteboardType.string] == Data("existing copy".utf8))
            let detectedAt = try #require(reader.lastForeignCopyAt)
            #expect(detectedAt == snapshot.capturedAt)
            await reader.stop()
        } catch {
            await reader.stop()
            throw error
        }
    }

    /// `wl-copy` runs `cat` once to take stdin and again for every paste, so a
    /// `cat` on its path that waits from the second run on is a late owner.
    @Test("a late Wayland owner", .enabled(if: HeadlessSession.isAvailable(.sway)))
    func wayland() async throws {
        try await BackendHarness.withWayland("stamp") { session, reader in
            let asked = TemporaryFolders.path("asked")
            let release = TemporaryFolders.path("release")
            let log = TemporaryFolders.path("owner-stderr")
            let before = await reader.changeCount()
            #expect(reader.lastForeignCopyAt == nil)
            let owner = try Self.startLateWaylandOwner(
                in: session, asked: asked, release: release, log: log)
            defer { owner.terminate() }

            let requested = await Self.poll { FileManager.default.fileExists(atPath: asked.path) }
            try #require(
                requested,
                "Wayland owner did not receive a read request; status: \(String(describing: owner.status())); stderr: \(HeadlessSession.tail(of: log))"
            )
            let whileReading = Date()
            let detectedAt = try #require(reader.lastForeignCopyAt)
            #expect(detectedAt <= whileReading)
            #expect(await reader.changeCount() == before)
            try Data().write(to: release)
            try await expectStamp(on: reader, past: before, noLaterThan: whileReading)
            #expect(reader.lastForeignCopyAt == detectedAt)
        }
    }

    /// Starts a Wayland owner whose paste response waits for a release file.
    /// A static executable avoids `ETXTBSY` when another process still holds
    /// a generated script open for writing during parallel test startup.
    ///
    /// - Parameters:
    ///   - session: The compositor hosting the owner.
    ///   - asked: Marker created when the owner receives a paste request.
    ///   - release: Marker the test creates to unblock that request.
    ///   - log: File receiving the owner's diagnostic standard error.
    /// - Returns: The foreground owner process, which the caller must terminate.
    private static func startLateWaylandOwner(
        in session: HeadlessSession, asked: URL, release: URL, log: URL
    ) throws -> Subprocess {
        let copied = TemporaryFolders.path("copied")
        let bin = TemporaryFolders.path("bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: false)
        let cat = bin.appendingPathComponent("cat")
        let wrapper = URL(filePath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/test-support/late-wayland-cat.sh")
        try FileManager.default.createSymbolicLink(at: cat, withDestinationURL: wrapper)
        var environment = session.childEnvironment
        environment["PATH"] = "\(bin.path):\(environment["PATH"] ?? "/usr/bin:/bin")"
        environment["SKREPKA_TEST_COPIED"] = copied.path
        environment["SKREPKA_TEST_ASKED"] = asked.path
        environment["SKREPKA_TEST_RELEASE"] = release.path

        let held = TemporaryFolders.path("held")
        try Data("held".utf8).write(to: held)
        return try Subprocess.spawn(
            "/bin/sh",
            arguments: ["-c", "exec wl-copy --foreground < '\(held.path)'"],
            environment: environment,
            stderrPath: log.path
        ).process
    }

    /// The test owns the selection and refuses the conversion only afterwards.
    @Test("a late X11 owner", .enabled(if: HeadlessSession.isAvailable(.xvfb)))
    func x11() async throws {
        try await BackendHarness.withX11("stamp") { session, reader in
            let display = try #require(XOpenDisplay(session.x11Display))
            defer { XCloseDisplay(display) }
            let window = XCreateSimpleWindow(display, XDefaultRootWindow(display), 0, 0, 1, 1, 0, 0, 0)
            let before = await reader.changeCount()
            #expect(reader.lastForeignCopyAt == nil)
            XSetSelectionOwner(display, XInternAtom(display, "CLIPBOARD", 0), window, 0)
            XFlush(display)

            var event = XEvent()
            try #require(
                await Self.poll {
                    XCheckTypedEvent(display, SelectionRequest, &event) != 0
                })
            let whileReading = Date()
            let detectedAt = try #require(reader.lastForeignCopyAt)
            #expect(detectedAt <= whileReading)
            #expect(await reader.changeCount() == before)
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
            #expect(reader.lastForeignCopyAt == detectedAt)
        }
    }

    /// Replaces a blocked foreign read with an own write, then releases the stale reply.
    ///
    /// - Parameter write: Whether the own write should publish its bytes or remain a handoff.
    @Test(
        "an X11 own selection abandons the previous capture",
        .enabled(if: HeadlessSession.isAvailable(.xvfb)),
        arguments: [SelectionWrite.copy, .handoff]
    )
    func ownSelectionAbandonsCapture(_ write: SelectionWrite) async throws {
        try await BackendHarness.withX11("abandon-capture") { session, reader in
            let display = try #require(XOpenDisplay(session.x11Display))
            defer { XCloseDisplay(display) }
            let window = XCreateSimpleWindow(display, XDefaultRootWindow(display), 0, 0, 1, 1, 0, 0, 0)
            let before = await reader.changeCount()
            XSetSelectionOwner(display, XInternAtom(display, "CLIPBOARD", 0), window, 0)
            XFlush(display)
            var event = XEvent()
            try #require(await Self.poll { XCheckTypedEvent(display, SelectionRequest, &event) != 0 })
            let request = event.xselectionrequest

            await reader.setSelection(["UTF8_STRING": Data("picked".utf8)], as: write)
            try #require(await BackendHarness.pasteUntil("picked", from: session) == "picked")
            let afterOwn = await reader.changeCount()
            #expect(afterOwn == before + (write == .copy ? 1 : 0))

            var reply = XEvent()
            reply.xselection.type = SelectionNotify
            reply.xselection.requestor = request.requestor
            reply.xselection.selection = request.selection
            reply.xselection.target = request.target
            reply.xselection.time = request.time
            XSendEvent(display, request.requestor, 0, 0, &reply)
            XFlush(display)
            #expect(
                await BackendHarness.waitForChange(past: afterOwn, on: reader, timeout: .milliseconds(300))
                    == nil)
            #expect(await reader.changeCount() == afterOwn)
            if write == .copy {
                guard case .ownWrite(let snapshot) = await reader.read(sourceBundleID: nil) else {
                    Issue.record("a stale capture replaced the own write")
                    return
                }
                #expect(snapshot.representations[PasteboardType.string] == Data("picked".utf8))
            }
        }
    }

    /// Waits for a condition the other process brings about.
    ///
    /// - Parameter condition: Checked until it holds.
    /// - Returns: Whether it held within thirty seconds.
    private static func poll(_ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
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
        on reader: some ClipboardSession, past before: Int, noLaterThan limit: Date
    ) async throws {
        try #require(await BackendHarness.waitForChange(past: before, on: reader) != nil)
        guard case .contents(let snapshot) = await reader.read(sourceBundleID: nil) else {
            Issue.record("expected a snapshot")
            return
        }
        #expect(snapshot.capturedAt <= limit)
        #expect(snapshot.capturedAt == reader.lastForeignCopyAt)
    }
}
