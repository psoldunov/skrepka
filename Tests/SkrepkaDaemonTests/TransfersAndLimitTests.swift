import Foundation
import SkrepkaIPC
import SkrepkaRules
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// Interface version 5: the file-size limit and automatic paste in the
/// settings, and the transfers a picker draws progress from.
@Suite("Version-5 settings and transfers", .temporaryFolders)
struct TransfersAndLimitTests {
    @Test("the file limit the CLI accepts is the protocol's own ceiling")
    func ceilingsAgree() {
        #expect(SettingLimit.fileBytes.maximum == FileSyncLimit.ceiling)
    }

    @Test("a settings document as the 0.3.0 daemon sends it reads whole")
    func releasedDocumentDecodes() throws {
        let json = """
            {"fileSync":{"maximumBytes":1048576},"history":{"entries":1,"images":0,"pinned":0},\
            "paste":{"isAutomatic":false},"protectedMarkers":[],\
            "retention":{"maximumAgeDays":30,"maximumItems":500},\
            "sync":{"isEnabled":true,"isLockedOff":false},"version":6}
            """
        let document = try SkrepkaDocumentCoding.decode(SettingsDocument.self, from: json)
        #expect(document.fileSync.maximumBytes == 1_048_576)
        #expect(!document.paste.isAutomatic)
    }

    @Test("a changed limit is saved, reported, and handed to sync at once")
    func applyingTheLimit() async throws {
        let options = DaemonSettingsMemberTests.options()
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let changes = await daemon.historyChanges()

        let answer = await daemon.applySettings(
            SettingsPatch(maximumFileSyncBytes: 5 * FileSyncLimit.megabyte, pasteAutomatically: false))

        #expect(answer.ok)
        let document = await daemon.settingsDocument()
        #expect(document.fileSync.maximumBytes == 5 * FileSyncLimit.megabyte)
        #expect(!document.paste.isAutomatic)
        #expect(await daemon.fileSync.maximumBytes == 5 * FileSyncLimit.megabyte)
        // Every row's "over the limit" note may have changed with it.
        var iterator = changes.makeAsyncIterator()
        #expect(await iterator.next() != nil)
        let restarted = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await restarted.stop() }
        #expect(await restarted.fileSync.maximumBytes == 5 * FileSyncLimit.megabyte)
    }

    @Test("transfers read as the bus carries them, and nothing is in flight at rest")
    func transfersDocument() async throws {
        let daemon = try Daemon(options: DaemonSettingsMemberTests.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        #expect(await daemon.transfersDocument().transfers.isEmpty)

        let document = Daemon.document([
            PayloadTransfer(contentHash: "b", receivedBytes: 10, totalBytes: 40)
        ])
        #expect(document.transfers == [.init(contentHash: "b", receivedBytes: 10, totalBytes: 40)])
        #expect(document.transfers.first?.fraction == 0.25)
        let json = try SkrepkaDocumentCoding.encode(document)
        #expect(try SkrepkaDocumentCoding.decode(TransfersDocument.self, from: json) == document)
    }

    @Test("a transfer the monitor reports reaches whoever follows the daemon's updates")
    func updatesFollowTheMonitor() async throws {
        let daemon = try Daemon(options: DaemonSettingsMemberTests.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        var updates = await daemon.transferUpdates().makeAsyncIterator()
        #expect(await updates.next()?.isEmpty == true)
        let total = TransferMonitor.reportingThreshold * 2
        await daemon.transfers.begin("c", totalBytes: total)
        #expect(
            await updates.next() == [PayloadTransfer(contentHash: "c", receivedBytes: 0, totalBytes: total)])
    }
}
