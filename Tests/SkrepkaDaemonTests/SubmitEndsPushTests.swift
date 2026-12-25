import Foundation
import SkrepkaIPC
import SkrepkaSync
import Testing

@testable import SkrepkaDaemon

/// A copy made on GNOME ends a pending push whether or not it is recorded.
///
/// The Shell extension's submissions are the only copies a GNOME daemon hears
/// of, so one it refuses is still the newest thing on the clipboard.
@Suite("A submitted copy wins over a push still waiting to be written")
struct SubmitEndsPushTests {
    static let text = [SubmitLimitTests.plainText: Data("hello".utf8).base64EncodedString()]

    @Test(
        "a submission ends the pending push",
        arguments: [
            SubmitRequest(representations: text),
            SubmitRequest(representations: text, isConcealed: true),
            SubmitRequest(representations: [:], isConcealed: true),
            SubmitRequest(representations: [:]),
        ])
    func submissionEndsPendingPush(request: SubmitRequest) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let pushed = String(repeating: "a", count: 64)
        await daemon.awaitBytes(pushed)

        _ = await daemon.submit(request)

        #expect(await daemon.claim(pushed) == false)
    }

    @Test("a copy too large to decode ends it too")
    func oversizedSubmissionEndsPendingPush() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let pushed = String(repeating: "a", count: 64)
        await daemon.awaitBytes(pushed)

        let payload = String(repeating: "A", count: SubmitRequest.encodedSizeLimit + 4)
        _ = await daemon.submit(SubmitRequest(representations: [SubmitLimitTests.plainText: payload]))

        #expect(await daemon.claim(pushed) == false)
    }

    @Test("a concealed copy is refused as concealed, though its content never came")
    func concealedCopyNamesItsReason() async throws {
        let answer = try await SubmitLimitTests.daemon().submit(
            SubmitRequest(representations: [:], isConcealed: true))

        #expect(answer.ok == false)
        #expect(answer.detail.contains("concealed"))
    }
}

extension Daemon {
    /// Whether the gate would still let a waiting push onto the clipboard.
    fileprivate func claim(_ contentHash: String) -> Bool {
        livePushGate.claimFetched(contentHash, at: Date())
    }
}
