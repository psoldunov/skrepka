import Foundation
import SkrepkaIPC

/// What ``PickerLink`` tells the controller, on the concurrency pool, for the
/// controller to apply on GTK's loop thread through a ``MainLoopInbox``.
public enum PickerEvent: Sendable {
    /// The first page of the history, newest first, with the total — a
    /// prefetch, or a re-fetch after the history changed.
    case history(HistoryDocument)
    /// The first page of a search's matches, with how many matched, tagged with
    /// the query that asked for it so the controller can drop one that a later
    /// keystroke has already outraced.
    case results(query: String, page: HistoryDocument)
    /// The picture one entry holds, for the row to draw.
    case preview(hash: String, document: PreviewDocument)
    /// Whether choosing an entry pastes it, for the footer and paste gate.
    case settings(pasteAutomatically: Bool)
    /// A copy landed on the clipboard; the picker closes, then may paste — if
    /// `choice` is still the one it awaits.
    case copied(choice: Int, automatically: Bool)
    /// An action was attempted and refused, with a sentence for the footer.
    case failed(String)
    /// The daemon could not be reached, with a headline and a remedy for the
    /// empty state.
    case unreachable(headline: String, detail: String)
    /// How far each arriving entry has got, by content hash, from 0 to 1. The
    /// whole state every time; an entry not named has nothing arriving.
    case transfers([String: Double])
}

extension PickerEvent {
    /// The unreachable event for `error`, phrased for the picker's empty state.
    ///
    /// The app auto-starts the daemon, so a "not running" reads as a transient
    /// "trying to start it" rather than an instruction to run a command — the
    /// picker cannot type it for the user anyway.
    static func unreachable(for error: any Error) -> PickerEvent {
        guard let ipc = error as? IPCError else {
            return .unreachable(headline: "Can't reach Skrepka", detail: String(describing: error))
        }
        if ipc.isDaemonNotRunning {
            return .unreachable(
                headline: "Skrepka's background service isn't running",
                detail: "Trying to start it…"
            )
        }
        return .unreachable(headline: "Can't reach Skrepka", detail: ipc.remedy ?? ipc.description)
    }
}
