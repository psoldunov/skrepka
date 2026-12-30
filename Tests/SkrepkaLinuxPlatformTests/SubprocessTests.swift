import Foundation
import Glibc
import Testing

/// Subprocess stream ownership across unrelated spawns.
struct SubprocessTests {
    /// Closing a child's input delivers EOF while an unrelated child remains alive.
    @Test("an unrelated child does not inherit a piped stdin writer")
    func unrelatedChildDoesNotHoldInputOpen() throws {
        let reader = try Subprocess.spawn(
            "/bin/cat", arguments: [], environment: [:], stdin: .pipe)
        var readerExited = false
        defer { if !readerExited { reader.process.terminate() } }
        let input = try #require(reader.stdin)
        var inputClosed = false
        defer { if !inputClosed { close(input) } }
        let sleeper = try Subprocess.spawn(
            "/bin/sleep", arguments: ["30"], environment: [:])
        defer { sleeper.process.terminate() }

        close(input)
        inputClosed = true
        let status = reader.process.wait(timeout: .seconds(2))
        readerExited = status != nil
        #expect(status == 0)
    }

    /// A child that inherits the test thread's blocked signals sits out SIGTERM
    /// until ``Subprocess/terminate()`` falls back to SIGKILL three seconds later.
    @Test("a child ends on SIGTERM, whatever the spawning thread blocks")
    func terminateDoesNotWaitForTheKill() throws {
        let child = try Subprocess.spawn("/bin/sleep", arguments: ["30"], environment: [:]).process

        let started = ContinuousClock.now
        child.terminate()

        #expect(ContinuousClock.now - started < .seconds(1))
    }

    /// Once `waitpid` has returned a child, its pid may belong to another
    /// process, and waiting for it again never succeeds.
    @Test("a child whose exit was already read keeps its status and is not terminated again")
    func terminatingAReapedChildDoesNothing() throws {
        let child = try Subprocess.spawn("/bin/sh", arguments: ["-c", "exit 3"], environment: [:]).process
        try #require(child.wait() == 3)

        let started = ContinuousClock.now
        child.terminate()

        #expect(ContinuousClock.now - started < .seconds(1))
        #expect(child.status() == 3)
    }
}
