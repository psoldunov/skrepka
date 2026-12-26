import CGtk4
import SkrepkaIPC

// The tray's menu actions and the daemon's answers, split from the controller
// by kind: that file joins the pieces, this one is what they ask for.
extension AppController {
    func perform(_ action: AppMenu.Action) {
        switch action {
        case .problem:
            // The only thing the app can do about a daemon that is not
            // running is try again — and Settings says what went wrong.
            ensureDaemon()
            openSettings()
        case .openPicker:
            showPicker()
        case .clearHistory:
            confirmClearHistory()
        case .settings:
            openSettings()
        case .quit:
            quit()
        }
    }

    // MARK: - The daemon

    /// Starts the daemon if it is not running. The first call to the bus
    /// activates it when the activation file is installed; the starter covers
    /// the installs where it is not.
    func ensureDaemon() {
        let session = session
        let inbox = inbox
        Task(priority: .medium) {
            let outcome = await DaemonStarter.ensureRunning(on: session)
            inbox?.post(.daemon(outcome))
        }
    }

    func handle(_ event: AppEvent) {
        switch event {
        case .daemon(let outcome):
            note(outcome)
        case .cleared(.success(let answer)) where !answer.ok:
            AppAlert.show(message: "History was not cleared", detail: answer.detail)
        case .cleared(.failure(let failure)):
            AppAlert.show(message: "History was not cleared", detail: failure.message)
        case .cleared(.success):
            break
        }
    }

    /// Shows whether the daemon answers, in the tray and in the log.
    ///
    /// A failure is logged once per run of failures: the check repeats every
    /// half minute while the daemon stays away, and the journal needs the
    /// reason, not a line per retry.
    ///
    /// - Parameter outcome: What the daemon starter found.
    private func note(_ outcome: DaemonStarter.Outcome) {
        switch outcome {
        case .running, .started:
            if daemonFailures > 0 {
                AppLog.note("skrepkad is answering")
            }
            daemonFailures = 0
            daemonRecheck?.cancel()
            daemonRecheck = nil
            setDaemonProblem(nil)
        case .failed(let reason):
            if daemonFailures == 0 {
                AppLog.note(reason)
            }
            setDaemonProblem("Skrepka's background service isn't running")
            scheduleDaemonRecheck()
        }
    }

    /// Checks again later — see ``DaemonRecheck``.
    private func scheduleDaemonRecheck() {
        daemonFailures += 1
        daemonRecheck?.cancel()
        let delay = DaemonRecheck.delay(afterFailures: daemonFailures)
        daemonRecheck = LoopTimer(seconds: delay) { [weak self] in
            // Once: a `LoopTimer` repeats until it is cancelled.
            self?.daemonRecheck?.cancel()
            self?.daemonRecheck = nil
            self?.ensureDaemon()
        }
    }

    private func setDaemonProblem(_ headline: String?) {
        guard headline != daemonProblem else { return }
        daemonProblem = headline
        tray?.update(menu: AppMenu.menu(problem: headline))
        tray?.setProblem(headline)
    }

    // MARK: - Interface size

    /// Draws the picker and Settings at `scale`.
    func applyInterfaceScale(_ scale: InterfaceScale) {
        picker?.apply(scale)
        settings.apply(scale)
    }

    /// Keeps an interface size chosen in Settings, and draws at it whether or
    /// not it could be kept — answering why it could not, for the General
    /// pane to show.
    func setInterfaceScale(_ scale: InterfaceScale) -> String? {
        let error = preferencesFile.save(AppPreferences(scale: scale))
        applyInterfaceScale(scale)
        return error
    }

    // MARK: - Clear History

    /// The macOS wording, and the macOS rule: pinned entries stay.
    private func confirmClearHistory() {
        picker?.hide()
        ConfirmDialog.ask(
            over: nil,
            message: "Clear clipboard history?",
            detail: "Pinned entries are kept. This cannot be undone.",
            confirm: "Clear"
        ) { [weak self] in
            self?.clearHistory()
        }
    }

    private func clearHistory() {
        let session = session
        let inbox = inbox
        Task(priority: .medium) {
            do {
                let answer = try await SkrepkaBus.proxy(on: session).clear(keepingPinned: true)
                inbox?.post(.cleared(.success(answer)))
            } catch {
                inbox?.post(.cleared(.failure(ClearFailure(message: String(describing: error)))))
            }
        }
    }
}
