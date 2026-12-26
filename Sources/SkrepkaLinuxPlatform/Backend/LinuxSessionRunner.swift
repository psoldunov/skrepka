import Foundation
import Synchronization

/// What a backend's own thread is asked to do.
enum LinuxSessionCommand: Sendable {
    case stop
    /// Take ownership of the selection and serve these bytes, keyed by MIME
    /// target on Wayland and by target name on X11. `nil` gives it up.
    case setSelection([String: Data]?, as: SelectionWrite)
}

/// How long a reader waits for its session, in one place.
enum LinuxSessionTiming {
    /// How long ``LinuxSessionRunner/start(threadNamed:body:)`` waits for the
    /// session to connect and read the clipboard's current contents.
    ///
    /// Generous, because it covers a compositor or server round trip plus a
    /// first capture that may be a large image, and because the alternative to
    /// waiting is worse: `ClipboardWatcher` baselines on the first change count
    /// it reads, so starting it before the session has one turns whatever was
    /// already on the clipboard into a fresh capture.
    static let startupTimeout: Duration = .seconds(3)

    /// How often the actor looks at the state the loop thread writes.
    ///
    /// A poll rather than a continuation resumed from the loop thread: the
    /// state is already behind a `Mutex` that the loop writes under, and adding
    /// a continuation to it would mean a second thing to get right on the exit
    /// path — a session that fails between the check and the wait would leave
    /// the caller suspended forever. Ten milliseconds of latency, once per
    /// launch, buys an exit path with no way to hang.
    static let pollInterval: Duration = .milliseconds(10)
}

/// Why a session did not start.
public enum LinuxSessionStartError: Error, Equatable {
    /// The process could not allocate the wakeup pipe.
    case outOfFileDescriptors
    /// The session ran and stopped, with the reason it gave.
    case sessionFailed(String)
    /// Nothing had gone wrong within ``LinuxSessionTiming/startupTimeout``, and
    /// nothing had finished either.
    case timedOut
}

/// The lifecycle both Linux clipboard readers run.
///
/// Actors cannot inherit, so the part ``DataControlReader`` and
/// ``XFixesReader`` share is a type each holds rather than a base class.
///
/// `Sendable` by the same means `LinuxClipboardState` and `CommandQueue` use: a
/// `Mutex` over a small value, so the actor holding this needs no isolation
/// ceremony to call it. Nothing here stores the `Thread` itself — it was only
/// ever read as a flag, and a `Bool` is both honest about that and the reason
/// this type can be `Sendable` at all.
final class LinuxSessionRunner: Sendable {
    /// Everything the loop thread needs, handed over as one value so the thread
    /// body captures nothing belonging to the actor.
    struct SessionContext: Sendable {
        let state: LinuxClipboardState
        let commands: CommandQueue<LinuxSessionCommand>
        let wakeup: WakePipe
        let notify: AsyncStream<Void>.Continuation
    }

    private struct Storage: Sendable {
        var wakeup: WakePipe?
        var notifications: AsyncStream<Void>?
        var isThreadLive = false
    }

    let state = LinuxClipboardState()
    let commands = CommandQueue<LinuxSessionCommand>()
    private let storage = Mutex(Storage())

    var isRunning: Bool { storage.withLock { $0.isThreadLive } }
    var notifications: AsyncStream<Void>? { storage.withLock { $0.notifications } }
    var failure: String? { state.contents.failure }

    /// Returns the latest foreign-copy detection date under the backend state mutex.
    var lastForeignCopyAt: Date? { state.contents.lastForeignCopyAt }

    /// Starts the session on its own thread and returns once it has read the
    /// clipboard once.
    ///
    /// Explicit rather than lazy because `ClipboardSource` has no lifecycle and
    /// the session owns a thread: something has to say when it starts and when
    /// it stops, and hiding that inside the first `changeCount()` would make
    /// every caller pay a three-second timeout for a mistake in configuration.
    ///
    /// A call that loses the race to another one closes the pipe it allocated
    /// and returns. The thread slot is claimed before the thread starts, so
    /// every way out of the baseline wait gives it back through ``stop()``:
    /// otherwise a timeout, a cancellation or a failed connect would leave the
    /// next `start` returning early, with the pipe and stream retained.
    ///
    /// - Parameters:
    ///   - name: The thread's name.
    ///   - body: Builds the session and runs its loop. Called on the new
    ///     thread, and given everything it needs, so it captures nothing the
    ///     actor owns, which lets a non-`Sendable` session hold a
    ///     `wl_display` or an Xlib `Display` without an unchecked conformance.
    /// - Throws: ``LinuxSessionStartError``, or `CancellationError`.
    func start(
        threadNamed name: String,
        body: @escaping @Sendable (SessionContext) -> Void
    ) async throws {
        guard !isRunning else { return }
        guard let wakeup = WakePipe() else { throw LinuxSessionStartError.outOfFileDescriptors }

        let (stream, continuation) = AsyncStream<Void>.makeStream()
        guard claimThread(wakeup: wakeup, notifications: stream) else {
            wakeup.close()
            return
        }

        let context = SessionContext(
            state: state, commands: commands, wakeup: wakeup, notify: continuation
        )
        let thread = Thread { body(context) }
        thread.name = name
        thread.start()

        do {
            try await waitForBaseline()
        } catch {
            await stop()
            throw error
        }
    }

