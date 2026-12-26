import Foundation

/// One local copy, from the moment it was seen to the moment it is ready to
/// offer. Drop it to offer nothing.
public struct CopyTicket: Sendable {
    let id: UUID
    let session: SyncSession

    /// Pushes the copy to every peer that takes live pushes, unless something
    /// newer has been copied or pushed here since, or it came from a peer.
    ///
    /// Returns without waiting for the peers.
    ///
    /// - Parameter prepare: describes the copy as this device, which it is
    ///   given. Called only when there is a peer to push to; nil declines.
    public func offer(
        _ prepare:
            @Sendable (SyncDeviceID) async -> (meta: SyncClipMeta, payloads: [RepresentationKey: Data])?
    ) async {
        await session.offer(id, prepare)
    }
}

/// Live push, both directions, and the gate that stops it looping.
extension SyncSession {
    // MARK: - Sending

    /// Notes a copy made on this device, which supersedes whatever a peer has
    /// pushed and not yet written.
    ///
    /// Call it for every copy as soon as it is seen, before preparing or
    /// storing it, whether or not sync is on.
    ///
    /// - Parameter contentHash: the copy's hash, or nil for one that was
    ///   refused and will not be offered.
    @discardableResult
    public func copied(_ contentHash: String?) -> CopyTicket {
        guard let contentHash else {
            gate.noteUnrecordedCopy()
            return CopyTicket(id: UUID(), session: self)
        }
        return CopyTicket(id: gate.noteDeferredCopy(contentHash), session: self)
    }

    func offer(
        _ ticket: UUID,
        _ prepare:
            @Sendable (SyncDeviceID) async -> (meta: SyncClipMeta, payloads: [RepresentationKey: Data])?
    ) async {
        guard let local = stack?.runtime.deviceID, !receivers.isEmpty,
            let (meta, payloads) = await prepare(local),
            gate.admitDeferredCopy(
                meta.contentHash, ticket: ticket, isConcealed: meta.isConcealed, at: Date())
        else { return }
        guard let id = stack?.id else { return }
        for deviceID in receivers.keys {
            stack?.waiting[deviceID] = (meta, payloads)
            guard stack?.pushing.insert(deviceID).inserted == true else { continue }
            Task { await push(to: deviceID, stack: id) }
        }
    }

    /// Sends one peer the newest copy, then whichever is the newest by the time
    /// that is done, until there is none or the peer no longer takes them.
    private func push(to deviceID: SyncDeviceID, stack id: SyncStack.ID) async {
        while let copy = running(id)?.waiting[deviceID], let link = receivers[deviceID] {
            update(id) { $0.waiting[deviceID] = nil }
            await link.push(copy.meta, payloads: copy.payloads)
        }
        update(id) {
            $0.waiting[deviceID] = nil
            $0.pushing.remove(deviceID)
        }
    }

    /// The links live push is on for. A device just forgotten has a link until
    /// the next pass.
    private var receivers: [SyncDeviceID: PeerLink] {
        (stack?.links ?? [:]).filter { paired[$0.key] != nil && livePush(for: $0.key).isOn }
    }

    // MARK: - Receiving

    /// Takes a push that is already in the history to the clipboard, if its
    /// bytes came with it.
    /// - Parameters:
    ///   - meta: The pushed history row.
    ///   - payloads: The representations carried with the push.
    ///   - sender: The peer that sent the push.
    ///   - id: The active stack that received the push.
    func pushArrived(
        _ meta: SyncClipMeta,
        inline payloads: [RepresentationKey: Data],
        from sender: SyncDeviceID,
        stack id: SyncStack.ID
    ) async {
        guard running(id) != nil else { return }
        guard !payloads.isEmpty else { return }
        gate.noteAwaitingBytes(meta.contentHash, at: Date())
        await handOver(meta, payloads, from: sender, stack: id)
    }

    /// Fetches the bytes of a push too large to carry them, over this device's
    /// own link to the sender: the only connection it may ask on.
    /// - Parameters:
    ///   - meta: The pushed row whose payloads are missing.
    ///   - sender: The paired device offering those payloads.
    ///   - id: The active stack receiving the push.
    func fetchPush(_ meta: SyncClipMeta, from sender: SyncDeviceID, stack id: SyncStack.ID) async {
        guard let link = running(id)?.links[sender] else { return }
        gate.noteAwaitingBytes(meta.contentHash, at: Date())
        await link.fetchPushed(meta)
    }

    /// Puts pushed content on the clipboard unless something newer got there
    /// while it was being prepared, its sender was unpaired, or sync went off.
    /// Preparation receives the original arrival time before this actor suspends,
    /// so platform clipboard guards can reject changes made during payload fetch.
    /// - Parameters:
    ///   - meta: The pushed row.
    ///   - payloads: Its available representations.
    ///   - sender: The paired sender.
    ///   - id: The stack that received the push.
    func handOver(
        _ meta: SyncClipMeta,
        _ payloads: [RepresentationKey: Data],
        from sender: SyncDeviceID,
        stack id: SyncStack.ID
    ) async {
        guard let pairing = paired[sender]?.pairedAt,
            running(id) != nil, !meta.isConcealed, !payloads.isEmpty,
            let arrivedAt = gate.arrival(of: meta.contentHash),
            let write = await clipboard(meta, payloads, arrivedAt),
            running(id) != nil, paired[sender]?.pairedAt == pairing,
            gate.claimFetched(meta.contentHash, at: Date())
        else { return }
        await write()
    }
}
