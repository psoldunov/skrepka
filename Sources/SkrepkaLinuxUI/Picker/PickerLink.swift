import Foundation
import SkrepkaIPC

/// The picker's side of the session bus: one queue, consumed one call at a
/// time, with every answer posted back as a ``PickerEvent``.
///
/// The shape ``DaemonLink`` established for the Settings window, narrowed to
/// what a picker does — prefetch, search, copy, pin, delete, preview — and with
/// one addition: it watches `HistoryChanged` and re-prefetches, so the
/// controller's cache is warm and `show()` paints without a round trip. The
/// window writes commands synchronously from GTK's thread through the
/// `nonisolated` methods; everything the daemon says comes back through
/// `report`, on the concurrency pool, never a widget in sight.
public actor PickerLink {
    public typealias Connect = @Sendable () async throws -> any PickerDaemon
    public typealias Report = @Sendable (PickerEvent) -> Void

    /// The rows in one page. The list builds a widget tree per row on GTK's loop
    /// thread, so the whole history is not fetched up front: a search reaches all
    /// of it through the daemon, blank history grows a page at a time from the
    /// end of the list, and each reply carries the total.
    static let rowLimit: UInt32 = 200

    enum Command: Sendable {
        /// Re-read the history, and the open search if there is one. The
        /// history is read even under a search because it is what opening the
        /// picker paints: a picker closed on a search would otherwise open on
        /// entries from before the change. With `onlyIfStale`, the history
        /// alone, and only when the last read of it failed.
        case prefetch(onlyIfStale: Bool = false)
        case historyChanged
        case search(String)
        /// How many entries of the history to read from here on, read at once
        /// when it is more than before or the last read failed.
        case historyLimit(UInt32)
        case copy(hash: String, style: CopyStyle, choice: Int)
        /// A pin or a delete: after it the open view is read again.
        case change(@Sendable (any PickerDaemon) async throws -> ActionDocument)
        case preview(PreviewTarget)
        case settings
        case shutdown
    }

    /// Opens a daemon connection for queued calls and transfer watching.
    let connect: Connect
    /// Delivers daemon replies and transfer snapshots to the picker.
    let report: Report
    private let commands: AsyncStream<Command>
    private nonisolated let sink: AsyncStream<Command>.Continuation
    private var consumer: Task<Void, Never>?
    private var watching: Task<Void, Never>?
    private var watchingTransfers: Task<Void, Never>?
    /// The query the open list is showing, so a pin or a delete can redraw the
    /// same view rather than snapping it back to the full history.
    private var lastQuery = ""
    /// How many entries of the history are read — see ``showHistory(limit:)``.
    private var historyLimit = PickerLink.rowLimit
    /// Whether the last read of the full history failed, so the controller's
    /// copy of it — what opening the picker paints — is not what the daemon
    /// holds. See ``opened()``.
    private var historyIsStale = false
    private var pasteAutomatically = true
    private var historyRefreshPending = false

    public init(connect: @escaping Connect, report: @escaping Report) {
        self.connect = connect
        self.report = report
        (commands, sink) = AsyncStream<Command>.makeStream()
    }

    /// Begins consuming, prefetches the history, and starts watching for
    /// changes. Idempotent.
    ///
    /// The prefetch activates a stopped daemon without waiting for the subscription,
    /// and reports a daemon that cannot be reached.
    ///
    /// - Parameter retry: Delay before reconnecting a watch that ended or failed.
    public func start(retryingAfter retry: Duration = .seconds(2)) {
        guard consumer == nil else { return }
        let commands = commands
        consumer = Task { [weak self] in await self?.consume(commands) }
        watching = Task { [weak self] in await self?.watchHistory(retryAfter: retry) }
        watchingTransfers = Task { [weak self] in await self?.watchTransfers(retryAfter: retry) }
        requestHistoryRefresh()
        enqueue(.settings)
    }

    public nonisolated func refresh() { enqueue(.prefetch()) }

    /// The picker opened: re-read the settings, and the history too if the
    /// last read of it failed.
    ///
    /// History is otherwise re-read only on `HistoryChanged` or a new subscription.
    /// A failed login prefetch otherwise leaves an empty list until the next copy.
    public nonisolated func opened() {
        firstPage()
        enqueue(.settings)
        enqueue(.prefetch(onlyIfStale: true))
    }

    /// Reads the history `limit` entries long, until the next search or
    /// ``firstPage()``.
    nonisolated func showHistory(limit: UInt32) { enqueue(.historyLimit(limit)) }

    /// Goes back to reading one page of the history, without reading it now.
    nonisolated func firstPage() { enqueue(.historyLimit(Self.rowLimit)) }

    public nonisolated func search(_ query: String) { enqueue(.search(query)) }
    /// Asks for the picture `target` names.
    public nonisolated func preview(_ target: PreviewTarget) { enqueue(.preview(target)) }
    public nonisolated func refreshSettings() { enqueue(.settings) }
    /// Copies one entry. `choice` comes back in the reply — see ``PickerChoice``.
    public nonisolated func copy(hash: String, style: CopyStyle, choice: Int) {
        enqueue(.copy(hash: hash, style: style, choice: choice))
    }
    /// Pins or unpins the entry `hash`, as `pinned` says.
    public nonisolated func setPinned(hash: String, pinned: Bool) {
        enqueue(.change { try await $0.setPinned(.hash(hash), pinned) })
    }
    /// Deletes the entry `hash`.
    public nonisolated func delete(hash: String) {
        enqueue(.change { try await $0.delete(.hash(hash)) })
    }

    /// Finishes what is queued and stops. Reports nothing more after.
    public func shutdown() async {
        enqueue(.shutdown)
        await consumer?.value
    }

    private nonisolated func enqueue(_ command: Command) { sink.yield(command) }

    // MARK: - The queue

    private func consume(_ commands: AsyncStream<Command>) async {
        for await command in commands where await handle(command) { return }
    }

    /// Runs one command, `command`. Answers whether it was the shutdown.
    private func handle(_ command: Command) async -> Bool {
        switch command {
        case .prefetch, .historyChanged:
            await prefetchRequested(by: command)
        case .search(let query):
            lastQuery = query
            historyLimit = Self.rowLimit
            await refreshOpen()
        case .historyLimit(let limit):
            await readHistory(upTo: limit)
        case .copy(let hash, let style, let choice):
            await act {
                try await self.connect().copy(.hash(hash), style: style)
            } onSuccess: {
                self.report(.copied(choice: choice, automatically: self.pasteAutomatically))
            }
        case .change(let change):
            await act {
                try await change(self.connect())
            } onSuccess: {
                await self.refreshOpen()
            }
        case .preview(let target):
            await loadPreview(target)
        case .settings:
            await loadSettings()
        case .shutdown:
            watching?.cancel()
            watchingTransfers?.cancel()
            sink.finish()
            return true
        }
        return false
    }

    // MARK: - Reading

    /// Runs a queued refresh, releasing the pending signal before its read begins.
    /// - Parameter command: The explicit prefetch or coalesced history signal.
    private func prefetchRequested(by command: Command) async {
        if case .prefetch(let onlyIfStale) = command {
            await prefetch(onlyIfStale: onlyIfStale)
        } else {
            historyRefreshPending = false
            await prefetch(onlyIfStale: false)
        }
    }

    /// See ``Command/prefetch(onlyIfStale:)``.
    private func prefetch(onlyIfStale: Bool) async {
        if !onlyIfStale {
            if !lastQuery.isEmpty { await load(nil) }
            await refreshOpen()
        } else if historyIsStale {
            await load(nil)
        }
    }

    /// Loads one page of the history, or of the matches for `query`, and reports
    /// it. A `nil` query is the history; a real one is a search reply, tagged so
    /// a stale one can be dropped.
    private func load(_ query: String?) async {
        do {
            let daemon = try await connect()
            if let query {
                report(.results(query: query, page: try await daemon.search(query, limit: Self.rowLimit)))
            } else {
                report(.history(try await daemon.history(limit: historyLimit)))
                historyIsStale = false
            }
        } catch {
            if query == nil { historyIsStale = true }
            report(.unreachable(for: error))
        }
    }

    /// See ``Command/historyLimit(_:)``.
    private func readHistory(upTo limit: UInt32) async {
        let grew = limit > historyLimit
        let isRetry = limit > Self.rowLimit && historyIsStale
        historyLimit = limit
        if grew || isRetry { await load(nil) }
    }

    private func refreshOpen() async {
        await load(lastQuery.isEmpty ? nil : lastQuery)
    }

    private func loadSettings() async {
        do {
            pasteAutomatically = try await connect().settings().paste.isAutomatic
            report(.settings(pasteAutomatically: pasteAutomatically))
        } catch {
            AppLog.note("picker: could not read automatic-paste setting: \(error)")
        }
    }

    /// Fetches one picture and reports it. A failure is not worth a footer
    /// error: the row keeps its stand-in. It is still reported, as a preview
    /// with no picture, so the next opening asks again.
    ///
    /// - Parameter target: The picture.
    private func loadPreview(_ target: PreviewTarget) async {
        do {
            report(.preview(target, document: try await target.fetch(from: connect())))
        } catch {
            let reason = PickerEvent.unreachable(for: error).failureDetail
            report(.preview(target, document: .unavailable(reason, contentHash: target.hash)))
        }
    }

    /// Runs a mutating call, reporting its refusal detail or running `onSuccess`.
    private func act(
        _ call: () async throws -> ActionDocument,
        onSuccess: () async -> Void
    ) async {
        do {
            let outcome = try await call()
            if outcome.ok {
                await onSuccess()
            } else {
                report(.failed(outcome.detail))
            }
        } catch {
            report(.failed(PickerEvent.unreachable(for: error).failureDetail))
        }
    }

    // MARK: - Watching

    /// Serializes history signals and reloads after every subscription: a
    /// change made before it, the first included, was never signalled.
    /// Keeps the controller's cache warm by re-prefetching on history changes.
    /// Refreshes go through the command queue so the daemon is asked one thing
    /// at a time.
    /// - Parameter retry: Delay before reconnecting after the stream ends or fails.
    private func watchHistory(retryAfter retry: Duration) async {
        while !Task.isCancelled {
            if let daemon = try? await connect(), let changes = try? await daemon.historyChanges() {
                requestHistoryRefresh()
                for await _ in changes { requestHistoryRefresh() }
            }
            try? await Task.sleep(for: retry)
        }
    }

    /// Queues at most one waiting history refresh; signals during a read retain a final read.
    private func requestHistoryRefresh() {
        guard !historyRefreshPending else { return }
        historyRefreshPending = true
        enqueue(.historyChanged)
    }
}

extension PickerEvent {
    /// The one-line detail of an unreachable event, for the footer.
    fileprivate var failureDetail: String {
        if case .unreachable(let headline, _) = self { return headline }
        return "Something went wrong"
    }
}
