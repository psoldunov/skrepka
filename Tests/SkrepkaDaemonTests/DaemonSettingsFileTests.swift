import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

/// `config.json`: what an absent, a good and a broken file each turn into.
///
/// The broken cases carry the weight. The daemon must never refuse to start
/// over this file, and must never silently overwrite a file it could not read.
@Suite("The settings file", .temporaryFolders)
struct DaemonSettingsFileTests {
    /// A settings file in the test's folder.
    ///
    /// - Returns: The file, not yet written.
    static func file() -> DaemonSettingsFile {
        DaemonSettingsFile(
            url: TemporaryFolders.path("settings")
                .appending(path: "config.json", directoryHint: .notDirectory))
    }

    static func write(_ text: String, to file: DaemonSettingsFile) throws {
        try FileManager.default.createDirectory(
            at: file.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file.url)
    }

    @Test("no file is today's behaviour: 500 entries, 30 days, sync on")
    func absentFileIsTheDefaults() {
        let (settings, outcome) = Self.file().read()
        #expect(outcome == .absent)
        #expect(settings == .default)
        #expect(settings.retention == DaemonSettings.Retention(maximumItems: 500, maximumAgeDays: 30))
        #expect(settings.sync.enabled)
        #expect(settings.retentionPolicy == RetentionPolicy.default)
    }

    @Test("what is saved is what is read back")
    func saveRoundTrips() throws {
        let file = Self.file()
        let changed = DaemonSettings.default.applying(
            SettingsPatch(maximumItems: 0, maximumAgeDays: 7, syncEnabled: false))
        try file.save(changed)

        let (read, outcome) = file.read()
        #expect(outcome == .loaded)
        #expect(read == changed)
        #expect(read.retentionPolicy == RetentionPolicy(maximumItems: nil, maximumAge: 7 * 24 * 60 * 60))
        // No temporary file is left beside it.
        let directory = file.url.deletingLastPathComponent().path
        let names = try FileManager.default.contentsOfDirectory(atPath: directory)
        #expect(names == ["config.json"])
    }

    @Test("a file written before the file limit and paste settings reads them as their defaults")
    func olderFileReadsNewSectionsAsDefaults() throws {
        let file = Self.file()
        try Self.write(
            #"{"version":1,"retention":{"maximumItems":250,"maximumAgeDays":7},"sync":{"enabled":true}}"#,
            to: file)
        let (read, outcome) = file.read()
        #expect(outcome == .loaded)
        #expect(read.retention.maximumItems == 250)
        #expect(read.fileSync == DaemonSettings.default.fileSync)
        #expect(read.fileSync.maximumBytes == FileSyncLimit.ceiling)
        #expect(read.paste.automatic)
    }

    @Test("the file limit and paste switch are saved and read back")
    func newSectionsRoundTrip() throws {
        let file = Self.file()
        let changed = DaemonSettings.default.applying(
            SettingsPatch(maximumFileSyncBytes: 5 * 1024 * 1024, pasteAutomatically: false))
        try file.save(changed)
        let (read, outcome) = file.read()
        #expect(outcome == .loaded)
        #expect(read.fileSync.maximumBytes == 5 * 1024 * 1024)
        #expect(!read.paste.automatic)
    }

    /// Checks that an invalid file limit disables eviction and triggers quarantine.
    @Test("a file limit no client could set sets the file aside")
    func badFileLimitIsQuarantined() throws {
        let file = Self.file()
        try Self.write(
            #"{"version":1,"retention":{"maximumItems":250,"maximumAgeDays":7},"sync":{"enabled":true},"#
                + #""fileSync":{"maximumBytes":-1},"paste":{"automatic":true}}"#,
            to: file)
        let (read, outcome) = file.read()
        #expect(read == .withoutEviction)
        guard case .quarantined = outcome else {
            Issue.record("expected the file to be set aside, got \(outcome)")
            return
        }
    }

    @Test("the documented shape reads as written")
    func documentedShapeReads() throws {
        let file = Self.file()
        try Self.write(
            #"{"version":1,"retention":{"maximumItems":250,"maximumAgeDays":0},"sync":{"enabled":false}}"#,
            to: file)
        let (read, outcome) = file.read()
        #expect(outcome == .loaded)
        #expect(read.retention == DaemonSettings.Retention(maximumItems: 250, maximumAgeDays: 0))
        #expect(read.sync.enabled == false)
    }

