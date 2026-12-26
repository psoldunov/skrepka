import Foundation
import SkrepkaCore

/// A ``SkrepkaCore/ClipboardSource`` over either Wayland data-control protocol.
///
/// One reader serves both protocols; ``DataControlProtocolBinding`` says why.
///
/// ## Event driven, so nothing polls
///
/// ``changeNotifications()`` returns a stream, so `ClipboardWatcher` runs no
/// timer at all. That is the whole reason `ClipboardSource` carries both
/// shapes: macOS has no clipboard notification and is stuck at a 200 ms tick,
/// and Wayland has had one all along.
///
/// The thread, the wakeup pipe and the baseline wait are
/// ``LinuxSessionRunner``'s, shared with ``XFixesReader`` for the same reason
/// the two protocol bindings share this class.
public actor DataControlReader: ClipboardSource {
    private let kind: LinuxClipboardBackendKind
    private let displayName: String?
    private let runner = LinuxSessionRunner()

    /// - Parameter displayName: which compositor to connect to, or nil to let
    ///   libwayland read `WAYLAND_DISPLAY`. An absolute socket path is used
    ///   as-is and needs no `XDG_RUNTIME_DIR`.
    public init(_ kind: LinuxClipboardBackendKind, displayName: String? = nil) {
        self.kind = kind
        self.displayName = displayName
    }

    /// Connects, and returns once the clipboard's current contents have been
    /// read.
    public func start() async throws {
        // Copied out so the thread body captures these and nothing else of the
        // actor's; the session itself is built inside and never leaves.
        let kind = self.kind
        let displayName = self.displayName
        try await runner.start(threadNamed: "dev.soldunov.skrepka.wayland-clipboard") { context in
            let binding: any DataControlProtocolBinding =
                kind == .extDataControl ? ExtDataControlBinding() : WlrDataControlBinding()
            DataControlSession(
                binding: binding,
                state: context.state,
                notify: context.notify,
                displayName: displayName
            )
            .run(commands: context.commands, wakeup: context.wakeup)
        }
    }

    /// Stops the session and waits for its thread to unwind.
    public func stop() async {
        await runner.stop()
    }

    /// Puts a payload on the clipboard, keyed by MIME target, or clears it.
    ///
    /// Skrepka keeps serving it until another client takes the selection —
    /// which is what a Wayland data source is: not a write, but an offer that
    /// stays live. Returns as soon as the request is queued; the loop performs
    /// it on its next pass — which is why `write` travels with the payload
    /// rather than being left to a pause around this call: the compositor's
    /// echo arrives after this has returned.
    public func setSelection(_ payload: [String: Data]?, as write: SelectionWrite) {
        runner.setSelection(payload, as: write)
    }

    /// Detection date of the latest foreign nonempty selection, nil before one.
    ///
    /// Reads the runner's mutex directly without suspending the daemon's actor.
    /// Completed reads, own writes and clears leave this date unchanged.
    public nonisolated var lastForeignCopyAt: Date? { runner.lastForeignCopyAt }

    // MARK: - ClipboardSource

    public func changeCount() -> Int { runner.state.contents.changeCount }

    /// - Parameter sourceBundleID: ignored. Design §8: there is no Linux
    ///   analogue of a bundle identifier, and filling it with a process name
    ///   would put something in the field that no surface reading it means.
    public func read(sourceBundleID: String?) -> PasteboardRead { runner.state.contents.read }

    public func changeNotifications() -> AsyncStream<Void>? { runner.notifications }
}
