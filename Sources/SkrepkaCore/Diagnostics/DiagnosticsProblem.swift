import Foundation

/// A problem the user can act on, with the words to describe it.
///
/// The single owner of this vocabulary on both platforms: the menu bar, the
/// Settings windows, the pasted report and `skrepka doctor` all read their
/// wording from here. A `reason` is an error's own description, for a report
/// rather than a headline. A name in a payload is whatever another device calls
/// itself.
public enum DiagnosticsProblem: Sendable, Hashable {
    // What is stored.
    case storageUnavailable
    case storageUnreadable(reason: String)

    // What can be captured and pasted.
    /// The Wayland session has no protocol to watch the clipboard through and no
    /// X11 server to fall back to: a property of the compositor, not a
    /// permission. Weston, Cage and gamescope are here.
    case clipboardSessionUnsupported
    /// GNOME, where Mutter implements no data-control protocol at all. A
    /// supported configuration whose remedy is the Shell extension.
    case clipboardNeedsShellExtension
    /// The session has not been looked at yet.
    case clipboardNotWatched
    case clipboardAccessDenied
    /// Only what X11 applications copy is seen.
    case waylandCopiesUnseen
    case accessibilityMissing

    // What can be synced.
    case localNetworkDenied
    case networkUnseen(reason: String)
    case notPublished(reason: String)
    /// Nothing failed, and yet this device's record is not out there.
    case notVisible
    case listenerFailed(reason: String)
    case rosterUnreadable(reason: String)
    /// `clearedBy` is the command that drops the warning, on a surface that has
    /// no button for it.
    case oneSidedPairing(name: String, clearedBy: String? = nil)
    case pairingRefused(name: String)
    case peersSilent([String], remedy: String)
    case portTaken(use: String, wanted: Int, bound: Int)
    case peersAbsent([String])
    case clockNotSet

    /// `found`, most serious first: what stops recording, then the rest, each in
    /// the order it was found.
    public static func ranked(_ found: [DiagnosticsProblem]) -> [DiagnosticsProblem] {
        found.filter(\.isBlocking) + found.filter { !$0.isBlocking }
    }

    /// The one problem worth a menu bar badge on the Mac, or nil: three
    /// warnings at once say nothing about which to fix first.
    ///
    /// - Parameters:
    ///   - storage: Where history is being kept.
    ///   - clipboardStatus: Whether the clipboard can be read.
    ///   - pasteBack: Whether pasting back is set up.
    /// - Returns: The most serious problem, or nil when there is none.
    public static func primary(
        storage: DiagnosticsSnapshot.Storage,
        clipboardStatus: ClipboardStatus,
        pasteBack: PasteBackStatus
    ) -> DiagnosticsProblem? {
        if case .inMemory = storage { return .storageUnavailable }
        if clipboardStatus == .blocked { return .clipboardAccessDenied }
        return pasteBack.isSettled ? nil : .accessibilityMissing
    }

    /// Whether nothing new is being recorded while this stands.
    public var isBlocking: Bool {
        switch self {
        case .storageUnavailable, .clipboardSessionUnsupported, .clipboardNeedsShellExtension,
            .clipboardNotWatched, .clipboardAccessDenied:
            true
        case .storageUnreadable, .waylandCopiesUnseen, .accessibilityMissing, .localNetworkDenied,
            .networkUnseen, .notPublished, .notVisible, .listenerFailed, .rosterUnreadable,
            .oneSidedPairing, .pairingRefused, .peersSilent, .portTaken, .peersAbsent, .clockNotSet:
            false
        }
    }

    /// The whole story in one paragraph, the error's own words included.
    public var detail: String {
        [summary, reason.map { "Reason: \($0)\($0.hasSuffix(".") ? "" : ".")" }, remedy]
            .compactMap(\.self).joined(separator: " ")
    }

    private var reason: String? {
        switch self {
        case .storageUnreadable(let reason), .networkUnseen(let reason), .notPublished(let reason),
            .listenerFailed(let reason), .rosterUnreadable(let reason):
            reason
        default: nil
        }
    }
}