    /// Checks that each invalid config is preserved and eviction stays off until valid settings are saved.
    @Test(
        "a file that will not parse, or holds a value no client could set, is moved aside",
        arguments: [
            "{not json",
            #"{"version":1}"#,
            #"{"version":0,"retention":{"maximumItems":5,"maximumAgeDays":5},"sync":{"enabled":true}}"#,
            #"{"version":1,"retention":{"maximumItems":-1,"maximumAgeDays":5},"sync":{"enabled":true}}"#,
            #"{"version":1,"retention":{"maximumItems":5,"maximumAgeDays":99999},"sync":{"enabled":true}}"#,
        ]
    )
    func brokenFileIsQuarantined(_ text: String) throws {
        let file = Self.file()
        try Self.write(text, to: file)

        let (read, outcome) = file.read()
        guard case .quarantined = outcome else {
            Issue.record("expected the file to be quarantined, got \(outcome)")
            return
        }
        #expect(read == .withoutEviction)
        #expect(read.retentionPolicy == .unlimited)
        let kept = try String(contentsOf: file.quarantineURL, encoding: .utf8)
        #expect(kept == text)

        let (restarted, secondOutcome) = file.read()
        #expect(secondOutcome == .loaded)
        #expect(restarted.retentionPolicy == .unlimited)

        try file.save(.default)
        let (restored, restoredOutcome) = file.read()
        #expect(restoredOutcome == .loaded)
        #expect(restored.retentionPolicy == .default)
    }

    /// Reads three invalid replacements and verifies every original is preserved.
    @Test("a second broken file is kept beside the first one, not over it")
    func everyQuarantineCopyIsKept() throws {
        let file = Self.file()
        for text in ["{first", "{second", "{third"] {
            try Self.write(text, to: file)
            _ = file.read()
        }
        let directory = file.url.deletingLastPathComponent()
        let kept = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.contains(".bad") }
            .map { try String(contentsOf: directory.appending(path: $0), encoding: .utf8) }
        #expect(kept.sorted() == ["{first", "{second", "{third"])
    }

    /// A dangling entry at the config path must still disable eviction.
    @Test("a config that is a dangling link is unreadable, not missing")
    func danglingLinkDoesNotEvict() throws {
        let file = Self.file()
        let directory = file.url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            atPath: file.url.path, withDestinationPath: directory.appending(path: "gone").path)

        let (read, outcome) = file.read()
        #expect(read.retentionPolicy == .unlimited)
        guard case .quarantined = outcome else {
            Issue.record("expected the link to be set aside, got \(outcome)")
            return
        }
    }

    /// A newer daemon's file carries keys this one has never heard of. It is
    /// read, not quarantined — the same additive rule the bus documents follow.
    @Test("a newer version with extra keys is read, not thrown away")
    func newerVersionIsRead() throws {
        let file = Self.file()
        try Self.write(
            #"{"version":2,"retention":{"maximumItems":100,"maximumAgeDays":7},"sync":{"enabled":true},"theme":"dark"}"#,
            to: file)
        let (read, outcome) = file.read()
        #expect(outcome == .loaded)
        #expect(read.retention.maximumItems == 100)
    }

    @Test("a save stamps the version this build writes")
    func saveStampsTheCurrentVersion() {
        let patched = DaemonSettings(
            version: 2, retention: .init(maximumItems: 1, maximumAgeDays: 1), sync: .init(enabled: true)
        ).applying(SettingsPatch(maximumItems: 5))
        #expect(patched.version == DaemonSettings.currentVersion)
        #expect(patched.retention == DaemonSettings.Retention(maximumItems: 5, maximumAgeDays: 1))
    }
}

/// The range rule the CLI and the daemon share.
@Suite("Settings patch validation")
struct SettingsPatchValidationTests {
    @Test("in range, including 0 for no limit and the limits themselves")
    func inRangeIsAccepted() {
        #expect(SettingsPatch().refusal == nil)
        #expect(SettingsPatch(maximumItems: 0, maximumAgeDays: 0).refusal == nil)
        #expect(
            SettingsPatch(
                maximumItems: SettingsPatch.maximumItemsLimit,
                maximumAgeDays: SettingsPatch.maximumAgeDaysLimit
            ).refusal == nil)
        #expect(SettingsPatch(syncEnabled: false).refusal == nil)
    }

    @Test("negative or past the limit is refused, with the setting named")
    func outOfRangeIsRefused() {
        #expect(SettingsPatch(maximumItems: -1).refusal?.contains("item limit") == true)
        #expect(SettingsPatch(maximumItems: SettingsPatch.maximumItemsLimit + 1).refusal != nil)
        #expect(SettingsPatch(maximumAgeDays: -3).refusal?.contains("age limit") == true)
        #expect(SettingsPatch(maximumAgeDays: SettingsPatch.maximumAgeDaysLimit + 1).refusal != nil)
    }
}