    /// Stops the session, waits for its thread to unwind, and gives back
    /// everything ``start(threadNamed:body:)`` took.
    ///
    /// Waits rather than signals and returns: the thread owns a display
    /// connection and a handful of pipes, and a caller that started a second
    /// reader while the first was still tearing down would have two clients
    /// bound to one seat's selection.
    ///
    /// The wait runs inside an unstructured `Task` so that cancellation cannot
    /// skip it. `Task {}` inherits actor context and priority but not
    /// cancellation, and the failure path of `start` is reached *by*
    /// cancellation: cutting the wait short would close the wakeup pipe under
    /// a loop still blocked in `poll` on it. Waiting is bounded by
    /// ``LinuxSessionTiming/startupTimeout``, so a wedged loop cannot hold the
    /// caller indefinitely.
    func stop() async {
        guard let wakeup = storage.withLock({ $0.isThreadLive ? $0.wakeup : nil }) else { return }
        commands.append(.stop)
        wakeup.signal()
        await Task { await self.waitUntilStopped() }.value
        storage.withLock {
            $0.wakeup?.close()
            $0.wakeup = nil
            $0.notifications = nil
            $0.isThreadLive = false
        }
    }

    /// Queues a selection change and wakes the loop to perform it.
    func setSelection(_ payload: [String: Data]?, as write: SelectionWrite) {
        commands.append(.setSelection(payload, as: write))
        storage.withLock { $0.wakeup }?.signal()
    }

    /// Takes the single thread slot, or reports that it was already taken.
    ///
    /// One `withLock` rather than a check and a later write, so two `start()`
    /// calls cannot both believe they are the first.
    private func claimThread(wakeup: WakePipe, notifications: AsyncStream<Void>) -> Bool {
        storage.withLock {
            guard !$0.isThreadLive else { return false }
            $0.isThreadLive = true
            $0.wakeup = wakeup
            $0.notifications = notifications
            return true
        }
    }

    /// Polls the shared state until the session has read the clipboard once.
    ///
    /// `try await` rather than `try?`: a cancelled `Task.sleep` throws
    /// immediately, so discarding the error would turn this deadline loop into
    /// a busy spin for the remainder of the timeout — at exactly the moment the
    /// caller has said it no longer wants the answer. Cancellation propagates
    /// out of `start()` instead.
    private func waitForBaseline() async throws {
        let deadline = ContinuousClock.now.advanced(by: LinuxSessionTiming.startupTimeout)
        while ContinuousClock.now < deadline {
            let contents = state.contents
            if contents.hasBaseline { return }
            if let failure = contents.failure { throw LinuxSessionStartError.sessionFailed(failure) }
            try await Task.sleep(for: LinuxSessionTiming.pollInterval)
        }
        if let failure = state.contents.failure {
            throw LinuxSessionStartError.sessionFailed(failure)
        }
        throw LinuxSessionStartError.timedOut
    }

    /// Waits for the loop to report that it has unwound, or gives up.
    ///
    /// Called only from ``stop()``, which runs it inside an unstructured
    /// `Task` precisely so the caller's cancellation cannot reach it — the pipe
    /// must not be closed while the loop is still polling it. The `catch` is
    /// therefore a backstop rather than a live path: `Task.sleep` throws only on
    /// cancellation, and breaking is still the right answer if some future
    /// caller does reach here cancelled, because a half-finished teardown is
    /// worse than a slightly early one.
    ///
    /// Giving up on the deadline is deliberate too: a loop wedged in `poll` is
    /// not made better by blocking its caller forever.
    private func waitUntilStopped() async {
        let deadline = ContinuousClock.now.advanced(by: LinuxSessionTiming.startupTimeout)
        while state.contents.isRunning, ContinuousClock.now < deadline {
            do {
                try await Task.sleep(for: LinuxSessionTiming.pollInterval)
            } catch {
                break
            }
        }
    }
}
