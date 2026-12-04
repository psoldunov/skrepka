import CGtk4

// The fallback window, for a session without wlr-layer-shell — every X11
// session, and GNOME. An ordinary undecorated toplevel the size of the panel
// plus a transparent margin for its shadow, which the panel's own CSS margin
// provides — ``PickerStyle/plainInset``.
//
// On X11 it also gets the utility hints and the keyboard grab a layer surface
// would have given it. On GNOME Wayland those are no-ops and the window is a
// best-effort plain toplevel.
extension PaletteWindow {
    /// Lays the panel out in the plain window and connects its signals.
    ///
    /// A window manager's close — Alt+F4 — dismisses it through the same
    /// command Escape sends, so the controller's hide also drops the history
    /// it reads back to one page. GTK's default handler would destroy the
    /// window and every widget in it while the picker, which is opened again
    /// and again, still points at them. `gtk_window_destroy` emits no close
    /// request, so teardown can still destroy it.
    func buildPlainWindow() {
        gtk_window_set_child(window, panel.root)
        GtkSignal.onCloseRequest(UnsafeMutableRawPointer(window)) { [weak self] in
            guard let self else { return true }
            if let onCommand {
                onCommand(.dismiss)
            } else {
                close()
            }
            return true
        }
        GtkSignal.connect(UnsafeMutableRawPointer(windowWidget), "realize") { [weak self] in
            guard let surface = self?.surface() else { return }
            skrepka_x11_mark_utility(surface)
        }
        GtkSignal.connect(UnsafeMutableRawPointer(windowWidget), "map") { [weak self] in
            self?.presentX11()
        }
        GtkSignal.connect(UnsafeMutableRawPointer(windowWidget), "unmap") { [weak self] in
            guard let surface = self?.surface() else { return }
            skrepka_x11_ungrab_keyboard(surface)
        }
    }

    /// Sizes the window to the panel plus its shadow margin, against the
    /// shortest monitor — a plain toplevel is placed after it is sized, so the
    /// output it lands on is not known yet.
    func resizePlainWindow() {
        let frame = metrics.frame(
            wantedHeight: wantedHeight,
            outputWidth: 0,
            outputHeight: skrepka_smallest_monitor_height())
        // The stylesheet scales the margin it draws the shadow in; so must this.
        let inset = metrics.scale.length(PickerStyle.plainInset)
        let size = (frame.width + inset * 2, frame.height + inset * 2)
        if let lastPlainSize, lastPlainSize == size { return }
        lastPlainSize = size
        gtk_window_set_default_size(window, size.0, size.1)
    }

    private func presentX11() {
        guard let surface = surface() else { return }
        skrepka_x11_center(surface, gtk_widget_get_width(windowWidget), gtk_widget_get_height(windowWidget))
        skrepka_x11_grab_keyboard(surface)
    }

    private func surface() -> OpaquePointer? {
        guard let native = skrepka_window_as_native(window) else { return nil }
        return gtk_native_get_surface(native)
    }
}
