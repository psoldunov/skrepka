import Foundation
import SkrepkaCore

extension Daemon {
    /// Emits the first invalidation immediately, then at most four per second with a trailing signal.
    func notifyHistoryChanged() {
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

    /// Subscribes once, before capture starts or the first client begins listening.
    func watchHistory() async {
        guard !isStopping, historyWatch == nil else { return }
        let changes = await store.historyChanges()
        guard !isStopping, historyWatch == nil else { return }
        historyWatch = Task { [weak self] in
            for await _ in changes {
                guard !Task.isCancelled else { return }
                await self?.notifyHistoryChanged()
            }
        }
    }

    /// Subscribes to coalesced history invalidations, without exposing clipboard contents.
    /// - Returns: An independent stream that ends when the daemon stops.
    public func historyChanges() async -> AsyncStream<Void> {
        await watchHistory()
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
