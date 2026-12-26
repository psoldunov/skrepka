import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaLinuxPlatform

extension Daemon {
    /// Brings everything up, in the order the pieces depend on each other.
    ///
    /// **The clipboard comes first and sync second, and the order is
    /// load-bearing.** A machine whose compositor offers no data-control
    /// protocol should still sync — a Linux box on a shelf with a paired Mac is
    /// a useful thing — so a clipboard that will not start is reported and
    /// stepped over rather than fatal. The reverse is not true: sync that
    /// cannot start leaves a working local clipboard manager.
    ///
    /// Queued behind any ``stop()`` that came first, so a shutdown cannot
    /// finish in the middle of this and leave what follows running.
    public func start() async throws {
        try await enqueueAnswering { try await $0.performStart() }.value
    }

    /// Starts store observation, clipboard capture and the requested sync services.
    func performStart() async throws {
        guard !isStopping else { return }
        await startFileCache()
        startRetentionSweep()
        await watchHistory()
        try await startClipboard()
        guard isSyncWanted else {
            logger.notice(
                "sync is off; watching the clipboard only",
                metadata: ["reason": .string(isSyncLockedOff ? "--no-sync" : "settings")])
            return
        }
        try await turnSyncOn()
    }

    /// Stops everything and waits for it. Idempotent.
    public func stop() async {
        isStopping = true
        await enqueue { await $0.performStop() }.value
    }

    /// Stops capture, sync and observers and releases the current selection.
    func performStop() async {
        captureTask?.cancel()
        captureTask = nil
        await watcher?.stop()
        watcher = nil
        await intake.stop()
        await clipboard?.session.stop()
        clipboard = nil
        lastSelectionWrite = nil
        await userManager?.close()

        retentionSweepTask?.cancel()
        retentionSweepTask = nil
        historyWatch?.cancel()
        historyWatch = nil
        historySignalTask?.cancel()
        historySignalTask = nil
        historySignalPending = false
        await turnSyncOff()
        await systemBus.stop()

        for observer in historyObservers.values { observer.finish() }
        historyObservers = [:]
    }
}
