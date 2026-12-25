import Foundation
import SkrepkaSync
import Testing

@testable import SkrepkaCore

@Suite("The file-size setting")
struct FileSyncSettingTests {
    private static let megabyte = FileSyncLimit.megabyte

    @MainActor
    @Test("The preference defaults to the ceiling, persists, and clamps what it is given")
    func preference() throws {
        let suite = "skrepka.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = Preferences(defaults: defaults)
        #expect(preferences.maximumFileSyncBytes == FileSyncLimit.ceiling)

        preferences.maximumFileSyncBytes = 5 * Self.megabyte
        #expect(Preferences(defaults: defaults).maximumFileSyncBytes == 5 * Self.megabyte)

        preferences.maximumFileSyncBytes = .max
        #expect(preferences.maximumFileSyncBytes == FileSyncLimit.ceiling)
        #expect(Preferences(defaults: defaults).maximumFileSyncBytes == FileSyncLimit.ceiling)

        defaults.set(-4, forKey: "maximumFileSyncBytes")
        #expect(Preferences(defaults: defaults).maximumFileSyncBytes == 0)
    }

    @MainActor
    @Test("Progress is resolved to rows once per snapshot, and a vanished row is left out")
    func transferProgress() {
        let id = UUID()
        let progress = TransferProgress()
        progress.apply(
            [
                PayloadTransfer(contentHash: "known", receivedBytes: 1, totalBytes: 4),
                PayloadTransfer(contentHash: "gone", receivedBytes: 1, totalBytes: 4),
            ],
            resolve: { $0 == "known" ? id : nil }
        )
        #expect(progress.fractions == [id: 0.25])
        #expect(progress.fraction(for: id) == 0.25)
        progress.apply([], resolve: { _ in id })
        #expect(progress.fraction(for: id) == nil)
    }
}
