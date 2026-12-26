import Foundation
import SkrepkaCore

extension Daemon {
    /// Emits the first invalidation immediately, then at most four per second with a trailing signal.
    func notifyHistoryChanged() {
        guard !isStopping else { return }
        guard historySignalTask == nil else {
            historySignalPending = true
            return
        }
        for observer in historyObservers.values { observer.yield(()) }
        historySignalTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            await self?.flushHistoryChanges()
        }
    }

    /// Ends one throttle interval, delivering any changes accumulated during it.
    private func flushHistoryChanges() {
        historySignalTask = nil
        guard historySignalPending else { return }
        historySignalPending = false
        notifyHistoryChanged()
    }

    /// Starts the daemon's sole store pump once, from initialization.
    func watchHistory() {
        guard !isStopping else { return }
        let changes = store.historyChanges
        historyWatch = Task { [weak self] in
            for await _ in changes {
                guard !Task.isCancelled else { return }
                await self?.notifyHistoryChanged()
            }
        }
    }

    /// Fires when the history changed — captured here, learned from a
    /// peer, or submitted by a client. Changes within each 250 ms throttle interval
    /// are coalesced, with a trailing signal for changes after the first.
    ///
    /// Carries nothing. A client that cares reads the history afterwards; a
    /// signal carrying the new item would put every clipboard entry on the
    /// session bus for subscribers that only wanted to redraw a menu, and the
    /// bus is not the place for a 30 MB image.
    ///
    /// Each caller gets its own stream and every stream sees every coalesced change, for
    /// the reason `PeerDiscovery.startBrowsing()` documents at length: one
    /// shared stream has one buffer and delivers each element to exactly one
    /// consumer, so two subscribers would split the changes between them and
    /// each miss half.
    /// - Returns: An independent stream that ends when the daemon stops.
    public func historyChanges() -> AsyncStream<Void> {
        guard !isStopping else { return AsyncStream { $0.finish() } }
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let id = UUID()
        historyObservers[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeHistoryObserver(id) }
        }
        return stream
    }

    /// Removes a completed client subscription.
    /// - Parameter id: The subscription identity.
    func removeHistoryObserver(_ id: UUID) {
        historyObservers[id] = nil
    }
}
