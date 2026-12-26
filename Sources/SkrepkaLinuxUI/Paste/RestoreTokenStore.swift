import Foundation

struct RestoreTokenStore {
    private let file: URL

    /// The store in the user's state directory.
    ///
    /// The XDG base directory specification has a relative `XDG_STATE_HOME`
    /// ignored, and an empty one counts as unset.
    ///
    /// - Parameter environment: Where `HOME` and `XDG_STATE_HOME` are read from.
    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let state =
            environment["XDG_STATE_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? "\(home)/.local/state"
        file = URL(fileURLWithPath: state)
            .appendingPathComponent("skrepka", isDirectory: true)
            .appendingPathComponent("remote-desktop-token")
    }

    func load() -> String? {
        // A missing or unreadable token only means the portal asks again.
        guard
            let token = try? String(contentsOf: file, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
            !token.isEmpty
        else { return nil }
        return token
    }

    func save(_ token: String) throws {
        let directory = file.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try Data(token.utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
