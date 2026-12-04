import Foundation
import Testing

@testable import SkrepkaLinuxPlatform

extension X11BackendTests {
    /// Xlib's default I/O handlers call `exit`, so without Skrepka's own the
    /// whole test process dies here rather than failing one expectation.
    @Test("losing the X server ends the session instead of the process")
    func survivesServerLoss() async throws {
        try await BackendHarness.withX11("lost") { session, reader in
            let stream = try #require(await reader.changeNotifications())
            session.stop()

            let ended = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    for await _ in stream {}
                    return !Task.isCancelled
                }
                group.addTask {
                    try? await Task.sleep(for: .seconds(10))
                    return false
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            #expect(ended)
            #expect(await reader.failure?.contains("X server") == true)
        }
    }
}
