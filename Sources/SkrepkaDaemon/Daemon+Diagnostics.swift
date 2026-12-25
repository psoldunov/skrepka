import Foundation
import Logging
import SkrepkaCore
import SkrepkaIPC
import SkrepkaLinuxPlatform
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
        let clock = await ClockCheck.run(over: systemBus)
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
            storage: await storageSection(),
            problems: captureProblems(at: now)
                + syncProblems(sync, responderProblem: responder.problem)
                + [clock.problem].compactMap { $0 }
        )
    }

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
        return DiagnosticsDocument.Session(
            backend: report.backend?.rawValue,
            backendName: report.backend?.displayName ?? "none",
            waylandGlobals: report.waylandGlobals,
            waylandDisplay: report.waylandDisplay,
            x11Display: report.x11Display,
            desktop: report.desktop,
            isXWaylandFallback: report.isXWaylandFallback,
            problem: report.problem?.reportLine,
            // A session on the deprecated protocol reports a problem and
            // captures perfectly well, which is the whole distinction
            // `LinuxCaptureProblem.isBlocking` exists to draw.
            isBlocking: report.problem?.isBlocking ?? false,
            restarts: sessionRestarts,
            nativeWaylandCapture: isShellExtensionLive(at: now) ? .shellExtension : nil
        )
    }

    private func storageSection() async -> DiagnosticsDocument.Storage {
        let path = options.storeURL(environment: environment).path
        var itemCount = 0
        do {
            itemCount = try await store.listing().count
        } catch {
            // Reported and then counted as zero. `Storage.itemCount` is an
            // `Int` with nowhere to say "unknown", and a report that refused
            // to render because one of its six lines failed would hide the
            // other five — which is the opposite of what `skrepka doctor` is
            // for.
            logger.error(
                "could not count the stored items for the diagnostics report",
                metadata: ["error": .string(String(describing: error))]
            )
        }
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

    /// What keeps this session from being watched, in sentences.
    private func captureProblems(at now: ContinuousClock.Instant) -> [String] {
        var found: [String] = []
        if let report = sessionReport, report.problem?.isBlocking == true {
            found.append(report.problem?.reportLine ?? "this session cannot be watched")
        } else if sessionReport?.backend == nil {
            found.append(
                """
                Nothing in this session can be watched, so nothing is being captured. \
                Run `skrepka doctor --json` and include the session block in a bug report.
                """
            )
        }
        if sessionReport?.isXWaylandFallback == true && !isShellExtensionLive(at: now) {
            found.append(
                """
                Capturing through XWayland, which sees only what X11 applications copy — \
                anything copied from a native Wayland application is invisible unless the \
                Skrepka GNOME Shell extension is active.
                """
            )
        }
        return found
    }
}
