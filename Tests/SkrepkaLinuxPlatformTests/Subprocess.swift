import CWaylandClient
import Foundation

#if canImport(Glibc)
    import Glibc
#endif

/// `posix_spawn` and `waitpid`, directly.
///
/// Not `Foundation.Process`, and the reason is a measurement rather than
/// taste. Driving the headless compositor through `Process` hung the whole test
/// binary: the main thread sat in `rt_sigsuspend` — which is how
/// swift-corelibs-foundation implements `waitUntilExit()`, waiting for a
/// `SIGCHLD` that never arrived — while the child it was waiting on was still
/// running ten minutes later. The same work through the probe binary, outside
/// the test harness, completed in under a second.
///
/// Rather than work out which of the several things in this process changes
/// signal handling — the Swift concurrency runtime, libdispatch, or the
/// backends' own `signal(SIGPIPE, SIG_IGN)` — the child handling is done with
/// the two calls whose behaviour is not in question. `waitpid` with `WNOHANG`
/// in a bounded loop cannot hang, whatever else the process is doing to
/// signals.
///
/// A class because the kernel reports a child's exit once: whoever holds the
/// child has to see that it was reported.
final class Subprocess {
    let pid: pid_t
    /// The exit status `waitpid` reported. From then on ``pid`` may belong to
    /// another process.
    private var reaped: Int32?

    /// Takes on a child that has been spawned.
    ///
    /// - Parameter pid: The child's process ID.
    private init(pid: pid_t) {
        self.pid = pid
    }

    enum Failure: Error {
        case notExecutable(String)
        case spawnFailed(String, errno: Int32)
    }

    /// Spawns a child, with each stream either discarded or piped.
    ///
    /// The child's pipe ends are always closed here. The parent's are too until
    /// the return hands them over: a failed spawn would otherwise leak a pair of
    /// descriptors nobody holds, which repeated failures turn into the
    /// file-descriptor limit.
    ///
    /// - Parameters:
    ///   - executable: The absolute path to run.
    ///   - arguments: Its arguments, without the executable's own name.
    ///   - environment: Its whole environment.
    ///   - stdin: What its standard input is.
    ///   - stdout: What its standard output is.
    ///   - stderrPath: The file its standard error goes to. Clipboard-tool
    ///     chatter is noise, hence the default; a long-lived child wants a real
    ///     file, since a compositor's own complaint is the only thing that says
    ///     why it failed to come up.
    /// - Returns: the child, plus the parent's end of whichever pipes were
    ///   asked for. The caller closes those. A throw closes them instead, so a
    ///   failed spawn leaves the caller nothing to clean up.
    /// - Throws: ``Failure`` when the path is not executable or the spawn fails.
    static func spawn(
        _ executable: String,
        arguments: [String],
        environment: [String: String],
        stdin: Redirect = .discard,
        stdout: Redirect = .discard,
        stderrPath: String = "/dev/null"
    ) throws -> (process: Subprocess, stdin: Int32?, stdout: Int32?) {
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw Failure.notExecutable(executable)
        }

