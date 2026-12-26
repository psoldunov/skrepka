import Foundation
import SkrepkaCore
import Testing

@testable import SkrepkaLinuxPlatform

/// Starts a backend over a headless session, and waits on it.
enum BackendHarness {
    /// Gives a Wayland backend a headless Sway, and takes both away afterwards.
    static func withWayland<T>(
        _ label: String,
        _ body: (HeadlessSession, DataControlReader) async throws -> T
    ) async throws -> T {
        let session = try HeadlessSession(.sway, label: label)
        try session.start()
        let reader = DataControlReader(.wlrDataControl, displayName: session.waylandSocketPath)
        return try await run(reader, in: session, body)
    }

    /// Gives an X11 backend an Xvfb, and takes both away afterwards.
    static func withX11<T>(
        _ label: String,
        _ body: (HeadlessSession, XFixesReader) async throws -> T
    ) async throws -> T {
        let session = try HeadlessSession(.xvfb, label: label)
        try session.start()
        let reader = XFixesReader(displayName: session.x11Display)
        return try await run(reader, in: session, body)
    }

    /// Reader first, and *awaited*, before the session goes.
    ///
    /// Not `defer`, on either half. `defer` cannot `await`, so the only shape
    /// it allows is `defer { Task { await reader.stop() } }`, which merely
    /// spawns the teardown and returns: the compositor or the X server is then
    /// killed while the reader is still unbinding from it. Both readers'
    /// `stop()` waits rather than signals precisely so that cannot happen, and
    /// the suites are `.serialized` on the same assumption.
    private static func run<Reader: ClipboardSession, T>(
        _ reader: Reader,
        in session: HeadlessSession,
        _ body: (HeadlessSession, Reader) async throws -> T
    ) async throws -> T {
        do {
            try await reader.start()
        } catch {
            session.stop()
            throw error
        }

        do {
            let value = try await body(session, reader)
            await reader.stop()
            session.stop()
            return value
        } catch {
            await reader.stop()
            session.stop()
            throw error
        }
    }

    /// Expects a copy from another application to reach a reader's
    /// notification stream.
    ///
    /// `start()` publishes the clipboard's existing contents and the stream
    /// buffers without bound, so what is already queued is drained before the
    /// copy. That is what makes the expectation about the copy.
    ///
    /// - Parameters:
    ///   - session: The compositor or server the copy is made on.
    ///   - stream: The reader's change notifications.
    static func assertNotifiesOnCopy(
        session: HeadlessSession,
        stream: AsyncStream<Void>
    ) async {
        let counter = NotificationCounter()
        let pump = Task { for await _ in stream { await counter.bump() } }
        defer { pump.cancel() }

        try? await Task.sleep(for: .milliseconds(300))
        let before = await counter.value
        #expect(session.copy("notify me"))

        var notified = false
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while ContinuousClock.now < deadline, !notified {
            notified = await counter.value > before
            if !notified { try? await Task.sleep(for: .milliseconds(20)) }
        }
        #expect(notified)
    }

    /// Waits for a reader's change counter to move past a known value.
    ///
    /// The counter rather than the notification stream, because the stream is
    /// what `ClipboardWatcher` consumes and a test that drained it would be
    /// competing with the thing it is meant to be proving.
    static func waitForChange(
        past previous: Int,
        on reader: some ClipboardSource,
        timeout: Duration = .seconds(5)
    ) async -> Int? {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            let current = await reader.changeCount()
            if current > previous { return current }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return nil
    }

    /// Offers text under its MIME name alone and reads it back under the older
    /// ones. The pastes order the write's own report before the last checks, as
    /// both protocols deliver events in order.
    static func assertServesTextAliases(
        session: HeadlessSession,
        reader: some ClipboardSession
    ) async throws {
        let before = await reader.changeCount()
        let text = "naïve café"
        await reader.setSelection(["text/plain;charset=utf-8": Data(text.utf8)], as: .copy)
        #expect(await pasteUntil(text, from: session, mimeType: "text/plain;charset=utf-8") == text)
        #expect(session.paste(mimeType: "UTF8_STRING") == text)
        #expect(session.paste(mimeType: "text/plain") == text)
        #expect(session.paste(mimeType: "STRING", encoding: .isoLatin1) == text)

        #expect(await reader.changeCount() == before + 1)
        guard case .ownWrite(let snapshot) = await reader.read(sourceBundleID: nil) else {
            Issue.record("expected readable contents")
            return
        }
        #expect(snapshot.representations == [PasteboardType.string: Data(text.utf8)])
        #expect(snapshot.declaredTypes == ["text/plain;charset=utf-8", PasteboardType.string])

        let balloon = "naïve 🎈"
        await reader.setSelection(["text/plain;charset=utf-8": Data(balloon.utf8)], as: .copy)
        #expect(await pasteUntil(balloon, from: session, mimeType: "UTF8_STRING") == balloon)
        #expect(session.paste(mimeType: "STRING", encoding: .isoLatin1) == nil)
    }

    /// Pastes until another application reads `expected`, or gives up.
    ///
    /// A selection write is queued for the session's own loop, so the paste is
    /// retried until the compositor or the server has actually been told.
    static func pasteUntil(
        _ expected: String,
        from session: HeadlessSession,
        mimeType: String? = nil,
        timeout: Duration = .seconds(5)
    ) async -> String? {
        var pasted: String?
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline, pasted != expected {
            pasted = session.paste(mimeType: mimeType)
            if pasted != expected { try? await Task.sleep(for: .milliseconds(50)) }
        }
        return pasted
    }
}

/// Counts notifications from a background task, so a test can assert one
/// arrived *after* a particular moment rather than at all.
private actor NotificationCounter {
    private(set) var value = 0

    /// Counts one notification.
    func bump() { value += 1 }
}
