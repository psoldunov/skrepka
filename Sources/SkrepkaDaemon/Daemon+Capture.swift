import Foundation
import Logging
import SkrepkaCore
import SkrepkaLinuxPlatform
import SkrepkaSync

extension Daemon {
    /// How long to wait before rebuilding a session that went away, by
    /// consecutive attempt.
    ///
    /// A compositor restart, a log out and back in, and a session that is never
    /// coming back all look the same from here — so the delay grows and then
    /// stops growing. The same shape `PeerLink.retryDelays` has, and for the
    /// same reason: a user who logs back in after an hour should be captured
    /// within a minute, not within an hour.
    static var sessionRetryDelays: [Duration] {
        [.seconds(1), .seconds(2), .seconds(5), .seconds(15), .seconds(30)]
    }

    /// What to tell somebody reading the journal when the session offers
    /// nothing to watch.
    ///
    /// The systemd unit deliberately carries no `ExecStartPre` test on
    /// `WAYLAND_DISPLAY` and `DISPLAY` — see `packaging/systemd/skrepkad.service`
    /// for why — so this is where the advice that guard used to give now lives.
    /// One place, and the one that can tell GNOME apart from Weston.
    static func remedy(for report: SessionProbe.Report?) -> String {
        guard let report else { return "run `skrepka doctor` for what this session offers" }
        guard report.waylandDisplay == nil, report.x11Display == nil else {
            return report.problem?.asDiagnosticsProblem?.summary
                ?? "run `skrepka doctor` for what this session offers"
        }
        return """
            Neither WAYLAND_DISPLAY nor DISPLAY is set. skrepkad keeps asking the systemd user \
            manager and starts watching as soon as the desktop exports them. If this is a \
            graphical session and it never does, the compositor does not export them — run \
            `systemctl --user import-environment WAYLAND_DISPLAY DISPLAY XDG_SESSION_TYPE`. \
            On a headless machine this is expected, and sync still works.
            """
    }

    /// Starts the clipboard backend and the capture loop over it.
    ///
    /// A session that offers nothing to watch is **reported and stepped over**,
    /// not thrown: GNOME Wayland is exactly that session, and the answer there
    /// is the Shell extension submitting clips over the bus rather than the
    /// daemon refusing to run. `skrepka doctor` is what says so.
    ///
    /// A session with no display at all is the one exception that is waited
    /// out rather than stepped over — see ``waitForDisplay(attempt:)``.
    func startClipboard() async throws {
        let probe = SessionProbe().run(environment: sessionEnvironment)
        sessionReport = probe
        do {
            let running = try await ClipboardBackend.start(environment: sessionEnvironment)
            sessionReport = running.report
            clipboard = running
            hasEverCaptured = true
            startCaptureLoop(over: running)
        } catch ClipboardBackend.StartError.unsupportedSession(let report) {
            sessionReport = report
            logger.warning(
                "nothing to watch in this session",
                metadata: [
                    "reason": .string(report.problem?.reportLine ?? "no backend"),
                    "remedy": .string(Self.remedy(for: report)),
                ]
            )
            if isWaitingForDisplay { waitForDisplay(attempt: 0) }
        } catch ClipboardBackend.StartError.backendFailed(let report, let error) {
            sessionReport = report
            logger.error(
                "the clipboard backend would not start",
                metadata: [
                    "backend": .string(report.backend?.displayName ?? "none"),
                    "error": .string(String(describing: error)),
                ]
            )
            scheduleSessionRestart(attempt: 0, isTransient: Self.isTransient(error))
        }
    }

    /// Whether a backend start ran out of time rather than failed — see
    /// ``scheduleSessionRestart(attempt:isTransient:)``.
    static func isTransient(_ error: any Error) -> Bool {
        if case ClipboardBackend.StartError.backendFailed(_, let inner) = error { return isTransient(inner) }
        return (error as? LinuxSessionStartError) == .timedOut
    }

    /// Reads decisions until the backend stops, then rebuilds the session.
    ///
    /// **The rebuild is the phase's ninth "done when".** A `ClipboardSource`
    /// whose session has died stops producing decisions and its stream
    /// finishes; that is the only signal, and it is enough. What happens next
    /// has to be a full rebuild rather than a reconnect, because the compositor
    /// that comes back may not be the one that went away and may not advertise
    /// the same globals — a Wayland session replaced by an X11 one is an
    /// ordinary thing for a user to do. So the probe runs again from scratch.
    private func startCaptureLoop(over running: ClipboardBackend.Running) {
        let watcher = ClipboardWatcher(source: running.session, rules: CaptureRules())
        self.watcher = watcher
        captureTask = Task { [weak self] in
            let decisions = await watcher.start()
            for await decision in decisions {
                guard !Task.isCancelled else { return }
                await self?.take(decision, from: watcher)
            }
            guard !Task.isCancelled else { return }
            await self?.sessionEnded()
        }
    }

    /// The session's stream finished, which means the compositor or the X
    /// server went away.
    func sessionEnded() async {
        guard !isStopping else { return }
        logger.notice("the clipboard session ended; rebuilding")
        await clipboard?.session.stop()
        clipboard = nil
        watcher = nil
        scheduleSessionRestart(attempt: 0)
    }

