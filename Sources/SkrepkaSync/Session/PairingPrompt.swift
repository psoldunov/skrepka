/// The one pairing proposal in front of the user.
///
/// A proposal leaves ``SyncState/proposals`` the moment it ends. This keeps it
/// until the user has closed it, so a sheet never vanishes mid-comparison
/// without saying why.
public struct PairingPrompt: Sendable {
    /// Why a proposal the user had not answered is over.
    public enum Ending: Sendable, Hashable {
        /// Its window closed or the peer hung up.
        case withdrawn
        case failed(reason: String)
    }

    /// What to show, or nil for nothing.
    public private(set) var proposal: SyncProposal?
    /// Nil while ``proposal`` can still be answered.
    public private(set) var ending: Ending?

    /// The proposal closed last, which a state sent before the session heard
    /// about it may still hold.
    private var closed: SyncProposal.ID?

    public init() {}

    /// Whether the user may accept yet.
    public var canAccept: Bool { ending == nil && proposal?.stage == .awaitingAnswer }

    /// Takes in the newest state. Turning sync off ends a proposal without a
    /// word, since the user did that.
    public mutating func follow(_ state: SyncState) {
        guard state.isOn else {
            (proposal, ending) = (nil, nil)
            return
        }
        guard let next = state.proposals.first(where: { $0.id != closed }) else {
            if proposal != nil { ending = ending ?? .withdrawn }
            return
        }
        guard next.id != proposal?.id || ending == nil else { return }
        (proposal, ending) = (next, nil)
    }

    /// Ends the proposal this device made to `deviceID`.
    ///
    /// - Returns: false when it is not the one on screen, so that the reason
    ///   has to be shown elsewhere.
    public mutating func fail(_ deviceID: SyncDeviceID, because reason: String) -> Bool {
        guard let proposal, proposal.deviceID == deviceID, proposal.direction == .outgoing else {
            return false
        }
        ending = .failed(reason: reason)
        return true
    }

    /// Takes the proposal off screen, answered or read.
    ///
    /// - Returns: the proposal if it still wants an answer.
    public mutating func close() -> SyncProposal? {
        let answerable = ending == nil ? proposal : nil
        closed = proposal?.id ?? closed
        (proposal, ending) = (nil, nil)
        return answerable
    }
}
