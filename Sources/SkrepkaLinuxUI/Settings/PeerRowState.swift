import Foundation
import SkrepkaIPC
import SkrepkaRules

/// One device in the Devices list, as the row draws it.
///
public struct PeerRowState: Sendable, Hashable {
    public enum Action: Sendable, Hashable {
        /// A device on the network and not paired.
        case pair(isEnabled: Bool)
        case unpair(isEnabled: Bool)

        public var isEnabled: Bool {
            switch self {
            case .pair(let isEnabled), .unpair(let isEnabled): isEnabled
            }
        }
    }

    /// The per-device switch, for paired devices only.
    public struct LivePush: Sendable, Hashable {
        public let isOn: Bool
        public let isEnabled: Bool
        public let explanation: String
    }

    /// The device's full hex ID.
    public let id: String
    public let title: String
    public let subtitle: String
    public let platform: String
    public let action: Action
    public let livePush: LivePush?

    /// - Parameter canAct: Whether the window can send anything at all right
    ///   now — the daemon answered, sync is on, and no pairing is on screen.
    init(_ peer: PeerDocument, model: SyncModel, canAct: Bool, now: Date) {
        id = peer.deviceID
        title = peer.name ?? peer.fingerprint
        platform = SyncText.platform(peer.platform)
        subtitle = peer.status(now: now).sentence
        if peer.isPaired {
            let unpairing = model.isInFlight(.unpair(deviceID: peer.deviceID))
            action = .unpair(isEnabled: canAct && !unpairing)
            livePush = Self.livePush(peer, model: model, canAct: canAct)
        } else {
            // Not accepting means the dial would be refused, so the button
            // says so by being disabled rather than by failing.
            action = .pair(isEnabled: canAct && peer.isAcceptingPairing)
            livePush = nil
        }
    }

    // MARK: - Live push

    private static func livePush(_ peer: PeerDocument, model: SyncModel, canAct: Bool) -> LivePush {
        // A switch the user just flipped keeps the position they gave it until
        // the daemon has answered, rather than snapping back on the next poll —
        // the latest flip, if they flipped it again meanwhile. It stays
        // enabled while the change is on its way: GTK takes keyboard focus
        // from a widget it disables, and the link sends flips in order, so a
        // second one needs no guarding against.
        let pending = model.inFlight.last { action in
            guard case .setLivePush(let deviceID, _) = action else { return false }
            return deviceID == peer.deviceID
        }
        guard let recorded = peer.livePushChoice else {
            // A daemon from before interface version 2 has no member to set it.
            return LivePush(
                isOn: peer.livePush,
                isEnabled: false,
                explanation: "This daemon is too old to change this here — update skrepkad."
            )
        }
        let isOn: Bool
        let isChosen: Bool
        if case .setLivePush(_, let wanted)? = pending {
            // A flip on its way is a choice the user has made, whatever the
            // document still says, and the sentence describes that one.
            isOn = wanted
            isChosen = true
        } else {
            isOn = peer.livePush
            isChosen = recorded != PeerDocument.LivePushChoiceName.followsPlatformDefault
        }
        // `.on` for a reason a newer daemon invented: it claims nothing about why.
        let reason = peer.livePushDefault.flatMap(LivePushDefault.init(rawValue:)) ?? .on
        return LivePush(
            isOn: isOn,
            isEnabled: canAct,
            explanation: reason.explanation(isOn: isOn, isChosen: isChosen)
        )
    }
}
