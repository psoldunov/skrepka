import AppKit
import SkrepkaCore
import Synchronization

/// Records workspace activations until the clipboard watcher takes its next sample.
final class WorkspaceAppActivations {
    private nonisolated final class ActivationBuffer: Sendable {
        let bundleIDs = Mutex<Set<String>>([])
    }

    private let workspace = NSWorkspace.shared
    private let activated = ActivationBuffer()
    private let observer: any NSObjectProtocol

    /// Registers on the workspace notification center for the lifetime of this provider.
    ///
    /// The callback runs synchronously on the posting thread. The lock lets it
    /// record the activation before returning without an actor hop.
    init() {
        let activated = self.activated
        observer = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: nil
        ) { notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                let bundleID = app.bundleIdentifier
            else { return }
            activated.bundleIDs.withLock { $0 = $0.union([bundleID]) }
        }
    }

    /// Unregisters the workspace observer.
    isolated deinit {
        workspace.notificationCenter.removeObserver(observer)
    }

    /// Returns the frontmost app and drains the activation buffer.
    func observe() -> ClipboardWatcher.SourceObservation {
        let frontmost = workspace.frontmostApplication?.bundleIdentifier
        let interval = activated.bundleIDs.withLock {
            let interval = $0
            $0 = []
            return interval
        }
        return (frontmost, interval)
    }
}
