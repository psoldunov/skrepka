import CGtk4

/// Starting GTK, and running its main loop.
///
/// A type rather than two free calls because `gtk_init()` must happen exactly
/// once, before any widget exists, and a second call is a silent no-op that
/// hides the ordering mistake rather than reporting it.
///
/// `nonisolated`, like everything else in this target. GTK is single-threaded
/// and its main loop is the thread that matters, but marking this `@MainActor`
/// would put every widget behind an isolation boundary that the C callbacks —
/// which are `@convention(c)` and therefore `nonisolated` — could only cross
/// with `MainActor.assumeIsolated`. This repository bans that, and rightly:
/// it is a claim about something the compiler cannot see. Staying nonisolated
/// makes no claim at all, which is the honest position. See ``PaletteWindow``.
public enum GtkSession {
    /// Whether GTK could open the display.
    ///
    /// `gtk_init()` cannot report failure — it aborts the process when it
    /// cannot connect — so this asks `gtk_init_check()` instead, which returns.
    /// A daemon that starts before the session's compositor has to find that
    /// out rather than die.
    @discardableResult
    public static func start() -> Bool {
        gtk_init_check() != 0
    }

    /// Whether the compositor advertises `zwlr_layer_shell_v1`.
    ///
    /// Asked before the picker is built, not while it is being built: without
    /// layer-shell there is no way to put a keyboard-driven surface over the
    /// frontmost app at all — `xdg_toplevel` has no non-activating mode and
    /// `xdg-activation-v1` only hands out tokens to raise other surfaces — so
    /// the answer decides whether the picker can exist in this session rather
    /// than how it looks.
    ///
    /// False on GNOME, whose Mutter implements no layer shell, and on X11,
    /// where the question is not put: the library asserts on an X display.
    public static var isLayerShellAvailable: Bool {
        !isX11 && gtk_layer_is_supported() != 0
    }

    /// Whether the display GTK opened is an X server's rather than a Wayland
    /// compositor's.
    static var isX11: Bool {
        skrepka_display_is_x11() != 0
    }

    /// The layer-shell protocol version the compositor speaks, or 0.
    ///
    /// Worth reporting rather than merely checking: `keyboard_interactivity`'s
    /// `on_demand` mode arrived in version 4, and a compositor stuck on 3 can
    /// only offer `exclusive` — which changes how the picker behaves, not
    /// whether it works.
    public static var layerShellProtocolVersion: UInt32 {
        UInt32(gtk_layer_get_protocol_version())
    }

    /// Creates GTK's main loop and runs it.
    ///
    /// Nothing quits the loop, so this returns only if it could not be created.
    public static func run() {
        guard let loop = g_main_loop_new(nil, 0) else { return }
        g_main_loop_run(loop)
    }
}
