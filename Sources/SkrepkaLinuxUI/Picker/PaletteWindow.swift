import CGtk4

/// The picker's floating window: an undecorated, keyboard-driven surface that
/// appears over the frontmost app, hosting the one ``PickerPanel``.
///
/// There are three ways to raise it, chosen by ``PickerSurface``. Where the
/// compositor speaks `zwlr_layer_shell_v1` — KWin and sway — it is an overlay
/// layer surface with exclusive keyboard focus, which is the only Wayland
/// mechanism that puts a keyboard-driven surface over the frontmost app without
/// stealing its selection. That surface covers the whole output and is
/// transparent outside the panel — see `PaletteWindow+Overlay.swift` for why.
/// On Wayland without it — GNOME — the same content goes in a maximized
/// toplevel, so a click beside the panel still lands on the picker. On X11 it is
/// an undecorated toplevel the size of the panel, marked above/skip-taskbar,
/// which grabs the keyboard on map the way rofi does, so the first keystroke
/// after the hotkey still lands in the search field. See
/// `PaletteWindow+Plain.swift`.
///
/// Either way it closes when it stops being what the user is working with, as
/// the macOS panel closes when it resigns key: when keyboard focus moves to
/// another window, and — on Wayland, where a click elsewhere lands on the
/// picker's own window — when a click falls outside the panel. KWin moves focus off
/// even an exclusive layer surface when another window is clicked (it treats
/// exclusive and on-demand alike), and GDK turns that `wl_keyboard.leave` into
/// the window going inactive; sway keeps focus there, and the click does the
/// work instead.
///
/// `nonisolated`, and reached from the C key callback through the `gpointer`
/// user data every GTK signal carries — the honest hole in concurrency checking
/// this target describes rather than papers over. Every method runs on GTK's
/// loop thread and nothing else may touch an instance.
public final class PaletteWindow {
    /// Why the palette could not be built. Layer-shell's absence is not one of
    /// them — see the type's discussion.
    public enum Unavailable: Error, CustomStringConvertible {
        case widgetCreationFailed

        public var description: String {
            switch self {
            case .widgetCreationFailed: "The picker could not be built."
            }
        }
    }

    /// Sends a decoded key press — or a click away — out; the window decides
    /// nothing.
    public var onCommand: ((PickerCommand) -> Void)?
    /// Called once a row's context menu has closed.
    var onMenuClosed: (() -> Void)?

    /// The panel the window hosts, for the controller to drive.
    let panel: PickerPanel

    let window: UnsafeMutablePointer<GtkWindow>
    let windowWidget: UnsafeMutablePointer<GtkWidget>
    private let modifierWait: ModifierReleaseWait
    /// The overlay the panel is laid out in, in a window that covers the output
    /// or the work area; nil for a plain window.
    var overlay: UnsafeMutablePointer<GtkWidget>?
    /// Which kind of window this is.
    private let kind = PickerSurface.current
    /// The panel's sizes at the interface size in force.
    var metrics = PaletteMetrics.standard
    /// How tall the panel wants to be for the rows on screen, before the
    /// output's ceiling — what both kinds of window size the panel by.
    var wantedHeight = PaletteMetrics.standard.minimumHeight
    /// The plain window's last size, so an unchanged resize is skipped.
    var lastPlainSize: (Int32, Int32)?
    /// Whether the window has been the active window since it was last shown.
    /// Losing focus dismisses only after having had it, so a compositor that is
    /// slow to activate it cannot close it on the way in.
    var hasBeenActive = false
    /// The look at focus taken once the row menu has closed.
    private var focusRecheck: LoopTimer?

    /// Builds the window around a new panel, hidden, as ``PickerSurface``
    /// chooses.
    ///
    /// - Throws: ``Unavailable/widgetCreationFailed`` when GTK built no widget.
    public init() throws {
        guard let panel = PickerPanel(),
            let window = skrepka_as_window(gtk_window_new()),
            let windowWidget = skrepka_window_as_widget(window),
            let keys = gtk_event_controller_key_new()
        else { throw Unavailable.widgetCreationFailed }

        self.panel = panel
        self.window = window
        self.windowWidget = windowWidget
        self.modifierWait = ModifierReleaseWait(
            modifiers: Self.modifiers,
            schedulePoll: { action in
                let timer = LoopTimer(milliseconds: 15, action)
                return { timer.cancel() }
            },
            scheduleDeadline: { action in
                let timer = LoopTimer(milliseconds: 1_000, action)
                return { timer.cancel() }
            })

        gtk_window_set_decorated(window, 0)
        gtk_widget_add_css_class(windowWidget, "skrepka-picker")
        switch kind {
        case .layerShell:
            try buildOverlay()
            Self.raiseAsOverlay(window)
        case .maximized:
            try buildOverlay()
            GtkSignal.onChange(of: "maximized", on: UnsafeMutableRawPointer(window)) { [weak self] in
                self?.keepMaximized()
            }
            dismissOnCloseRequest()
        case .plain:
            buildPlainWindow()
        }
        connectKeys(keys)
        GtkSignal.onChange(of: "is-active", on: UnsafeMutableRawPointer(window)) { [weak self] in
            self?.activeChanged()
        }
        panel.list.onMenuClosed = { [weak self] in self?.menuClosed() }
        resize()
    }

