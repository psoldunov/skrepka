import Foundation

/// The pairing window and every proposal in progress: who may ask, what is
/// waiting, and what each answer releases.
///
/// Every step is one synchronous change, so a proposal is always either on the
/// desk and answerable or gone and refused.
struct PairingDesk {
    struct Window {
        let id = UUID()
        var closesAt: Date
        /// ``closesAt`` on the clock its timer runs by.
        var end: ContinuousClock.Instant
    }

    /// One proposal, and what has to be released when it leaves the desk.
    struct Entry {
        enum Side {
            /// The responder of the exchange `exchange` is parked on `reply`.
            case incoming(reply: CheckedContinuation<Bool, Never>, exchange: UUID)
            /// `dial` ends at its limit, or as soon as it is cancelled. `call`
            /// is the connection under it, and says how that really ended.
            case outgoing(
                dial: Task<PairingProposal, any Error>, call: Task<PairingProposal, any Error>)
        }

        let id: SyncProposal.ID
        let deviceID: SyncDeviceID
        let side: Side
        /// Nil until there is a code to show.
        var shown: SyncProposal?
        /// What accepting trusts. Nil until the other device's user has agreed.
        var record: PairedPeer?
    }

    let prompts: SyncPolicy.Prompts
    private(set) var window: Window?
    private var entries: [Entry] = []

    init(prompts: SyncPolicy.Prompts) {
        self.prompts = prompts
    }

    // MARK: - Proposals

    /// Whether there is room for a proposal between this device and `peer`.
    func hasRoom(for peer: SyncDeviceID) -> Bool {
        switch prompts {
        case .oneAtATime: entries.isEmpty
        case .onePerPeer: !entries.contains { $0.deviceID == peer }
        }
    }

    /// The proposal this device made to `peer` that only its own user has left
    /// to answer.
    func unansweredOffer(to peer: SyncDeviceID) -> SyncProposal? {
        entries.lazy.compactMap(\.shown)
            .first { $0.deviceID == peer && $0.direction == .outgoing && $0.stage == .awaitingAnswer }
    }

    subscript(id: SyncProposal.ID) -> Entry? {
        entries.first { $0.id == id }
    }

    mutating func place(_ entry: Entry) {
        entries.append(entry)
    }

    /// Changes a proposal still on the desk, and does nothing to one that left.
    mutating func update(_ id: SyncProposal.ID, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[index])
    }

    /// Removes a proposal for whoever is about to answer or refuse it.
    mutating func take(_ id: SyncProposal.ID) -> Entry? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        return entries.remove(at: index)
    }

    /// What a caller may show, oldest first. An incoming proposal expires with
    /// its window at the latest.
    var proposals: [SyncProposal] {
        entries.compactMap { entry in
            guard var proposal = entry.shown else { return nil }
            if proposal.direction == .incoming, let closesAt = window?.closesAt {
                proposal.expiresAt = min(proposal.expiresAt ?? closesAt, closesAt)
            }
            return proposal
        }
    }

    /// Removes this device's own offer to `peer`, for a proposal from that peer
    /// to take its place. Never another incoming one: that would swap the code
    /// under the user.
    mutating func takeOffer(to peer: SyncDeviceID) -> Entry? {
        takeAll { entry in
            if case .outgoing = entry.side { entry.deviceID == peer } else { false }
        }.first
    }

    // MARK: - The window

    /// Opens a window that lasts `duration`, or makes the open one last that
    /// long if it would have closed sooner.
    mutating func openWindow(for duration: Duration) -> Window {
        let asked = Window(
            closesAt: Date().addingTimeInterval(duration / .seconds(1)),
            end: .now.advanced(by: duration)
        )
        var window = window ?? asked
        if asked.end > window.end { (window.closesAt, window.end) = (asked.closesAt, asked.end) }
        self.window = window
        return window
    }

    /// Closes the window.
    ///
    /// - Returns: the proposals that came through it, to be refused.
    mutating func closeWindow() -> [Entry] {
        window = nil
        return takeAll { entry in
            if case .incoming = entry.side { true } else { false }
        }
    }

    /// Removes every proposal `isTaken` picks.
    mutating func takeAll(where isTaken: (Entry) -> Bool = { _ in true }) -> [Entry] {
        let taken = entries.filter(isTaken)
        entries.removeAll(where: isTaken)
        return taken
    }
}
