import CGtk4
import SkrepkaIPC

/// Everything the running app does, joined in one place: the picker, the tray
/// icon, the global shortcut, the Settings window, and the daemon all of them
/// depend on.
///
/// Lives on GTK's main-loop thread, and so do the pieces it owns — the tray and
/// the shortcut talk to the bus through GDBus on this same loop. The one thing
/// that happens elsewhere, calls to the daemon, reports back through ``inbox``
/// as ``AppEvent`` values.
final class AppController {
    /// The shortcut the portal is asked to bind, and the ID its `Activated`
    /// signal names.
    static let pickerShortcutID = "show-picker"

    let application: UnsafeMutablePointer<GtkApplication>
    /// One connection for every window's calls to the daemon. A `BusSession`
    /// reconnects by itself when the daemon restarts, so it is made once.
    let session = BusSession(bus: .session)
    let settings: SettingsHost
    let picker: PickerController?
    let tray: TrayIcon?
    let shortcuts: GlobalShortcuts
    let paste: PasteCoordinator
    let appearance = AppearanceMonitor()
    /// The app's own settings file, and the interface size it holds.
    let preferencesFile = AppPreferencesFile.standard()
    let inbox: MainLoopInbox<AppEvent>?
    private var watch: MainLoopWatch<AppEvent>?
    private var isHolding = false
    /// What is wrong with the daemon, as the tray's problem row says it; nil
    /// while it answers.
    var daemonProblem: String?
    /// Checks that have failed in a row, which sets how long until the next.
    var daemonFailures = 0
    /// The next check, while the daemon is not answering.
    var daemonRecheck: LoopTimer?
    /// The activation token the tray or the shortcut last handed over, spent on
    /// the next window opened — how a Wayland compositor lets that window take
    /// focus.
    var activationToken: String?
    /// Called at the end of ``quit()``, once this controller has given up its
    /// hold. The shell drops it, so the next command builds a fresh one.
    var onQuit: (() -> Void)?

    init(application: UnsafeMutablePointer<GtkApplication>) {
        self.application = application
        let session = session
        let connect: @Sendable () async throws -> DaemonProxy = {
            try await SkrepkaBus.proxy(on: session)
        }
        let shortcuts = GlobalShortcuts(applicationID: SkrepkaApplication.applicationID)
        let paste = PasteCoordinator(portalConnection: { [weak shortcuts] in
            shortcuts?.desktopConnection
        })
        self.shortcuts = shortcuts
        self.paste = paste
        settings = SettingsHost(
            application: application,
            pasteMechanism: paste.mechanism,
            pasteAutomaticallyChanged: { [weak paste] in paste?.setAutomaticPasteEnabled($0) },
            connect: { try await connect() }
        )
        picker = Self.makePicker(paster: paste) { try await connect() }
        tray = Self.makeTray()
        // An inbox is an eventfd; failing to make one means the process is out
        // of descriptors. The app still opens its windows without it — it only
        // loses the daemon starter's report.
        inbox = try? MainLoopInbox()
    }

    /// Brings the app up: holds it open without a window, shows the tray,
    /// binds the shortcut, builds the picker hidden, and makes sure the daemon
    /// is running.
    func start() {
        // Held for as long as the app runs: it has a tray icon and a shortcut
        // and, most of the time, no window at all.
        g_application_hold(skrepka_as_application(application))
        isHolding = true
        if let inbox {
            watch = try? MainLoopWatch(inbox: inbox) { [weak self] event in
                self?.handle(event)
            }
        }
        wire()
        appearance.start()
        applyInterfaceScale(preferencesFile.load().scale)
        picker?.apply(appearance.current)
        picker?.start()
        tray?.start()
        shortcuts.start()
        ensureDaemon()
    }

    func perform(_ command: AppCommand) {
        switch command {
        case .showPicker:
            showPicker()
        case .togglePicker:
            togglePicker()
        case .openSettings:
            openSettings()
        case .background, .help, .quit, .status:
            break
        }
    }

