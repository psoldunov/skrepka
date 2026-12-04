import Foundation
import Logging

#if canImport(Glibc)
    import Glibc
#endif
// For `stat`'s members in the static release build — see `OpenedFile.swift`.
#if canImport(CoreFoundation)
    import CoreFoundation
#endif
// And in a cold debug build — see `OpenedFile.swift`.
#if canImport(CDispatch)
    import CDispatch
#endif

/// `config.json` on the disk: read once at start, rewritten whole on every
/// change.
///
/// A missing file uses the daemon defaults. An unusable file is preserved
/// under a unique quarantine name before it is replaced with settings that
/// disable retention eviction, including across restarts.
struct DaemonSettingsFile: Sendable {
    /// How a read went, beside what it produced — for the log, and for tests.
    enum Outcome: Sendable, Equatable {
        case absent
        case loaded
        /// The file was unusable. The reason includes any recovery error.
        case quarantined(reason: String)
    }

    enum SaveError: Error, Sendable, CustomStringConvertible {
        case cannotReplace(path: String, reason: String)

        var description: String {
            switch self {
            case .cannotReplace(let path, let reason): "could not write \(path): \(reason)"
            }
        }
    }

    let url: URL

    /// The first quarantine path, also used as the prefix for subsequent copies.
    var quarantineURL: URL {
        url.deletingLastPathComponent().appending(
            path: url.lastPathComponent + ".bad", directoryHint: .notDirectory)
    }

    /// The settings to run with, logging anything worth knowing about the
    /// file they came from.
    func load(logger: Logger) -> DaemonSettings {
        let (settings, outcome) = read()
        switch outcome {
        case .absent:
            logger.info("no settings file; using the defaults", metadata: ["path": .string(url.path)])
        case .loaded:
            logger.info("read settings", metadata: ["path": .string(url.path)])
        case .quarantined(let reason):
            logger.warning(
                "the settings file was unusable; retention eviction is disabled",
                metadata: [
                    "path": .string(url.path),
                    "reason": .string(reason),
                ])
        }
        return settings
    }

    /// Loads settings and their read outcome, preserving unusable files when possible.
    func read() -> (DaemonSettings, Outcome) {
        var info = stat()
        if lstat(url.path, &info) == -1, errno == ENOENT {
            return (.default, .absent)
        }
        let reason: String
        do {
            let settings = try JSONDecoder().decode(DaemonSettings.self, from: Data(contentsOf: url))
            guard let problem = settings.problem else { return (settings, .loaded) }
            reason = problem
        } catch {
            reason = String(describing: error)
        }
        let recovery = preserveAndDisableEviction()
        return (.withoutEviction, .quarantined(reason: "\(reason) (\(recovery))"))
    }

    /// Preserves the existing file under an unused name and returns the
    /// recovery result for the log. Linking keeps the original path in place
    /// until the replacement succeeds, so a failed save also fails safe.
    private func preserveAndDisableEviction() -> String {
        var copy = quarantineURL.path
        var number = 1
        while link(url.path, copy) != 0 {
            guard errno == EEXIST else {
                return "could not preserve settings: \(Self.lastError())"
            }
            number += 1
            copy = "\(quarantineURL.path).\(number)"
        }

        do {
            try save(.withoutEviction)
            return "preserved as \(copy)"
        } catch {
            return "preserved as \(copy), but could not save recovery settings: \(error)"
        }
    }

    /// Writes `settings` so that a reader sees the old file or the new one and
    /// never half of either: a temporary file beside it, then `rename(2)` over
    /// it, which replaces the destination in one step on the same filesystem.
    func save(_ settings: DaemonSettings) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: NSNumber(value: 0o700)]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var data = try encoder.encode(settings)
        data.append(0x0A)

        let temporary = directory.appending(
            path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp", directoryHint: .notDirectory)
        try data.write(to: temporary)
        guard rename(temporary.path, url.path) == 0 else {
            let reason = Self.lastError()
            // Best effort: the temporary file is ours and useless now, and the
            // failure being reported is the rename, not this.
            try? FileManager.default.removeItem(at: temporary)
            throw SaveError.cannotReplace(path: url.path, reason: reason)
        }
    }

    private static func lastError() -> String {
        String(cString: strerror(errno))
    }
}
