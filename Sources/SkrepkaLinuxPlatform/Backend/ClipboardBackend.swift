import Foundation
import SkrepkaCore

/// A live connection to a Linux clipboard: the source that watches it, and the
/// owner that offers content on it.
public protocol ClipboardSession: ClipboardSource {
    /// Foreign nonempty selections observed by the backend, before reading bytes.
    ///
    /// Synchronously reads mutex-protected state without an actor hop. Own copies
    /// and handoffs, clipboard clears and completed reads do not advance it.
    /// A snapshot taken during a read therefore remains valid when that read
    /// finishes, while a later foreign selection invalidates it immediately.
    nonisolated var foreignChangeCount: Int { get }

    /// Connects, and returns once the clipboard's current contents are read.
    func start() async throws

    /// Puts a payload on the clipboard, keyed by MIME target on Wayland and by
    /// selection-target name on X11 — which are the same strings for every
    /// target that matters, because X11 toolkits have advertised MIME type
    /// names as atoms for twenty years.
    ///
    /// - Parameter write: whether the write's own echo is a capture — see
    ///   ``SelectionWrite``.
    func setSelection(_ payload: [String: Data]?, as write: SelectionWrite) async

    /// Disconnects, giving up any selection it owns.
    func stop() async
}

extension DataControlReader: ClipboardSession {}
extension XFixesReader: ClipboardSession {}

/// Picks a clipboard backend for this session and starts it.
///
/// The one place the probe's decision becomes a running object. Everything
/// above it sees a ``ClipboardSession`` and never learns which one.
public enum ClipboardBackend {
    /// A started backend, and what the probe found on the way to choosing it.
    public struct Running: Sendable {
        public let session: any ClipboardSession
        public let report: SessionProbe.Report
    }

    public enum StartError: Error {
        /// The session offers nothing to watch. Carries the probe's finding, so
        /// the caller can say *which* nothing — GNOME without its extension
        /// reads very differently from Weston.
        case unsupportedSession(SessionProbe.Report)
        /// A backend was chosen and would not start. Carries the report too,
        /// because "which backend" is the first question about the message.
        case backendFailed(SessionProbe.Report, any Error)
    }

    /// Probes the session, starts the backend it implies, and returns both.
    ///
    /// Deliberately no fallback chain. If `ext-data-control-v1` is advertised
    /// and then fails, that is a compositor bug worth reporting rather than a
    /// reason to quietly capture less through XWayland — the phase plan's rule
    /// for the last branch of the decision table applies to every branch:
    /// report the failure, do not fall back to nothing.
    public static func start(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async throws -> Running {
        let report = SessionProbe().run(environment: environment)
        guard let backend = report.backend else { throw StartError.unsupportedSession(report) }

        // The name the probe connected to, not the one in this process's
        // environment — they are the same in production and deliberately
        // different under test.
        let session: any ClipboardSession =
            switch backend {
            case .extDataControl, .wlrDataControl:
                DataControlReader(backend, displayName: report.waylandDisplay)
            case .xFixes:
                XFixesReader(displayName: report.x11Display)
            }
        do {
            try await session.start()
        } catch {
            throw StartError.backendFailed(report, error)
        }
        return Running(session: session, report: report)
    }
}
