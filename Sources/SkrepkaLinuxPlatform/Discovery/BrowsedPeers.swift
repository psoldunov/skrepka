import SkrepkaSync

/// Where avahi's service browser has reported each peer, and what its next
/// report means to whoever follows the browse.
///
/// avahi reports one peer once per interface and protocol, and withdraws it the
/// same way. Peers are told apart by instance name alone, as in
/// `AvahiDiscovery+RecordWatch.swift`.
struct BrowsedPeers: Sendable {
    /// The reports that stand, oldest first, by instance name. Never empty.
    private var reports: [String: [AvahiSignals.BrowseItem]] = [:]
    /// Peers an earlier browser reported and this one has not, by instance name.
    private var unconfirmed: [String: DiscoveredPeer] = [:]

    /// The peer called `name` as its oldest standing report has it, or nil once
    /// none is left.
    func peer(named name: String) -> DiscoveredPeer? {
        reports[name]?.first?.peer
    }

    /// The report to resolve `peer` by: its own while that stands, else the
    /// oldest that does. `peer` itself once none is left.
    func standing(_ peer: DiscoveredPeer) -> DiscoveredPeer {
        let standing = (reports[peer.instanceName] ?? []).map(\.peer)
        if standing.contains(where: { $0.interfaceIndex == peer.interfaceIndex }) { return peer }
        return standing.first ?? peer
    }

    /// The browser reported a peer on one interface and protocol.
    mutating func arrived(_ item: AvahiSignals.BrowseItem) -> [DiscoveryEvent] {
        unconfirmed[item.name] = nil
        if reports[item.name]?.contains(item) != true { reports[item.name, default: []].append(item) }
        return [.appeared(item.peer)]
    }

    /// The browser withdrew a peer from one interface and protocol.
    ///
    /// It is gone with its last report. Until then the others are said again,
    /// because resolving is pinned to an interface and the caller may hold the
    /// one that went.
    mutating func left(_ item: AvahiSignals.BrowseItem) -> [DiscoveryEvent] {
        let standing = (reports[item.name] ?? []).filter { $0 != item }
        reports[item.name] = standing.isEmpty ? nil : standing
        return standing.isEmpty ? [.disappeared(item.peer)] : standing.map { .appeared($0.peer) }
    }

    /// The browser is gone, and a new one is about to report everything afresh.
    mutating func startAgain() {
        for (name, standing) in reports { unconfirmed[name] = standing.first?.peer }
        reports = [:]
    }

    /// The browser has reported everything it could find at first, so what an
    /// earlier one reported and this one did not is gone.
    mutating func enumerated() -> [DiscoveryEvent] {
        defer { unconfirmed = [:] }
        return unconfirmed.values.map { .disappeared($0) }
    }
}
