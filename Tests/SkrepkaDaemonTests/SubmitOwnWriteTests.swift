import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaLinuxPlatform

@Suite("GNOME submissions preserve own-write origin", .temporaryFolders)
struct SubmitOwnWriteTests {
    /// A watcher's own-copy hash identifies late submissions without reading the clipboard.
    /// - Parameter payloads: The MIME representations of the daemon's own selection.
    @Test(
        "a late own-write submission leaves a preparing pick current",
        arguments: [
            ["text/plain;charset=utf-8": Data("picked".utf8)],
            ["text/html": Data("<b>picked</b>".utf8), "text/plain;charset=utf-8": Data("picked".utf8)],
            ["text/rtf": Data("{\\rtf1 picked}".utf8), "text/plain;charset=utf-8": Data("picked".utf8)],
            [
                "text/uri-list": Data(
                    "file:///nonexistent/first.txt\r\nfile:///nonexistent/second.txt\r\n".utf8)
            ],
        ])
    func ownWritePreservesPick(_ payloads: [String: Data]) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let watched = LinuxSnapshotBuilder.snapshot(
            offeredTargets: Array(payloads.keys),
            payloads: payloads,
            concealedHintSecret: false)
        let ownCopy = try #require(CaptureRules().decide(watched).item)
        #expect(ownCopy.fileURLs.count == (payloads["text/uri-list"] == nil ? 0 : 2))
        let submitted = LinuxSubmission.snapshot(
            representations: payloads,
            sourceApplication: "org.gnome.TextEditor",
            isConcealed: false)
        #expect(CaptureRules().decide(submitted).item?.contentHash == ownCopy.contentHash)
        _ = await daemon.noteOwnCopy(ownCopy.contentHash)
        let preparingPick = await daemon.latestPick

        let answer = await daemon.submit(
            SubmitRequest(representations: payloads.mapValues { $0.base64EncodedString() }))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick)
    }

    /// An intervening real copy or refusal clears the last own-write identity.
    /// - Parameter refused: Whether the intervening clipboard content was refused.
    @Test(
        "a real same-content copy after intervening content still outdates a pick",
        arguments: [false, true])
    func realCopyOutdatesPick(refused: Bool) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let payloads = ["text/plain;charset=utf-8": Data("picked".utf8)]
        let snapshot = LinuxSubmission.snapshot(
            representations: payloads,
            sourceApplication: nil,
            isConcealed: false)
        let ownCopy = try #require(CaptureRules().decide(snapshot).item)
        _ = await daemon.noteOwnCopy(ownCopy.contentHash)
        if refused {
            await daemon.noteRefusedCopy()
        } else {
            _ = await daemon.submit(
                SubmitRequest(representations: [
                    "text/plain;charset=utf-8": Data("intervening".utf8).base64EncodedString()
                ]))
        }
        let preparingPick = await daemon.latestPick

        let answer = await daemon.submit(
            SubmitRequest(representations: payloads.mapValues { $0.base64EncodedString() }))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick + 1)
    }
}
