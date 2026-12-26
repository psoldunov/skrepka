import SkrepkaIPC
import SkrepkaRules

/// The Sync pane's "Sync files up to" drop-down: the limits offered, the one in
/// force, and whether it can be changed from here.
public struct FileLimitState: Sendable, Hashable {
    public let choice: HistoryPaneState.Choice
    public let isEnabled: Bool

    /// As the daemon says — or as the user last put it while that change is on
    /// its way.
    ///
    /// Not tied to the sharing switch: the limit also decides what a copy keeps
    /// of its files here, so it stays settable with sharing off.
    ///
    /// - Parameter model: What the Settings window knows about the daemon.
    public init(_ model: PreferencesModel) {
        guard let document = model.document else {
            choice = .unknown
            isEnabled = false
            return
        }
        let wanted = model.inFlight.last { $0.maximumFileSyncBytes != nil }?.maximumFileSyncBytes
        choice = HistoryPaneState.Choice(.fileBytes, current: wanted ?? document.fileSync.maximumBytes)
        isEnabled = model.isEditable
    }
}
