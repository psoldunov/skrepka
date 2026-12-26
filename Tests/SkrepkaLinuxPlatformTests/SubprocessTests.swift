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
}