        var actions = posix_spawn_file_actions_t()
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }

        let streams = try openStreams(
            &actions, stdin: stdin, stdout: stdout, executable: executable
        )
        var handedOff = false
        defer {
            for descriptor in streams.childEnds { close(descriptor) }
            if !handedOff {
                for descriptor in [streams.stdin, streams.stdout].compactMap({ $0 }) {
                    close(descriptor)
                }
            }
        }

        posix_spawn_file_actions_addopen(
            &actions, 2, stderrPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644
        )

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer {
            for pointer in argv + envp { free(pointer) }
        }

        var attributes = posix_spawnattr_t()
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        unblockSignals(&attributes)

        var pid: pid_t = 0
        let result = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        guard result == 0 else { throw Failure.spawnFailed(executable, errno: result) }
        handedOff = true
        return (Subprocess(pid: pid), streams.stdin, streams.stdout)
    }

    /// Starts the child with no signal blocked.
    ///
    /// A child inherits the spawning thread's signal mask, and the threads Swift
    /// runs tests on block SIGTERM. Without this, ``terminate()`` waits its full
    /// three seconds before SIGKILL and holds one of those threads throughout,
    /// which on a four-core machine leaves too few for the tests that wait on a
    /// clock.
    ///
    /// - Parameter attributes: The initialised spawn attributes to set it on.
    private static func unblockSignals(_ attributes: inout posix_spawnattr_t) {
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        posix_spawnattr_setsigmask(&attributes, &unblocked)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGMASK))
    }

    /// Wires whichever streams were asked to be piped, sending the rest to
    /// `/dev/null`, and records the file actions for both.
    ///
    /// - Returns: the parent's end of each pipe that was made, plus the child's
    ///   ends, which the parent closes once the spawn has been asked for.
    private static func openStreams(
        _ actions: inout posix_spawn_file_actions_t,
        stdin: Redirect,
        stdout: Redirect,
        executable: String
    ) throws -> (stdin: Int32?, stdout: Int32?, childEnds: [Int32]) {
        var parentStdin: Int32?
        var parentStdout: Int32?
        var childEnds: [Int32] = []
        do {
            if stdin == .pipe {
                let ends = try makePipe(&actions, childEnd: 0, executable: executable)
                parentStdin = ends.parent
                childEnds.append(ends.child)
            } else {
                posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
            }
            if stdout == .pipe {
                let ends = try makePipe(&actions, childEnd: 1, executable: executable)
                parentStdout = ends.parent
                childEnds.append(ends.child)
            } else {
                posix_spawn_file_actions_addopen(&actions, 1, "/dev/null", O_WRONLY, 0)
            }
        } catch {
            // Only the second pipe can fail with the first one already made,
            // and nothing has been spawned that could have inherited it, so
            // both of its ends are still this function's to close.
            for descriptor in childEnds + [parentStdin, parentStdout].compactMap({ $0 }) {
                close(descriptor)
            }
            throw error
        }
        return (parentStdin, parentStdout, childEnds)
    }

    enum Redirect: Equatable {
        case discard
        case pipe
    }

    /// A pipe with one end wired to the child's `childEnd` descriptor.
    ///
    /// Both original ends close atomically on exec. The spawn dup2 action keeps
    /// the child's standard stream open, including when source equals target.
    ///
    /// - Parameters:
    ///   - actions: The spawn actions receiving the stream duplication.
    ///   - childEnd: The child's standard stream descriptor.
    ///   - executable: The executable named in a pipe creation failure.
    /// - Returns: The parent's stream end and the original child end to close after spawning.
    private static func makePipe(
        _ actions: inout posix_spawn_file_actions_t,
        childEnd: Int32,
        executable: String
    ) throws -> (parent: Int32, child: Int32) {
        var ends: [Int32] = [-1, -1]
        guard pipe2(&ends, O_CLOEXEC) == 0 else { throw Failure.spawnFailed(executable, errno: errno) }
        let isInput = childEnd == 0
        let forChild = isInput ? ends[0] : ends[1]
        let forParent = isInput ? ends[1] : ends[0]
        posix_spawn_file_actions_adddup2(&actions, forChild, childEnd)
        return (parent: forParent, child: forChild)
    }

    /// Reaps the child if it has exited.
    ///
    /// `WIFEXITED` and `WEXITSTATUS` are function-like macros, which Swift does
    /// not import; both are one mask and one shift on the raw status word.
    ///
    /// - Returns: The exit status, -1 for a child a signal ended, or nil while
    ///   the child is still running.
    func status() -> Int32? {
        if let reaped { return reaped }
        var status: Int32 = 0
        guard waitpid(pid, &status, WNOHANG) == pid else { return nil }
        reaped = (status & 0x7F) == 0 ? (status >> 8) & 0xFF : -1
        return reaped
    }

    /// Waits for the child to exit, to a deadline.
    ///
    /// Returns nil on timeout rather than blocking forever, which is the whole
    /// point of not using `waitUntilExit()`.
    @discardableResult
    func wait(timeout: Duration = .seconds(10)) -> Int32? {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if let status = status() { return status }
            usleep(5_000)
        }
        return status()
    }

    /// SIGTERM, then SIGKILL if it is ignored, then reap. Does nothing to a child
    /// that has already exited.
    func terminate() {
        guard status() == nil else { return }
        kill(pid, SIGTERM)
        if wait(timeout: .seconds(3)) == nil {
            kill(pid, SIGKILL)
            wait(timeout: .seconds(3))
        }
    }
}
