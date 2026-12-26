/// Which kind of window the picker is, decided by what the session offers.
enum PickerSurface: Equatable, Sendable {
    /// An overlay layer surface covering the output: KWin and sway.
    case layerShell
    /// A transparent maximized window, for a Wayland session without
    /// layer-shell: GNOME. A click on the bare desktop moves no keyboard focus
    /// there, so a window the size of the panel never hears of it — this one
    /// takes the click itself.
    case maximized
    /// A window the size of the panel, which grabs the keyboard: X11.
    case plain

    /// The kind for the display GTK has opened.
    static var current: PickerSurface {
        chosen(hasLayerShell: GtkSession.isLayerShellAvailable, isX11: GtkSession.isX11)
    }

    /// The kind a session calls for.
    ///
    /// - Parameters:
    ///   - hasLayerShell: Whether the compositor speaks `zwlr_layer_shell_v1`.
    ///   - isX11: Whether the display is an X server's.
    /// - Returns: The kind of window to build.
    static func chosen(hasLayerShell: Bool, isX11: Bool) -> PickerSurface {
        if hasLayerShell { return .layerShell }
        return isX11 ? .plain : .maximized
    }
}
