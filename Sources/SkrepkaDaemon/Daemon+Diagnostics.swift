import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaLinuxPlatform
import SkrepkaRules
import SkrepkaSync

#if canImport(Glibc)
    import Glibc
#endif
// For the `stat` *struct* rather than the `stat(_:_:)` function: Glibc gives
// the call, but on Linux the type is re-exported and Swift 6's
// MemberImportVisibility wants the module that declares the member — which for
// `init()` and `st_mode` is this one. Only the test target got it transitively,
// so `swift test` was green while the `SkrepkaLinux` product would not link.
#if canImport(CoreFoundation)
    import CoreFoundation
#endif
// And a cold debug build can name CDispatch — see `OpenedFile.swift`.
#if canImport(CDispatch)
    import CDispatch
#endif

extension Daemon {
    /// What `skrepka doctor` prints. Every field is measured rather than
    /// assumed, the clock included: a machine that has just come up often has
    /// not synchronised yet and does a minute later.
    public func diagnosticsDocument() async -> DiagnosticsDocument {
        let sync = await session.state
        let responder = await responder(sync)
        let now = ContinuousClock.now
        let (itemCount, storageError) = await countItems()
        let facts = DoctorFacts(
            session: sessionReport,
            isBackendRunning: clipboard != nil,
            isShellExtensionLive: isShellExtensionLive(at: now),
            storageError: storageError,
            sync: isSyncWanted ? sync : nil,
            wantedPorts: listenerPorts,
            firewall: .current(),
            clock: await ClockCheck.run(over: systemBus),
            now: Date()
        )
        return DiagnosticsDocument(
            daemonVersion: DaemonVersion.current,
            deviceFingerprint: sync.deviceID?.fingerprint ?? "",
            session: sessionSection(at: now),
            network: DiagnosticsDocument.Network(
                responder: responder.name,
                responderProblem: responder.problem,
                isPublished: sync.isPublished,
                syncPort: sync.syncPort.map { UInt16($0) },
                pairedCount: sync.peers.count { $0.paired != nil },
                sightedCount: sync.peers.count { $0.sighting != nil }
            ),
            storage: storageSection(itemCount: itemCount),
            findings: facts.problems.map(captureFinding)
        )
    }

    /// Reports an unreachable named display instead of an unsupported compositor.
    private func captureFinding(_ problem: DiagnosticsProblem) -> DiagnosticsDocument.Finding {
        let isUnsupported =
            problem == .clipboardSessionUnsupported || problem == .clipboardNeedsShellExtension
        if let message = sessionReport?.displayWaitMessage, isUnsupported {
            return .init(headline: "Waiting for the clipboard display", detail: message, isBlocking: true)
        }
        return Self.finding(problem)
    }

    /// One line each: a problem quotes names and errors another machine chose.
    private static func finding(_ problem: DiagnosticsProblem) -> DiagnosticsDocument.Finding {
        DiagnosticsDocument.Finding(
            headline: SafeText.oneLine(problem.headline),
            detail: SafeText.oneLine(problem.detail, limit: 4 * SafeText.previewLimit),
            isBlocking: problem.isBlocking
        )
    }

    /// Builds session diagnostics from `reportOverride` or the current probe at `now`.
    func sessionSection(
        report reportOverride: SessionProbe.Report? = nil,
        at now: ContinuousClock.Instant = .now
    ) -> DiagnosticsDocument.Session {
        guard let report = reportOverride ?? sessionReport else {
            return DiagnosticsDocument.Session(
                backend: nil,
                backendName: "none",
                waylandGlobals: [],
                waylandDisplay: nil,
                x11Display: nil,
                desktop: nil,
                isXWaylandFallback: false,
                problem: "the session has not been probed yet",
                isBlocking: true,
                restarts: sessionRestarts,
                nativeWaylandCapture: nil
            )
        }
        let isExtensionLive = isShellExtensionLive(at: now)
        let problem = isExtensionLive ? nil : report.problem
        return DiagnosticsDocument.Session(
            backend: report.backend?.rawValue,
            backendName: report.backend?.displayName
                ?? (isExtensionLive ? "GNOME Shell extension" : "none"),
            waylandGlobals: report.waylandGlobals,
            waylandDisplay: report.waylandDisplay,
            x11Display: report.x11Display,
            desktop: report.desktop,
            isXWaylandFallback: report.isXWaylandFallback,
            problem: isExtensionLive ? nil : (report.displayWaitMessage ?? problem?.reportLine),
            isBlocking: problem?.isBlocking ?? false,
            restarts: sessionRestarts,
            nativeWaylandCapture: isExtensionLive ? .shellExtension : nil
        )
    }

    /// How many entries are stored, or 0 and why that could not be told.
    private func countItems() async -> (count: Int, failure: (any Error)?) {
        do {
            return (try await store.listing().count, nil)
        } catch {
            logger.error(
                "could not count the stored items for the diagnostics report",
                metadata: ["error": .string(String(describing: error))]
            )
            return (0, error)
        }
    }

    private func storageSection(itemCount: Int) -> DiagnosticsDocument.Storage {
        let path = options.storeURL(environment: environment).path
        return DiagnosticsDocument.Storage(
            path: path,
            itemCount: itemCount,
            lastCapturedAt: lastCapturedAt,
            mode: Self.fileMode(path)
        )
    }

    /// The file's permission bits as four octal characters.
    ///
    /// Reported because the store holds the plainest copy of everything the
    /// user has ever copied, in the clear, and a mode that drifted is not
    /// something anyone checks by hand. `????` for a file that cannot be
    /// stat'ed, which is itself worth seeing.
    static func fileMode(_ path: String) -> String {
        var status = stat()
        guard stat(path, &status) == 0 else { return "????" }
        return String(format: "%04o", status.st_mode & 0o7777)
    }
}
