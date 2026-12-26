import Foundation
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// What ``Daemon/submit(_:)`` does with a submission that is too big, and what
/// it says about one that is merely malformed.
///
/// The encoded length is checked before anything is allocated, and the decoded
/// check is the exact bound.
@Suite("Submissions are bounded before they are decoded", .temporaryFolders)
struct SubmitLimitTests {
    /// A daemon with sync off, its data in the test's folder.
    ///
    /// - Parameters:
    ///   - environment: The environment the daemon reads.
    ///   - userManager: Where it asks for a display, if anywhere.
    /// - Returns: The daemon, not started.
    /// - Throws: What `Daemon.init` throws.
    static func daemon(
        environment: [String: String] = [:], userManager: UserManagerSource? = nil
    ) throws -> Daemon {
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = TemporaryFolders.path("submit")
        let daemon = try Daemon(options: options, environment: environment, userManager: userManager)
        TemporaryFolders.atEnd { await daemon.stop() }
        return daemon
    }

    static let plainText = "text/plain;charset=utf-8"

    @Test("an ordinary submission is recorded")
    func anOrdinarySubmissionIsRecorded() async throws {
        let daemon = try Self.daemon()
        let request = SubmitRequest(
            representations: [Self.plainText: Data("hello".utf8).base64EncodedString()]
        )

        let answer = await daemon.submit(request)

        #expect(answer.ok)
        #expect(await daemon.isShellExtensionLive())
    }

    /// The payload here is over the encoded ceiling **and** not valid base64,
    /// which is what makes this an ordering test rather than a size test.
    ///
    /// Check the size first and the answer is about size. Decode first — the
    /// order this had — and the decode fails, so the same submission is
    /// reported as malformed and the allocation the ceiling exists to prevent
    /// has already been attempted. Two different sentences, and only one of
    /// them tells the user what to change.
    @Test("an oversized submission is refused for its size, before it is decoded")
    func anOversizedSubmissionIsRefusedBeforeDecoding() async throws {
        let daemon = try Self.daemon()
        let payload = String(repeating: "!", count: SubmitRequest.encodedSizeLimit + 4)
        let request = SubmitRequest(representations: [Self.plainText: payload])

        let answer = await daemon.submit(request)

        #expect(answer.ok == false)
        #expect(answer.detail.contains("limit"))
        #expect(answer.detail.contains("base64") == false)
    }

    /// And the other failure keeps its own words, because a client that sent
    /// broken base64 has a different bug from one that sent too much.
    @Test("a malformed submission is refused as malformed")
    func aMalformedSubmissionIsRefusedAsMalformed() async throws {
        let daemon = try Self.daemon()
        let request = SubmitRequest(representations: [Self.plainText: "not base64 !!!"])

        let answer = await daemon.submit(request)

        #expect(answer.ok == false)
        #expect(answer.detail.contains("base64"))
    }
}
