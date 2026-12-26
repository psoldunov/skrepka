import Foundation
import Testing

@testable import SkrepkaSync

/// What ``Deadline/run(_:expiry:operation:)`` reports for each way the race
/// between the work, the clock and the caller can end.
@Suite("Deadline")
struct DeadlineTests {
    private enum Failure: Error {
        case expired
        case stoppedAnswering
    }

    @Test("work that finishes in time is returned, and its error is thrown as it is")
    func reportsTheWork() async throws {
        #expect(try await Deadline.run(.seconds(30), expiry: Failure.expired) { 7 } == 7)
        await #expect(throws: Failure.stoppedAnswering) {
            try await Deadline.run(.seconds(30), expiry: Failure.expired) { throw Failure.stoppedAnswering }
        }
    }

    @Test("a passed deadline is reported over the error its own cancellation causes")
    func reportsTheExpiry() async {
        await #expect(throws: Failure.expired) {
            try await Deadline.run(.milliseconds(1), expiry: Failure.expired) {
                try await Task.sleep(for: .seconds(30))
            }
        }
    }

    @Test("a cancelled caller gets a cancellation, not the expiry")
    func reportsTheCallersCancellation() async {
        let caller = Task {
            try await Deadline.run(.seconds(30), expiry: Failure.expired) {
                try await Task.sleep(for: .seconds(30))
            }
        }
        caller.cancel()
        await #expect(throws: CancellationError.self) { try await caller.value }
    }
}
