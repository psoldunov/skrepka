import CX11
import Foundation

/// Whether an X11 display will actually accept a connection, and whether it
/// carries the extension the backend needs.
///
/// `DISPLAY` being set proves nothing — it survives in the environment of a
/// process whose server has gone, and it is set inside a Wayland session for
/// XWayland's benefit whether or not XWayland is running. ``SessionProbe`` only
/// believes the variable once this has opened a connection against it.
enum XDisplayProbe {
    /// Opens a connection, checks for XFIXES, and closes it again.
    ///
    /// XFIXES is checked rather than assumed: without it there is no
    /// `XFixesSelectSelectionInput`, the backend has no way to learn that a
    /// selection changed, and it would have to poll `XGetSelectionOwner` —
    /// which is not what this backend is. A server without it is a server this
    /// backend cannot use, so it is not a display worth choosing.
    ///
    /// The extension has shipped in every X.Org release since 2003, so this
    /// returning false is nearly always a display that is simply not there.
    ///
    /// Losing the server once the display is open is an unusable display. Xlib
    /// calls the process-wide I/O handler before the display's exit handler, and
    /// the default one ends the process, so one that returns stands in for it
    /// until the display is closed. Then the caller's is back: in the app that is
    /// GTK's, which ends the process without running exit handlers on a broken
    /// display. The swap covers every display in the process, so nothing on
    /// another thread may be relying on its own handler meanwhile.
    ///
    /// Losing the server inside `XOpenDisplay` still ends the process. The
    /// display's exit handler can only be set on a display that has opened, and
    /// Xlib's own calls `exit`.
    ///
    /// - Parameter displayName: The X11 display to check, or nil to use DISPLAY.
    /// - Returns: Whether the display answered, has XFIXES and was still there at
    ///   the end.
    static func canConnect(_ displayName: String?) -> Bool {
        guard let display = XOpenDisplay(displayName) else { return false }
        let previousHandler = XSetIOErrorHandler { _ in 0 }
        defer { _ = XSetIOErrorHandler(previousHandler) }
        var connectionLost = false
        return withUnsafeMutablePointer(to: &connectionLost) { lost in
            XSetIOErrorExitHandler(
                display,
                { _, context in
                    context?.assumingMemoryBound(to: Bool.self).pointee = true
                }, lost)
            var eventBase: Int32 = 0
            var errorBase: Int32 = 0
            let hasXFixes = XFixesQueryExtension(display, &eventBase, &errorBase) != 0
            XCloseDisplay(display)
            return hasXFixes && !lost.pointee
        }
    }
}
