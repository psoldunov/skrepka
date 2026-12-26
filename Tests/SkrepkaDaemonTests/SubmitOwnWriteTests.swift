import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaLinuxPlatform

@Suite("GNOME submissions preserve own-write origin", .temporaryFolders)
struct SubmitOwnWriteTests {
    /// The selection's written bytes identify late submissions without reading the clipboard.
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
            concealedHintSecret: false,
            capturedAt: Date())
        let ownCopy = try #require(CaptureRules().decide(watched).item)
        #expect(ownCopy.fileURLs.count == (payloads["text/uri-list"] == nil ? 0 : 2))
        let submitted = LinuxSubmission.snapshot(
            representations: payloads,
            sourceApplication: "org.gnome.TextEditor",
            isConcealed: false,
            capturedAt: Date())
        #expect(CaptureRules().decide(submitted).item?.contentHash == ownCopy.contentHash)
        _ = await daemon.store.capture(ownCopy)
        let clipboard = await daemon.useSubmissionClipboard()
        #expect(await daemon.copy(.position(1)).ok)
        let echoed = await clipboard.payloads.filter { payloads[$0.key] != nil }
        let preparingPick = await daemon.latestPick
        let preparingSubmission = await daemon.lastSubmittedCopyAt

        let answer = await daemon.submit(
            SubmitRequest(representations: echoed.mapValues { $0.base64EncodedString() }))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick)
        #expect(await daemon.lastSubmittedCopyAt == preparingSubmission)
    }

    /// GNOME reads a plain-text handoff using its canonical text name.
    @Test("a plain-text handoff submission does not become a new copy")
    func handoffIsAlreadyRecorded() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let item = ClipItem(
            kind: .richText,
            text: "picked",
            payload: ClipPayload(representations: [
                PasteboardType.string: Data("picked".utf8),
                "public.html": Data("<b>picked</b>".utf8),
            ]))
        _ = await daemon.store.capture(item)
        await daemon.useSubmissionClipboard()
        #expect(await daemon.copy(.position(1), style: .plainText).ok)
        let preparingPick = await daemon.latestPick
        let preparingSubmission = await daemon.lastSubmittedCopyAt

        let answer = await daemon.submit(
            SubmitRequest(representations: [
                "text/plain;charset=utf-8": Data("picked".utf8).base64EncodedString()
            ]))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick)
        #expect(await daemon.lastSubmittedCopyAt == preparingSubmission)
        #expect(try await daemon.store.listing().count == 1)
    }

    /// One own-write notification must not hide a later real copy of the same bytes.
    /// - Parameter plainText: Whether the pick writes a handoff instead of a copy.
    @Test("an own write matches only one submission", arguments: [false, true])
    func ownWriteIsConsumed(plainText: Bool) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let item = ClipItem(
            kind: .richText,
            text: "picked",
            payload: ClipPayload(representations: [
                PasteboardType.string: Data("picked".utf8),
                "public.html": Data("<b>picked</b>".utf8),
            ]))
        _ = await daemon.store.capture(item)
        let clipboard = await daemon.useSubmissionClipboard()
        #expect(await daemon.copy(.position(1), style: plainText ? .plainText : .rich).ok)
        let request = SubmitRequest(
            representations: await clipboard.payloads.mapValues { $0.base64EncodedString() })
        let preparingPick = await daemon.latestPick
        let preparingSubmission = await daemon.lastSubmittedCopyAt
        #expect(await daemon.submit(request).ok)
        #expect(await daemon.latestPick == preparingPick)
        #expect(await daemon.lastSubmittedCopyAt == preparingSubmission)
        #expect(await daemon.submit(request).ok)
        #expect(await daemon.latestPick == preparingPick)
        #expect(await daemon.lastSubmittedCopyAt != preparingSubmission)
    }

    /// GNOME submits only supported canonical targets from a materialised peer file.
    /// - Parameter fallback: Whether GNOME had to read the file-list alias.
    @Test("a pushed file submission does not record local paths as a new clip", arguments: [false, true])
    func receivedFileIsAlreadyRecorded(fallback: Bool) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let clipboard = await daemon.useSubmissionClipboard()
        let sender = SyncDeviceID(certificateDER: Data("peer".utf8))
        let meta = SyncClipMeta(
            contentHash: ForeignFileWriteTests.hash,
            kind: ClipKind.file.rawValue,
            preview: "note.txt",
            createdAt: Date(),
            isPinned: LWWRegister(value: false, timestamp: Date(), deviceID: sender),
            originDeviceID: sender)
        await daemon.store.setLocalDeviceID(SyncDeviceID(certificateDER: Data("local".utf8)))
        try await daemon.store.mergeRemote(items: [meta], tombstones: [], receivedAt: Date())
        let bundle = FileBundle(files: [FileBundle.File(name: "note.txt", bytes: Data("hello".utf8))])
        let write = try #require(
            await daemon.handoff(meta, payloads: [FileBundle.key: try bundle.encoded()], arrivedAt: Date()))
        await write()
        let preparingPick = await daemon.latestPick
        let preparingSubmission = await daemon.lastSubmittedCopyAt
        let written = await clipboard.payloads
        let supported = written.filter { RepresentationKeyMap.linuxTarget(forCanonical: $0.key) != nil }
        let fileTarget = fallback ? "x-special/gnome-copied-files" : "text/uri-list"
        let fileList = try #require(written[fileTarget])
        let echoed = supported.merging(["text/uri-list": fileList]) { $1 }
        #expect(echoed["text/uri-list"] != nil)

        let answer = await daemon.submit(
            SubmitRequest(
                representations: echoed.mapValues { $0.base64EncodedString() }))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick)
        #expect(await daemon.lastSubmittedCopyAt == preparingSubmission)
        #expect(try await daemon.store.listing().count == 1)
    }

    /// Equality of one text representation cannot hide a change to the HTML bytes.
    @Test("a partial match is a new copy")
    func changedRepresentationIsAnotherCopy() async throws {
        let daemon = try SubmitLimitTests.daemon()
        let item = ClipItem(
            kind: .richText,
            text: "picked",
            payload: ClipPayload(representations: [
                PasteboardType.string: Data("picked".utf8), "public.html": Data("<b>picked</b>".utf8),
            ]))
        _ = await daemon.store.capture(item)
        await daemon.useSubmissionClipboard()
        #expect(await daemon.copy(.position(1)).ok)
        let preparingPick = await daemon.latestPick
        let preparingSubmission = await daemon.lastSubmittedCopyAt
        _ = await daemon.submit(
            SubmitRequest(representations: [
                "text/plain;charset=utf-8": Data("picked".utf8).base64EncodedString(),
                "text/html": Data("<i>picked</i>".utf8).base64EncodedString(),
            ]))
        #expect(await daemon.latestPick == preparingPick)
        #expect(await daemon.lastSubmittedCopyAt != preparingSubmission)
    }

    /// An intervening real copy or refusal clears the last own-write identity.
    /// - Parameter refused: Zero for a real copy, one for concealment, two for malformed bytes.
    @Test(
        "a real same-content copy after intervening content still outdates a pick",
        arguments: [0, 1, 2])
    func realCopyOutdatesPick(refused: Int) async throws {
        let daemon = try SubmitLimitTests.daemon()
        let payloads = ["text/plain;charset=utf-8": Data("picked".utf8)]
        let snapshot = LinuxSubmission.snapshot(
            representations: payloads,
            sourceApplication: nil,
            isConcealed: false,
            capturedAt: Date())
        let ownCopy = try #require(CaptureRules().decide(snapshot).item)
        _ = await daemon.store.capture(ownCopy)
        await daemon.useSubmissionClipboard()
        #expect(await daemon.copy(.position(1)).ok)
        if refused == 2 {
            _ = await daemon.submit(SubmitRequest(representations: ["text/plain": "invalid!"]))
        } else if refused == 1 {
            _ = await daemon.submit(SubmitRequest(representations: [:], isConcealed: true))
        } else {
            _ = await daemon.submit(
                SubmitRequest(representations: [
                    "text/plain;charset=utf-8": Data("intervening".utf8).base64EncodedString()
                ]))
        }
        let preparingPick = await daemon.latestPick
        let preparingSubmission = await daemon.lastSubmittedCopyAt

        let answer = await daemon.submit(
            SubmitRequest(representations: payloads.mapValues { $0.base64EncodedString() }))

        #expect(answer.ok)
        #expect(await daemon.latestPick == preparingPick)
        #expect(await daemon.lastSubmittedCopyAt != preparingSubmission)
    }
}

extension Daemon {
    /// Installs a clipboard sink for submission tests.
    /// - Returns: The sink that remembers written representations.
    @discardableResult
    fileprivate func useSubmissionClipboard() -> SubmissionClipboard {
        let session = SubmissionClipboard()
        clipboard = ClipboardBackend.Running(
            session: session, report: SessionProbe().run(environment: [:]))
        return session
    }
}

/// A writable clipboard whose echoes are submitted explicitly by each test.
private actor SubmissionClipboard: ClipboardSession {
    nonisolated var lastForeignCopyAt: Date? { nil }
    private(set) var payloads: [String: Data] = [:]
    /// Starts this sink.
    func start() {}
    /// Stops this sink.
    func stop() {}
    /// Returns the unchanged observation count.
    func changeCount() -> Int { 0 }
    /// Returns no automatic notifications.
    func changeNotifications() -> AsyncStream<Void>? { nil }
    /// Returns an unreadable clipboard for the optional application identifier.
    func read(sourceBundleID _: String?) -> PasteboardRead { .unreadable }
    /// Accepts the supplied payload and write purpose without reporting it.
    func setSelection(_ payload: [String: Data]?, as write: SelectionWrite) {
        payloads = payload ?? [:]
    }
}
