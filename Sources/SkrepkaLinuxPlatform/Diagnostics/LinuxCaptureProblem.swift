import Foundation
import SkrepkaCore

/// What is wrong — or merely worth saying — about this session's ability to
/// watch the clipboard.
///
/// Wider than `DiagnosticsProblem`, which owns the words for the two findings a
/// user has to act on: a session on the deprecated protocol is captured
/// perfectly well, and only a pasted report needs to say so.
public enum LinuxCaptureProblem: Sendable, Hashable, CaseIterable {
    /// No data-control global, and no X11 server to fall back to. Capture
    /// cannot work in this session.
    case noDataControlProtocol
    /// GNOME Wayland with no Shell extension. Mutter implements no data-control
    /// protocol, so this is the expected finding there rather than a fault.
    case gnomeWithoutShellExtension
    /// Only `zwlr_data_control_manager_v1` is advertised. Capture works; the
    /// protocol is deprecated by its own authors.
    case deprecatedProtocolOnly

    /// Whether this finding stops capture working.
    ///
    /// The distinction the type exists for. `false` means "report it, do not
    /// act on it" — the deprecated protocol captures every clipboard change the
    /// current one does.
    public var isBlocking: Bool { asDiagnosticsProblem != nil }

    /// The user-facing problem, or nil when the finding is informational.
    public var asDiagnosticsProblem: DiagnosticsProblem? {
        switch self {
        case .noDataControlProtocol: .clipboardSessionUnsupported
        case .gnomeWithoutShellExtension: .clipboardNeedsShellExtension
        case .deprecatedProtocolOnly: nil
        }
    }

    /// One line for the pasted diagnostics report.
    public var reportLine: String {
        asDiagnosticsProblem?.summary ?? """
            Capturing through wlr-data-control, which its authors have deprecated. \
            Nothing is lost; a newer compositor will offer ext-data-control-v1 instead.
            """
    }
}
