import Foundation
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaCore
@testable import SkrepkaDaemon

/// `Settings` and `SetSettings`: what the Settings window and `skrepka config`
/// read and change, pinned to the file and the store they act on.
@Suite("Settings members", .temporaryFolders)
struct DaemonSettingsMemberTests {
    /// Daemon options whose data and config live in the test's folder.
    ///
    /// - Parameter syncLockedOff: Whether sync is off.
    /// - Returns: The options.
    static func options(syncLockedOff: Bool = true) -> DaemonOptions {
        var options = DaemonOptions()
        options.syncEnabled = !syncLockedOff
        let root = TemporaryFolders.path("settings-member")
        options.dataDirectory = root
        options.configURL = root.appending(path: "config.json", directoryHint: .notDirectory)
        return options
    }

    @Test("with no file the document is today's defaults, and --no-sync locks sync off")
    func defaultsAndLock() async throws {
        let daemon = try Daemon(options: Self.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let document = await daemon.settingsDocument()
        #expect(document.version == SkrepkaInterface.version)
        #expect(document.retention == SettingsDocument.Retention(maximumItems: 500, maximumAgeDays: 30))
        #expect(document.sync == SettingsDocument.Sync(isEnabled: false, isLockedOff: true))
        #expect(document.history == SettingsDocument.HistoryCounts(entries: 0, pinned: 0, images: 0))
        #expect(document.protectedMarkers.first == "x-kde-passwordManagerHint = secret")
        #expect(document.protectedMarkers.contains("org.nspasteboard.TransientType"))
    }

    @Test("a history that cannot be read is said to be unreadable, and the settings still are")
    func unreadableHistory() async throws {
        let daemon = try Daemon(options: Self.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        try await daemon.store.dropHistoryTable()
        let document = await daemon.settingsDocument()
        #expect(document.history.problem == "the history could not be read")
        #expect(document.retention.maximumItems == 500)
    }

    @Test("a lowered cap is saved, evicts at once, writes no tombstones, and announces it")
    func loweredCapEvicts() async throws {
        let options = Self.options()
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        for index in 0..<4 {
            _ = await daemon.store.capture(
                DaemonHistoryTests.item(
                    "entry \(index)", createdAt: Date().addingTimeInterval(-Double(10 - index))))
        }
        let changes = await daemon.historyChanges()

        let answer = await daemon.applySettings(SettingsPatch(maximumItems: 1))

        #expect(answer.ok)
        #expect(try await daemon.store.summaries().map(\.text) == ["entry 3"])
        #expect(try await daemon.store.tombstones(since: nil).isEmpty)
        var iterator = changes.makeAsyncIterator()
        #expect(await iterator.next() != nil)
        let saved = DaemonSettingsFile(url: options.settingsURL(environment: [:])).read()
        #expect(saved.1 == .loaded)
        #expect(saved.0.retention == DaemonSettings.Retention(maximumItems: 1, maximumAgeDays: 30))
        #expect(await daemon.settingsDocument().history.entries == 1)
    }

    @Test("settings survive a restart and build the store's policy")
    func settingsSurviveARestart() async throws {
        let options = Self.options()
        let first = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await first.stop() }
        #expect(await first.applySettings(SettingsPatch(maximumItems: 0, maximumAgeDays: 7)).ok)

        let second = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await second.stop() }
        let retention = await second.settingsDocument().retention
        #expect(retention == SettingsDocument.Retention(maximumItems: 0, maximumAgeDays: 7))
        let policy = await second.store.retentionPolicy
        #expect(policy == RetentionPolicy(maximumItems: nil, maximumAge: 7 * 86_400))
    }

    @Test("an out-of-range limit is refused and changes nothing")
    func outOfRangeIsRefused() async throws {
        let options = Self.options()
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let answer = await daemon.applySettings(SettingsPatch(maximumAgeDays: -1))
        #expect(answer.ok == false)
        #expect(await daemon.settingsDocument().retention.maximumAgeDays == 30)
        #expect(FileManager.default.fileExists(atPath: options.settingsURL(environment: [:]).path) == false)
    }

    @Test("--no-sync refuses a request to turn sync on")
    func lockedSyncCannotBeTurnedOn() async throws {
        let daemon = try Daemon(options: Self.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let answer = await daemon.applySettings(SettingsPatch(syncEnabled: true))
        #expect(answer.ok == false)
        #expect(answer.detail.contains("--no-sync"))
    }

    @Test("the sweep ages out what is past the age limit")
    func sweepAgesOut() async throws {
        let daemon = try Daemon(options: Self.options(), environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        _ = await daemon.store.capture(
            DaemonHistoryTests.item("fresh", createdAt: Date().addingTimeInterval(-60)))
        #expect(await daemon.applySettings(SettingsPatch(maximumAgeDays: 1)).ok)
        // A minute old passes a one-day limit today; two days from now it
        // does not, with nothing captured in between.
        let evicted = try await daemon.store.sweepRetention(now: Date().addingTimeInterval(2 * 86_400))
        #expect(evicted == 1)
        #expect(await daemon.settingsDocument().history.entries == 0)
    }
}

extension SQLiteHistoryStore {
    /// Removes the history table, so that every read of it fails.
    ///
    /// - Throws: What the database throws.
    fileprivate func dropHistoryTable() throws {
        try database.run("DROP TABLE clip")
    }
}
