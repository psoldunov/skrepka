import Foundation
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// A copy made on GNOME ends a pending push whether or not it is recorded.
///
/// The Shell extension's submissions are the only copies a GNOME daemon hears
/// of, so one it refuses is still the newest thing on the clipboard.
@Suite("A submitted copy wins over a push still waiting to be written", .temporaryFolders)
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
        await daemon.session.awaitBytes(pushed)

        _ = await daemon.submit(request)

        #expect(await daemon.session.claim(pushed) == false)
    }

    @Test("a copy too large to decode ends it too")
    func oversizedSubmissionEndsPendingPush() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let pushed = String(repeating: "a", count: 64)
        await daemon.session.awaitBytes(pushed)

        let payload = String(repeating: "A", count: SubmitRequest.encodedSizeLimit + 4)
        _ = await daemon.submit(SubmitRequest(representations: [SubmitLimitTests.plainText: payload]))

        #expect(await daemon.session.claim(pushed) == false)
    }

    @Test("a concealed copy is refused as concealed, though its content never came")
    func concealedCopyNamesItsReason() async throws {
        let answer = try await SubmitLimitTests.daemon().submit(
            SubmitRequest(representations: [:], isConcealed: true))

        #expect(answer.ok == false)
        #expect(answer.detail.contains("concealed"))
    }
}

extension SyncSession {
    /// Puts a push in the state it waits for the clipboard in.
    fileprivate func awaitBytes(_ contentHash: String) {
        gate.noteAwaitingBytes(contentHash)
    }

    /// Whether the gate would still let a waiting push onto the clipboard.
    fileprivate func claim(_ contentHash: String) -> Bool {
        gate.claimFetched(contentHash, at: Date())
    }
}
