import Foundation
import SkrepkaSync

/// What ``ProbeCommands`` asks of the running peer.
extension ProbePeer {
    /// This device's identity, which every clipping it records is stamped with.
    func localDeviceID() async throws -> SyncDeviceID {
        guard let deviceID = await session.state.deviceID else { throw SyncSessionError.off }
        return deviceID
    }

    /// Paired devices and what each link is doing, then the devices in sight.
    func peerLines() async -> [String] {
        let peers = await session.state.peers.sorted { $0.id < $1.id }
        let paired = peers.filter { $0.paired != nil }.map { peer in
            "  paired  \(peer.id.fingerprint)  \(peer.name) (\(peer.platform.rawValue))  "
                + "live push: \(peer.livePush.choice.rawValue)  — \(Self.describe(peer.activity))"
        }
        let seen = peers.filter { $0.paired == nil }.map { peer in
            let pairable =
                peer.sighting?.advertisement.pairingPort
                .map { "pairable on \($0)" } ?? "not accepting pairings"
            return "  seen    \(peer.id.fingerprint)  \(peer.name) (\(peer.platform.rawValue))  — \(pairable)"
        }
        return paired + seen
    }

    /// The link's status, and for a failure the error itself: this is a test
    /// tool, and the runbook tells a refused certificate from a timeout by it.
    private static func describe(_ activity: PeerActivity) -> String {
        guard case .failed(let error) = activity.link else { return "\(activity.linkStatus)" }
        return "\(activity.linkStatus): \(error)"
    }

    /// Pairs with a device at an address given by hand, for a network with no
    /// mDNS.
    ///
    /// The device is named as well as addressed: whoever answers there has to
    /// present that device's certificate, as it would had it been discovered.
    func connect(
        to deviceID: SyncDeviceID,
        at host: String,
        pairingPort: UInt16,
        syncPort: UInt16
    ) async throws -> String {
        guard try await deviceID != localDeviceID() else { throw ProbeError.ownDevice }
        await addresses.place(deviceID, at: host, syncPort: syncPort, pairingPort: pairingPort)
        for await state in await session.states() {
            guard let peer = state.peers.first(where: { $0.id == deviceID }),
                peer.sighting?.advertisement.pairingPort == pairingPort
            else { continue }
            return try await pair(with: peer)
        }
        throw SyncSessionError.off
    }

    /// Points an already-paired peer at an address, for a network with no mDNS.
    func setAddress(of prefix: String, host: String, port: UInt16) async throws -> String {
        let peer = try await peer(startingWith: prefix)
        await addresses.place(peer.id, at: host, syncPort: port, pairingPort: nil)
        return "\(peer.id.fingerprint) is at \(host):\(port)"
    }

    /// Pairs with a device in sight.
    func pair(with prefix: String) async throws -> String {
        try await pair(with: try await peer(startingWith: prefix))
    }

    /// Asks a device to pair and accepts for this side.
    ///
    /// The code is printed rather than compared here. This peer has no screen
    /// and no user; the operator reads it beside the other machine's, which is
    /// the reason this binary is a test tool rather than a product.
    private func pair(with peer: SyncPeer) async throws -> String {
        let proposal = try await session.pair(peer.id)
        try await session.answer(proposal.id, accept: true)
        return """
            paired with \(proposal.name) (\(proposal.deviceID.fingerprint))
            code was \(proposal.code) — it had to match the other screen
            """
    }

    /// The operator's answer to the pairing on screen.
    func answerPairing(_ accepted: Bool) async throws -> String {
        guard let printed, await session.state.proposals.contains(where: { $0.id == printed })
        else { return "nothing is waiting to be paired" }
        try await session.answer(printed, accept: accepted)
        return accepted ? "paired" : "refused"
    }

    func unpair(_ prefix: String) async throws -> String {
        let peer = try await peer(startingWith: prefix)
        try await session.unpair(peer.id)
        return "forgot \(peer.id.fingerprint)"
    }

    func resync() async -> String {
        "asked \(await session.resync()) link(s) to sync now"
    }

    /// Records a clipping, and offers it as a copy made here.
    ///
    /// - Returns: whether it is new to the store.
    func add(_ meta: SyncClipMeta, payloads: [RepresentationKey: Data]) async throws -> Bool {
        let copy = await session.copied(meta.contentHash)
        let isNew = try await store.add(meta, payloads: payloads)
        await copy.offer { _ in (meta, payloads) }
        return isNew
    }

    private func peer(startingWith prefix: String) async throws -> SyncPeer {
        guard let peer = await session.state.peers.first(where: { $0.id.hex.hasPrefix(prefix) })
        else { throw ProbeError.noSuchDevice(prefix) }
        return peer
    }
}