    /// Ends the app. The daemon is a separate service and keeps running.
    ///
    /// Not an immediate `g_application_quit` when a Settings window is open:
    /// its link still has to refuse a pairing code nobody confirmed and close a
    /// pairing window it opened, and the window holds the application until it
    /// has. Releasing this controller's own hold is what lets the app end then,
    /// and at once when nothing is winding up.
    func quit() {
        picker?.hide()
        watch?.cancel()
        watch = nil
        daemonRecheck?.cancel()
        daemonRecheck = nil
        settings.closeAll()
        if isHolding {
            isHolding = false
            g_application_release(skrepka_as_application(application))
        }
        if !settings.isWindingUp {
            g_application_quit(skrepka_as_application(application))
        }
        onQuit?()
    }

    // MARK: - Windows

    /// Opens the picker, or Settings when the picker could not be built.
    func showPicker() {
        guard let picker else {
            openSettings()
            return
        }
        picker.show(activationToken: takeActivationToken())
    }

    /// Opens or closes the picker, or opens Settings when there is none.
    func togglePicker() {
        guard let picker else {
            openSettings()
            return
        }
        picker.toggle(activationToken: takeActivationToken())
    }

    /// Closes the picker and raises the Settings window.
    func openSettings() {
        picker?.hide()
        settings.present(activationToken: takeActivationToken())
    }

    /// The token waiting to be spent, which is good for one window.
    private func takeActivationToken() -> String? {
        defer { activationToken = nil }
        return activationToken
    }

    // MARK: - Wiring

    /// Connects what the windows, the tray and the shortcut report to what the
    /// app does about it.
    private func wire() {
        picker?.onOpenSettings = { [weak self] in self?.openSettings() }
        appearance.onChange = { [weak self] preference in
            self?.picker?.apply(preference)
            self?.settings.apply(preference)
        }
        settings.onInterfaceScale = { [weak self] scale in self?.setInterfaceScale(scale) }
        shortcuts.onActivated = { [weak self] shortcutID, token in
            guard shortcutID == Self.pickerShortcutID else { return }
            self?.activationToken = token
            self?.togglePicker()
        }
        shortcuts.onStateChanged = { [weak self] state in
            guard let self else { return }
            AppLog.note("shortcut: \(state.summary) (app ID \(shortcuts.registration))")
            settings.setShortcut(state)
        }
        tray?.onActivate = { [weak self] in self?.togglePicker() }
        tray?.onActivationToken = { [weak self] token in self?.activationToken = token }
        tray?.onMenuItem = { [weak self] id in
            guard let action = AppMenu.action(for: id) else { return }
            self?.perform(action)
        }
    }

    /// Builds the picker, logging why when it cannot be built.
    ///
    /// - Parameters:
    ///   - paster: Pastes a chosen entry.
    ///   - connect: Opens a connection to the daemon.
    /// - Returns: The picker, or nil when it could not be built.
    private static func makePicker(
        paster: any PasteHandling,
        connect: @escaping @Sendable () async throws -> any PickerDaemon
    ) -> PickerController? {
        do {
            let picker = try PickerController(connect: connect)
            picker.paster = paster
            return picker
        } catch {
            AppLog.note("the picker could not be built: \(error)")
            return nil
        }
    }

    /// Builds the tray icon, logging why when it cannot be built.
    ///
    /// - Returns: The icon, or nil when it could not be built.
    private static func makeTray() -> TrayIcon? {
        do {
            return try TrayIcon(menu: AppMenu.menu(problem: nil))
        } catch {
            AppLog.note("no tray icon: \(error)")
            return nil
        }
    }
}

/// What reaches the app's main loop from the bus.
enum AppEvent: Sendable {
    /// What the daemon starter found.
    case daemon(DaemonStarter.Outcome)
    /// What Clear History answered, or why it could not be asked.
    case cleared(Result<ActionDocument, ClearFailure>)
}

/// Why Clear History could not reach the daemon, as a sentence.
struct ClearFailure: Error, Sendable {
    let message: String
}
