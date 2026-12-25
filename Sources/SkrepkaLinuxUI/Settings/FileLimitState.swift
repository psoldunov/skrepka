import SkrepkaIPC
import SkrepkaRules

/// The Sync pane's "Sync files up to" drop-down: the limits offered, the one in
/// force, and whether it can be changed from here.
public struct FileLimitState: Sendable, Hashable {
    public let choice: HistoryPaneState.Choice
    public let isEnabled: Bool

    /// As the daemon says — or as the user last put it while that change is on
    /// its way.
    public init(_ model: PreferencesModel) {
        guard let document = model.document else {
            choice = .unknown
            isEnabled = false
            return
        }
        let wanted = model.inFlight.last { $0.maximumFileSyncBytes != nil }?.maximumFileSyncBytes
        choice = HistoryPaneState.Choice(.fileBytes, current: wanted ?? document.fileSync.maximumBytes)
        // Not tied to the sharing switch: the limit also decides what a copy
        // keeps of its files here, so it stays settable with sharing off. Tied
        // to the daemon's version: one older than 5 reads a document without
        // the limit as the default, and would ignore a change to it.
        isEnabled = model.isEditable && document.version >= Self.minimumDaemonVersion
    }

    /// The first interface version whose daemon knows the limit.
    static let minimumDaemonVersion: UInt32 = 5
}
