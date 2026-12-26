import SkrepkaSync

/// What a device is called wherever the daemon names one to a person, so that
/// a sentence about a peer and the row that lists it agree.
enum PeerLabels {
    /// ``SkrepkaSync/SyncPeer/name``, safe to print: the peer chose it.
    static func name(of peer: SyncPeer) -> String {
        let name = SafeText.oneLine(peer.name, limit: SafeText.nameLimit)
        return name.isEmpty ? peer.id.fingerprint : name
    }

    /// One label per peer, sorted so that a sentence built from them reads the
    /// same each time. Peers that share a name each carry their fingerprint
    /// after it.
    static func labels(for peers: [SyncPeer]) -> [String] {
        let named = peers.map { (id: $0.id, name: name(of: $0)) }
        let uses = Dictionary(named.map { ($0.name, 1) }, uniquingKeysWith: +)
        return named.map { id, name in
            uses[name, default: 0] > 1 ? "\(name) (\(id.fingerprint))" : name
        }
        .sorted()
    }
}
