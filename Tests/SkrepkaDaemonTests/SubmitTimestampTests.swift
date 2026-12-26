import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// The date a submitted copy is recorded under.
@Suite("Submit timestamp", .temporaryFolders)
struct SubmitTimestampTests {
    /// Submits one copy from the JSON a client would send and returns the date
    /// it was stored under.
    ///
    /// - Parameter field: Extra JSON members, each followed by a comma.
    /// - Returns: The stored row's creation date.
    private func storedDate(adding field: String) async throws -> Date {
        let daemon = try SubmitLimitTests.daemon()
        let text = Data("stamped".utf8).base64EncodedString()
        let request = try SkrepkaDocumentCoding.decode(
            SubmitRequest.self,
            from: """
                {\(field)"isConcealed":false,"version":6,
                "representations":{"text/plain;charset=utf-8":"\(text)"}}
                """)
        #expect(await daemon.submitAndWaitForHistory(request).ok)
        return try #require(try await daemon.store.summaries().first).createdAt
    }

    @Test("a past timestamp is kept")
    func keepsPast() async throws {
        let seen = (Date().timeIntervalSince1970 - 3600).rounded()
        let stored = try await storedDate(adding: "\"capturedAt\":\(seen),")
        #expect(abs(stored.timeIntervalSince1970 - seen) < 0.001)
    }

    @Test(
        "anything but a sane past time is dated on arrival",
        arguments: [
            "", "\"unknown\":1,", "\"capturedAt\":null,", "\"capturedAt\":\"soon\",",
            "\"capturedAt\":true,", "\"capturedAt\":{},", "\"capturedAt\":0,",
            "\"capturedAt\":-5,", "\"capturedAt\":1e400,", "\"capturedAt\":99999999999,",
        ])
    func fallsBackToArrival(_ field: String) async throws {
        let before = Date()
        let stored = try await storedDate(adding: field)
        #expect(stored >= before.addingTimeInterval(-0.001))
        #expect(stored <= Date().addingTimeInterval(0.001))
    }
}