    /// Waits, re-probes, and starts whichever backend the session now implies.
    ///
    /// **Whether this ever gives up depends on whether a session has worked
    /// here before, and the difference is the point.**
    ///
    /// A daemon that once had a backend and lost it is watching a compositor
    /// restart — the phase's ninth "done when" is exactly that, and it names
    /// logging out and back in, which comfortably outlasts the whole delay
    /// list. Giving up on it would make the daemon survive a `kwin --replace`
    /// and not a log-out, which is the wrong half. So it keeps retrying at the
    /// last delay, indefinitely: one `SessionProbe` every thirty seconds is an
    /// environment read and at most one connect attempt, which is not spinning.
    ///
    /// A daemon that has *never* had one, on a session that names a display,
    /// has a backend that will not start there, and re-probing the same
    /// display will not change that. So this gives up, says so once, and
    /// leaves the daemon running for the sync and the history it can still
    /// serve. A session naming no display at all never reaches here: that one
    /// is waited out by ``waitForDisplay(attempt:)``.
    ///
    /// A backend that *timed out* is retried like a lost session: it did not
    /// refuse, it only had no first read within
    /// `LinuxSessionTiming.startupTimeout` — likeliest at login, just after the
    /// display appeared — and that says nothing about the next attempt. Only
    /// the latest failure counts, so a later refusal still gives up.
    func scheduleSessionRestart(attempt: Int, isTransient: Bool = false) {
        guard !isStopping else { return }
        let last = Self.sessionRetryDelays.count - 1
        guard attempt <= last || hasEverCaptured || isTransient else {
            logger.error(
                """
                Gave up rebuilding the clipboard session. Nothing is being captured on this \
                machine; sync and `skrepka list` still work. \(Self.remedy(for: sessionReport))
                """
            )
            return
        }
        let delay = Self.sessionRetryDelays[min(attempt, last)]
        captureTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                // Cancelled: the daemon is stopping and there is nothing to
                // rebuild for.
                return
            }
            // Queued, for the reason ``waitForDisplay(attempt:)`` is.
            await self?.enqueue { await $0.restartSession(attempt: attempt) }.value
        }
    }

    private func restartSession(attempt: Int) async {
        guard !isStopping else { return }
        let probe = SessionProbe().run(environment: sessionEnvironment)
        sessionReport = probe
        guard probe.backend != nil else {
            scheduleSessionRestart(attempt: attempt + 1)
            return
        }
        do {
            let running = try await ClipboardBackend.start(environment: sessionEnvironment)
            sessionReport = running.report
            clipboard = running
            hasEverCaptured = true
            sessionRestarts += 1
            logger.notice(
                "rebuilt the clipboard session",
                metadata: [
                    "backend": .string(running.report.backend?.displayName ?? "none"),
                    "restarts": .stringConvertible(sessionRestarts),
                ]
            )
            startCaptureLoop(over: running)
        } catch {
            scheduleSessionRestart(attempt: attempt + 1, isTransient: Self.isTransient(error))
        }
    }

    // MARK: - One capture

    private func take(_ decision: CaptureDecision, from watcher: ClipboardWatcher) async {
        if decision.isNoteworthyRejection {
            logger.notice("\(decision.rejectionLogMessage ?? "nothing was captured")")
        }
        await intake.take(decision, from: watcher, into: self)
    }

    func notifyHistoryChanged() {
        for observer in historyObservers.values { observer.yield(()) }
    }

    /// Fires once each time the history changed — captured here, learned from a
    /// peer, or submitted by a client.
    ///
    /// Carries nothing. A client that cares reads the history afterwards; a
    /// signal carrying the new item would put every clipboard entry on the
    /// session bus for subscribers that only wanted to redraw a menu, and the
    /// bus is not the place for a 30 MB image.
    ///
    /// Each caller gets its own stream and every stream sees every change, for
    /// the reason `PeerDiscovery.startBrowsing()` documents at length: one
    /// shared stream has one buffer and delivers each element to exactly one
    /// consumer, so two subscribers would split the changes between them and
    /// each miss half.
    public func historyChanges() -> AsyncStream<Void> {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let id = UUID()
        historyObservers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeHistoryObserver(id) }
        }
        return stream
    }

    func removeHistoryObserver(_ id: UUID) {
        historyObservers[id] = nil
    }
}

extension Daemon: CaptureSink {
    package var fileLimit: Int { settings.fileSync.maximumBytes }

    package func noteCopy(_ contentHash: String) async -> CopyTicket {
        await session.copied(contentHash)
    }

    package func noteRefusedCopy() async { await session.copied(nil) }

    /// Stores a copy, calling a copied picture file one first: this store
    /// decodes no pictures, so the row's kind and size come from the header.
    package func record(_ item: ClipItem) async -> ClipItem? {
        await recordUnread(ImageFileProbe.refining(item))
    }

    package func recordUnread(_ item: ClipItem) async -> ClipItem? {
        guard await store.capture(item) else { return nil }
        lastCapturedAt = Date()
        notifyHistoryChanged()
        return item
    }

    /// Asks the store for the row at offer time: a repeat of a concealed copy
    /// stays concealed there, and is then not offered.
    package func offer(_ item: ClipItem, ticket: CopyTicket) async {
        await ticket.offer { [store] deviceID in
            guard let stored = await store.livePushSummary(for: item) else { return nil }
            return item.livePush(storedAs: stored, from: deviceID)
        }
    }
}
