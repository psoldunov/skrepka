import Foundation
import Testing

/// Gives each test case a folder of its own, and removes it with everything in
/// it once the case ends, whether it passed, failed or threw.
///
/// A suite or test that asks ``path(_:)`` for somewhere to write carries
/// `.temporaryFolders`. The folder lasts as long as the test body, so nothing a
/// test holds can outlive it by accident.
public struct TemporaryFolders: SuiteTrait, TestTrait, TestScoping {
    @TaskLocal private static var root: URL?

    public let isRecursive = true

    /// Runs one test case with its folder in place.
    ///
    /// - Parameters:
    ///   - test: The test being run.
    ///   - testCase: The case being run.
    ///   - function: The body of the case.
    /// - Throws: What the body throws, or the error that kept the folder from
    ///   being created.
    public func provideScope(
        for test: Test,
        testCase: Test.Case?,
        performing function: @Sendable () async throws -> Void
    ) async throws {
        // Short, because a Unix socket path in here has about 100 bytes in all.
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
        try await Self.$root.withValue(root) { try await function() }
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