    // MARK: - Presenting

    /// Shows the window and focuses the search field.
    ///
    /// - Parameter activationToken: The XDG activation token of the shortcut or
    ///   tray click that asked, without which GNOME may refuse the window focus.
    ///   A layer surface ignores it: it has the keyboard by its own mode.
    public func present(activationToken: String? = nil) {
        modifierWait.cancel()
        hasBeenActive = false
        if let activationToken, kind != .layerShell {
            gtk_window_set_startup_id(window, activationToken)
        }
        keepMaximized()
        gtk_window_present(window)
        panel.list.scrollToTop()
        panel.searchBar.focus()
    }

    /// Asks for a maximized window again, on the one kind that needs it: before
    /// every presentation, and when a person restores it — Super+Down on GNOME.
    /// GTK keeps a restored window that way on later presentations, and with no
    /// default size it comes back next to nothing.
    private func keepMaximized() {
        guard kind == .maximized, gtk_window_is_maximized(window) == 0 else { return }
        gtk_window_maximize(window)
    }

    /// Hides the window, keeping it ready to open again — never destroys it, for
    /// the reasons the picker is opened dozens of times a session.
    public func close() {
        modifierWait.cancel()
        gtk_widget_set_visible(windowWidget, 0)
    }

    public var isVisible: Bool {
        gtk_widget_get_visible(windowWidget) != 0
    }

    /// Sizes the panel to fit the rows of its list, clamped to the output.
    func resize() {
        wantedHeight = metrics.wantedHeight(rowHeights: panel.list.layout.heights)
        if let overlay {
            // The overlay covers the output whatever the panel's size, so only
            // the panel's place in it is laid out again — the layer surface
            // itself is not re-committed, which is what could cost a key.
            gtk_widget_queue_allocate(overlay)
        } else {
            resizePlainWindow()
        }
    }

    /// Resizes the panel, and the window around it, for a new interface size.
    func apply(_ metrics: PaletteMetrics) {
        guard metrics != self.metrics else { return }
        self.metrics = metrics
        panel.apply(metrics)
        resize()
    }

    /// Dismisses the picker as Escape would, unless its row menu is open — the
    /// click or focus change that closes a menu is not one that should take
    /// the picker with it.
    func dismissFromOutside() {
        guard isVisible, !panel.list.isMenuOpen else { return }
        onCommand?(.dismiss)
    }

    /// Losing focus dismisses only after the window has had it, so a
    /// compositor that is slow to activate it cannot close it on the way in.
    /// The row menu's popup takes keyboard focus while it is open, which is
    /// why ``dismissFromOutside()`` checks for it.
    private func activeChanged() {
        guard gtk_window_is_active(window) == 0 else {
            hasBeenActive = true
            return
        }
        guard hasBeenActive else { return }
        hasBeenActive = false
        dismissFromOutside()
    }

    /// Reports a closed row menu, then looks at focus again.
    private func menuClosed() {
        onMenuClosed?()
        recheckFocusSoon()
    }

    /// Focus that left while the row menu was open was let go — the popup
    /// takes focus itself — and nothing reports it again once the menu closes:
    /// switch apps with the menu up and the picker would stay over the app
    /// switched to. So look again once the menu has gone. Not at once: the
    /// compositor hands focus back to the window after the popup is gone, and
    /// a check in the same instant would see a window about to be active as
    /// one that lost focus.
    private func recheckFocusSoon() {
        focusRecheck?.cancel()
        focusRecheck = LoopTimer(milliseconds: 250) { [weak self] in
            guard let self else { return }
            focusRecheck?.cancel()
            focusRecheck = nil
            guard gtk_window_is_active(window) == 0 else { return }
            dismissFromOutside()
        }
    }

    // MARK: - Keys

    /// Drops an action still waiting in ``afterModifiersReleased(_:)``.
    func cancelModifierWait() {
        modifierWait.cancel()
    }

    /// Runs `action` when Shift, Alt, Ctrl and Super are up, or after one
    /// second. The deadline keeps a lost release notification from blocking paste.
    func afterModifiersReleased(_ action: @escaping () -> Void) {
        modifierWait.perform(action)
    }

    private static func modifiers() -> PickerModifiers {
        guard let display = gdk_display_get_default(),
            let seat = gdk_display_get_default_seat(display),
            let keyboard = gdk_seat_get_keyboard(seat)
        else { return .pasteBlocking }
        return PickerModifiers(rawValue: gdk_device_get_modifier_state(keyboard).rawValue)
    }

    /// Routes every key press to the window before the widget in focus sees it.
    ///
    /// The signal holds a retain on this object, balanced by
    /// `onContextReleased`; the window takes ownership of `keys`.
    ///
    /// - Parameter keys: A key controller not yet added to a widget.
    private func connectKeys(_ keys: OpaquePointer) {
        gtk_event_controller_set_propagation_phase(keys, GTK_PHASE_CAPTURE)
        skrepka_connect(
            UnsafeMutableRawPointer(keys),
            "key-pressed",
            unsafeBitCast(Self.onKeyPressed, to: GCallback.self),
            Unmanaged.passRetained(self).toOpaque(),
            Self.onContextReleased)
        gtk_widget_add_controller(windowWidget, keys)
    }
}
