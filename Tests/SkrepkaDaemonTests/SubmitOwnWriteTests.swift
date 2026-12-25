import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaLinuxPlatform

@Suite("GNOME submissions preserve own-write origin", .temporaryFolders)
struct SubmitOwnWriteTests {
    @Test("a late own-write submission leaves a preparing pick current")
    func ownWritePreservesPick() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let snapshot = LinuxSubmission.snapshot(
            representations: ["text/plain;charset=utf-8": Data("picked".utf8)],
            sourceApplication: nil,
            isConcealed: false)
        await daemon.useSubmissionRead(.ownWrite(snapshot))
        let preparingPick = await daemon.latestPick

        let answer = await daemon.submit(
            SubmitRequest(representations: [
                "text/plain;charset=utf-8": Data("picked".utf8).base64EncodedString()
            ]))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick)
    }

    @Test("a real same-content copy after intervening content still outdates a pick")
    func realCopyOutdatesPick() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let snapshot = LinuxSubmission.snapshot(
            representations: ["text/plain;charset=utf-8": Data("picked".utf8)],
            sourceApplication: nil,
            isConcealed: false)
        await daemon.useSubmissionRead(.ownWrite(snapshot))
        _ = await daemon.submit(
            SubmitRequest(representations: [
                "text/plain;charset=utf-8": Data("picked".utf8).base64EncodedString()
            ]))
        _ = await daemon.submit(
            SubmitRequest(representations: [
                "text/plain;charset=utf-8": Data("intervening".utf8).base64EncodedString()
            ]))
        let preparingPick = await daemon.latestPick

        let answer = await daemon.submit(
            SubmitRequest(representations: [
                "text/plain;charset=utf-8": Data("picked".utf8).base64EncodedString()
            ]))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick + 1)
    }
}

extension Daemon {
    /// Installs a clipboard returning `read` so submissions can check its origin.
    fileprivate func useSubmissionRead(_ read: PasteboardRead) {
        clipboard = ClipboardBackend.Running(
            session: SubmissionClipboard(read: read), report: SessionProbe().run(environment: [:]))
    }
}

private actor SubmissionClipboard: ClipboardSession {
    let read: PasteboardRead

    /// Creates a clipboard with the supplied read result.
    init(read: PasteboardRead) { self.read = read }
    /// Starts this in-memory clipboard.
    func start() {}
    /// Stops this in-memory clipboard.
    func stop() {}
    /// Returns the fixed selection generation.
    func changeCount() -> Int { 1 }
    /// Returns nil because this clipboard does not push notifications.
    func changeNotifications() -> AsyncStream<Void>? { nil }
    /// Returns the configured result, ignoring the supplied source identity.
    func read(sourceBundleID _: String?) -> PasteboardRead { read }
    /// Accepts but does not publish the supplied selection or write style.
    func setSelection(_ payload: [String: Data]?, as write: SelectionWrite) {}
}
