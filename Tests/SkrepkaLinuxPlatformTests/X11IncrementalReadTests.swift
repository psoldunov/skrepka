import CX11
import Foundation
import Testing

@testable import SkrepkaLinuxPlatform

/// The start of an `INCR` transfer, one request at a time.
///
/// The test is both ends: it hands a session the owner's reply directly and
/// plays the owner on a connection of its own, so what reaches the server
/// between two steps is the test's to say rather than the scheduler's.
@Suite("X11 incremental read", .serialized, .enabled(if: HeadlessSession.isAvailable(.xvfb)))
struct X11IncrementalReadTests {
    /// ICCCM §2.7.2: deleting the `INCR` property starts the transfer, and the
    /// owner may write its first chunk at once. Xlib holds a delete back until
    /// the connection is next flushed, so one sent after the start would land on
    /// that chunk here every time.
    @Test("starting a transfer deletes the INCR property once, and never the first chunk")
    func keepsTheFirstChunk() throws {
        let server = try HeadlessSession(.xvfb, label: "incr-start")
        try server.start()
        defer { server.stop() }
        let display = try #require(XOpenDisplay(server.x11Display))
        defer { XCloseDisplay(display) }
        let owner = try #require(XOpenDisplay(server.x11Display))
        defer { XCloseDisplay(owner) }
        let atoms = XAtoms(display: display)
        let session = Self.session(on: display, atoms: atoms)
        XSync(display, 0)

        write(Data([0, 0, 1, 0]), type: atoms.incr, from: owner, to: session, atoms)
        var reply = XSelectionEvent()
        reply.selection = atoms.clipboard
        reply.property = atoms.transferProperty
        session.handle(selectionNotify: reply)
        #expect(session.phase == .incremental(XA_STRING))
        #expect(transferProperty(of: session, from: owner, atoms) == nil)

        let chunk = Data("first chunk".utf8)
        write(chunk, type: XA_STRING, from: owner, to: session, atoms)
        XSync(display, 0)
        #expect(transferProperty(of: session, from: owner, atoms) == chunk)
    }

    /// A session that has asked for `STRING` and waits for the reply.
    ///
    /// - Parameters:
    ///   - display: The session's connection. The caller closes it.
    ///   - atoms: That connection's atoms.
    /// - Returns: The session, with a window of its own.
    private static func session(on display: OpaquePointer, atoms: XAtoms) -> XClipboardSession {
        let session = XClipboardSession(
            state: LinuxClipboardState(), notify: AsyncStream<Void>.makeStream().continuation)
        session.display = display
        session.atoms = atoms
        session.window = XCreateSimpleWindow(display, XDefaultRootWindow(display), 0, 0, 1, 1, 0, 0, 0)
        session.phase = .data(XA_STRING)
        return session
    }

    /// Writes the session's transfer property as the owner, and waits for the
    /// server to have it.
    ///
    /// - Parameters:
    ///   - bytes: The property's new value.
    ///   - type: The type to write it as.
    ///   - owner: The owner's connection.
    ///   - session: The reader whose window holds the property.
    ///   - atoms: The atoms that name the property.
    private func write(
        _ bytes: Data, type: Atom, from owner: OpaquePointer, to session: XClipboardSession, _ atoms: XAtoms
    ) {
        XProperty.write(
            bytes: bytes, display: owner, window: session.window, property: atoms.transferProperty, type: type
        )
        XSync(owner, 0)
    }

    /// What the server holds on the session's transfer property.
    ///
    /// - Parameters:
    ///   - session: The reader whose window holds the property.
    ///   - owner: The connection to look from.
    ///   - atoms: The atoms that name the property.
    /// - Returns: Its bytes, or nil when there is no such property.
    private func transferProperty(
        of session: XClipboardSession, from owner: OpaquePointer, _ atoms: XAtoms
    ) -> Data? {
        XProperty.read(
            display: owner, window: session.window, property: atoms.transferProperty, delete: false)?.bytes
    }
}
