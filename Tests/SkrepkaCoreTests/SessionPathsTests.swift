// The XDG base directory rules are a freedesktop convention, so this is fenced to
// Linux with the type it exercises. macOS answers the same question with
// Application Support — see `HistoryStore.defaultStoreURL(bundleID:)`.
#if os(Linux)

    import Foundation
    import Testing

    @testable import SkrepkaCore

    @Suite("Session paths")
    struct SessionPathsTests {
        private let home = URL(filePath: "/home/tester", directoryHint: .isDirectory)

        /// The specification: "If an implementation encounters a relative path in
        /// any of these variables it should consider the path invalid and ignore
        /// it." Honouring one would put the history wherever the daemon happened to
        /// be started from.
        @Test(
            "An empty or relative variable is ignored",
            arguments: ["", " ", "relative/path", "./here", "~/expanded-by-nobody"]
        )
        func ignoresAnInvalidVariable(value: String) {
            let directory = SessionPaths.dataDirectory(
                environment: [SessionPaths.dataHomeVariable: value],
                homeDirectory: home
            )
            #expect(directory.path == "/home/tester/.local/share/skrepka")
        }
    }

#endif
