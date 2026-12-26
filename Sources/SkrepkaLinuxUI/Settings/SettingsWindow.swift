import CGtk4
import SkrepkaLinuxPlatform

/// The Settings window: a sidebar of sections on the left and the chosen
/// section's page on the right, under a title bar drawn in the same colours.
///
/// An ordinary toplevel on purpose — not a layer-shell surface like the
/// picker. Settings is a window the user opens from the tray or the picker,
/// moves, and closes; it takes focus the way every other window does, and it
/// needs nothing a plain `xdg_toplevel` does not give it on every compositor.
///
/// Its title bar is GTK's own header bar, which GTK draws client-side on KDE
/// anyway; setting one is what lets the stylesheet colour it, so the window
/// does not wear Breeze's chrome over the picker's palette.
final class SettingsWindow {
    /// Called as the window closes. Its link is still winding up.
    var onClosed: (() -> Void)?
    /// Called once the link has shut down, after ``onClosed``. Nothing of this
    /// window is used after it.
    var onFinished: (() -> Void)?

    private let application: UnsafeMutablePointer<GtkApplication>
    private let window: UnsafeMutablePointer<GtkWindow>
    private let sidebar: SettingsSidebar
    private let content: SettingsContent
    private let controller: SyncController
    private let preferences: PreferencesController

    struct Services {
        let link: DaemonLink
        let inbox: MainLoopInbox<SyncEvent>
        let connect: PreferencesJobs.Connect
        let autostart: AutostartEntry
        let shortcut: GlobalShortcutsState
        let pasteMechanism: PasteMechanism
        let pasteAutomaticallyChanged: (Bool) -> Void
        /// The interface size in force, for the General pane.
        let interfaceScale: InterfaceScaleStatus
        /// Keeps a new interface size and redraws at it, answering where it
        /// stands now.
        let chooseInterfaceScale: (InterfaceScale) -> InterfaceScaleStatus
    }

    init(application: UnsafeMutablePointer<GtkApplication>, services: Services) throws {
        guard let widget = gtk_application_window_new(application),
            let window = skrepka_as_window(widget),
            let split = GtkBuild.box(vertical: false, spacing: 0)
        else { throw SettingsError.widgetCreationFailed }
        gtk_widget_add_css_class(widget, SettingsStyle.window)
        gtk_window_set_title(window, "Skrepka Settings")
        Self.size(window, at: services.interfaceScale.scale)
        try Self.installTitlebar(on: window)

        let sidebar = try SettingsSidebar()
        let content = try SettingsContent()
        GtkBuild.append(sidebar.widget, to: split)
        GtkBuild.append(content.stack, to: split)
        gtk_window_set_child(window, split)

        let dialog = try PairingDialog(parent: window)
        self.application = application
        self.window = window
        self.sidebar = sidebar
        self.content = content
        self.controller = try SyncController(
            pane: content.panes.sync,
            dialog: dialog,
            parent: window,
            link: services.link,
            inbox: services.inbox)
        self.preferences = try PreferencesController(panes: content.panes, parent: window, services: services)
        wire()
    }

    private func wire() {
        let applicationObject = skrepka_as_application(application)
        controller.onShutDown = { [weak self] in
            g_application_release(applicationObject)
            self?.onFinished?()
        }
        sidebar.onSelect = { [weak self] section in self?.show(section) }
        GtkSignal.onCloseRequest(UnsafeMutableRawPointer(window)) { [weak self] in
            self?.closing()
            return false
        }
    }

    /// The size the window opens at: 900×660 at the design size, sized for the
    /// Steam Deck's 1280×800 — the sidebar and a page of cards side by side,
    /// with the panel's height to spare. A larger interface size opens it
    /// larger, but no larger than five sixths of the smallest screen each way,
    /// so the title bar and its buttons stay on it; the page scrolls instead.
    /// Never smaller than the design size, which is the size it has always
    /// opened at.
    ///
    /// - Parameter screen: the narrowest monitor's width and the shortest
    ///   one's height, each 0 when it is not known.
    static func defaultSize(
        at scale: InterfaceScale, screen: (width: Int32, height: Int32)
    ) -> (width: Int32, height: Int32) {
        (fitted(900, at: scale, screen: screen.width), fitted(660, at: scale, screen: screen.height))
    }

    /// Gives `window` ``defaultSize(at:screen:)`` for the screens GDK knows.
    /// On a window already showing, GTK queues a resize to the new default
    /// (`gtk_window_set_default_size`, GTK 4.12); a maximized, tiled or full
    /// screen window keeps the size the compositor gave it. A floating one
    /// grows from where it stands — the compositor places it, not the app.
    private static func size(_ window: UnsafeMutablePointer<GtkWindow>, at scale: InterfaceScale) {
        let size = defaultSize(
            at: scale, screen: (skrepka_smallest_monitor_width(), skrepka_smallest_monitor_height()))
        gtk_window_set_default_size(window, size.width, size.height)
    }

    private static func fitted(_ design: Int32, at scale: InterfaceScale, screen: Int32) -> Int32 {
        let wanted = scale.length(design)
        guard screen > 0 else { return wanted }
        return min(wanted, max(design, screen * 5 / 6))
    }

    /// Gives `window` a header bar titled "Settings", in place of the desktop's.
    ///
    /// - Parameter window: The window.
    /// - Throws: ``SettingsError/widgetCreationFailed`` when GTK refuses a widget.
    private static func installTitlebar(on window: UnsafeMutablePointer<GtkWindow>) throws {
        guard let bar = gtk_header_bar_new(),
            let title = GtkBuild.label("Settings")
        else { throw SettingsError.widgetCreationFailed }
        gtk_widget_add_css_class(title, "title")
        gtk_header_bar_set_title_widget(skrepka_as_header_bar(bar), title)
        gtk_window_set_titlebar(window, bar)
    }

    /// Raises the window, spending `activationToken` on it when there is one.
    func present(activationToken: String? = nil) {
        if let activationToken {
            gtk_window_set_startup_id(window, activationToken)
        }
        gtk_window_present(window)
    }

    /// Brings `section` forward, as a click on its sidebar row would.
    func select(_ section: SettingsSection) {
        sidebar.select(section)
    }

    /// Restyles for a dark or light desktop and its accent.
    func apply(_ appearance: AppearancePreference) {
        sidebar.apply(appearance)
    }

    /// Resizes to the size the window opens at for `scale` — the stylesheet
    /// has already grown everything inside it.
    func apply(_ scale: InterfaceScale) {
        Self.size(window, at: scale)
    }

    func setShortcut(_ state: GlobalShortcutsState) {
        preferences.setShortcut(state)
    }

    /// Closes it as the title bar's button would, running the same close
    /// request.
    func close() {
        gtk_window_close(window)
    }

    private func show(_ section: SettingsSection) {
        content.show(section)
        switch section {
        case .history, .privacy, .sync: preferences.load()
        case .diagnostics: preferences.diagnose()
        case .general: break
        }
    }

    /// Held until the link has closed a pairing window it opened: a window
    /// going away must not end the process before that call goes out.
    private func closing() {
        g_application_hold(skrepka_as_application(application))
        onClosed?()
        preferences.close()
        controller.close()
    }
}
