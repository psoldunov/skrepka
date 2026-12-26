import Foundation
import Synchronization
import Testing

/// Gives each test case a folder of its own, and removes it with everything in
/// it once the case ends, whether it passed, failed or threw.
///
/// A suite or test that asks ``path(_:)`` for somewhere to write carries
/// `.temporaryFolders`. The folder lasts as long as the test body, so nothing a
/// test holds can outlive it by accident.
public struct TemporaryFolders: SuiteTrait, TestTrait, TestScoping {
    @TaskLocal private static var root: URL?
    @TaskLocal private static var cleanup: Cleanup?

    public let isRecursive = true

    /// Runs one test case with its folder in place.
    ///
    /// - Parameters:
    ///   - test: The test being run.
    ///   - testCase: The case being run.
    ///   - function: The body of the case.
    /// - Throws: What the body throws, or the error that kept the folder from
    ///   being created. Cleanup failures are recorded as test issues.
    /// - Note: The short folder name leaves room for Unix socket paths.
    public func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        let root = FileManager.default.temporaryDirectory
            .appending(path: "skrepka-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer {
            do {
                try FileManager.default.removeItem(at: root)
            } catch {
                Issue.record(error, "The test's temporary folder was left behind")
            }
        }
        let cleanup = Cleanup()
        try await Self.$root.withValue(root) {
            try await Self.$cleanup.withValue(cleanup) {
                do {
                    try await function()
                } catch {
                    await Task { await cleanup.run() }.value
                    throw error
                }
                await Task { await cleanup.run() }.value
            }
        }
    }

    /// Registers work to await before the running test's files are removed.
    /// - Parameter action: Teardown, run in reverse registration order even if the body throws.
    public static func atEnd(_ action: @escaping @Sendable () async throws -> Void) {
        guard let cleanup else {
            Issue.record("Async cleanup needs the .temporaryFolders trait")
            return
        }
        cleanup.actions.withLock { $0.append(action) }
    }

    /// Holds this case's teardown actions across synchronous fixture construction.
    private final class Cleanup: Sendable {
        let actions = Mutex<[@Sendable () async throws -> Void]>([])

        /// Awaits registered teardown and reports each failure without skipping remaining actions.
        func run() async {
            let pending = actions.withLock { held in
                let pending = held
                held = []
                return pending
            }
            for action in pending.reversed() {
                do {
                    try await action()
                } catch {
                    Issue.record(error, "The test's async cleanup failed")
                }
            }
        }
    }

    /// A path nothing occupies yet, inside the running test's folder.
    ///
    /// - Parameter name: What the path is for, which ends its last component.
    /// - Returns: The path. Nothing is created at it.
    public static func path(_ name: String) -> URL {
        if root == nil {
            Issue.record("A test that writes files needs the .temporaryFolders trait")
        }
        return (root ?? FileManager.default.temporaryDirectory)
            .appending(path: "\(UUID().uuidString.prefix(8))-\(name)")
    }
}

extension Trait where Self == TemporaryFolders {
    /// One folder per test case, removed when the case ends.
    public static var temporaryFolders: Self { Self() }
}
