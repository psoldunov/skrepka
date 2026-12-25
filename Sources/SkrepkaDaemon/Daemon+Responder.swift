import SkrepkaLinuxPlatform
import SkrepkaSync

extension Daemon {
    /// Who answers for this device on the network, and what is wrong with that.
    func responder(_ state: SyncState) async -> (name: String, problem: String?) {
        guard !isSyncLockedOff else { return ("off", "sync is turned off with --no-sync") }
        guard settings.sync.enabled else { return ("off", "sync is turned off in the settings") }
        guard state.isOn else { return ("none", "sync is not running") }
        let problem = state.problems.lazy.compactMap(\.responderError).first.map(String.init(describing:))
        guard let discovery else { return (problem == nil ? "avahi" : "none", problem) }
        return (await discovery.isSelfPublishing ? Self.selfPublishingLabel : "avahi", problem)
    }

    /// Named as the responder rather than as a problem: the device is
    /// published, and peers can find it.
    static let selfPublishingLabel =
        "avahi for browsing, skrepkad for publishing (avahi's publishing is disabled on this system)"
}
