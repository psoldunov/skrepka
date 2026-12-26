import Foundation

/// First contact, from either side.
extension SyncSession {
    // MARK: - The window

    /// Lets a device that has never paired with this one connect, for
    /// `duration`. An open window is extended, never shortened; it closes by
    /// itself as soon as a device has paired.
    ///
    /// - Throws: ``SyncSessionError/off``, or why the listener could not bind.
    public func openPairing(for duration: Duration) async throws -> PairingWindow {
        guard stack != nil else { throw SyncSessionError.off }
        let window = desk.openWindow(for: duration)
        Task { [weak self] in
            try? await Task.sleep(until: window.end, clock: .continuous)
            await self?.windowEnded(window.id)
        }
        await converge()
        if let open = openWindow { return open }
        guard let stack else { throw SyncSessionError.off }
        throw stack.listenerFailure ?? CancellationError()
    }

    /// Closes the window and refuses every proposal that came through it.
    public func closePairing() async {
        closeWindow()
        announce()
        await converge()
    }

    /// Closes a window whose time is up, unless it was extended since.
    private func windowEnded(_ id: UUID) async {
        guard let window = desk.window, window.id == id, window.end <= .now else { return }
        await closePairing()
    }

    func closeWindow() {
        for entry in desk.closeWindow() { refuse(entry) }
    }

    // MARK: - Asking a peer

    /// Dials a device in sight and asks its user to pair.
    ///
    /// The proposal is in ``SyncState/proposals`` with its code as soon as the
    /// connection is up; this returns once the other user has accepted and
    /// ``answer(_:accept:)`` is all that is left. Asking again before that
    /// answer returns the same proposal.
    ///
    /// - Throws: ``SyncSessionError``, or the ``PairingError``,
    ///   ``SyncTLSError`` or ``DiscoveryError`` that ended it. The connection
    ///   is closed in every case.
    public func pair(_ deviceID: SyncDeviceID) async throws -> SyncProposal {
        if let offer = desk.unansweredOffer(to: deviceID) { return offer }
        guard let stack else { throw SyncSessionError.off }
        guard let sighting = stack.network.sightings[deviceID] else { throw SyncSessionError.notVisible }
        guard sighting.advertisement.isAcceptingPairing else { throw SyncSessionError.notAcceptingPairing }
        guard desk.hasRoom(for: deviceID) else { throw SyncSessionError.busy }

        let id = UUID()
        let call = call(sighting, as: id, in: stack)
        let dial = Task { [limit = policy.pairingLimit] in
            try await Deadline.run(limit, expiry: SyncSessionError.timedOut) {
                try await withTaskCancellationHandler {
                    try await call.value
                } onCancel: {
                    call.cancel()
                }
            }
        }
        desk.place(
            PairingDesk.Entry(id: id, deviceID: deviceID, side: .outgoing(dial: dial, call: call)))
        do {
            let proposal = try await dial.value
            return try present(id, trusting: proposal.peer)
        } catch {
            throw pairingEnded(id, by: error)
        }
    }

    /// Starts the dial. It cannot touch the desk before the caller suspends.
    private func call(
        _ sighting: PeerSighting,
        as id: SyncProposal.ID,
        in stack: SyncStack
    ) -> Task<PairingProposal, any Error> {
        let deviceID = sighting.advertisement.deviceID
        let dial = PairingDial(
            peer: deviceID,
            runtime: stack.runtime,
            resolve: { [presence = stack.presence] in try await presence.resolve(deviceID) },
            show: { [weak self] in await self?.show($0, of: sighting, as: id) }
        )
        return Task { try await dial.run() }
    }

    private func show(_ code: String, of sighting: PeerSighting, as id: SyncProposal.ID) {
        desk.update(id) {
            $0.shown = SyncProposal(
                id: id,
                deviceID: sighting.advertisement.deviceID,
                name: sighting.name,
                platform: sighting.advertisement.platform,
                code: code,
                direction: .outgoing,
                stage: .waitingForPeer
            )
        }
        announce()
    }

    /// Hands an outgoing proposal the peer has accepted to this device's user.
    private func present(_ id: SyncProposal.ID, trusting peer: PairedPeer) throws -> SyncProposal {
        let expiresAt = refuseLater(id)
        desk.update(id) {
            $0.record = peer
            $0.shown?.stage = .awaitingAnswer
            $0.shown?.expiresAt = expiresAt
        }
        announce()
        guard let shown = desk[id]?.shown else { throw SyncSessionError.proposalGone }
        return shown
    }

    /// Clears up after an outgoing pairing that failed.
    ///
    /// - Returns: the error its caller gets. A proposal that had already left
    ///   the desk was ended from here, whatever its dial went on to report.
    private func pairingEnded(_ id: SyncProposal.ID, by error: any Error) -> any Error {
        guard let entry = desk.take(id) else {
            return stack == nil ? SyncSessionError.off : SyncSessionError.proposalGone
        }
        noteOneSided(entry)
        announce()
        log("Pairing with \(entry.deviceID.fingerprint) failed: \(error)")
        return error
    }

    // MARK: - Being asked

    /// Puts a peer's proposal in front of the user and waits for the answer.
    ///
    /// Replaces an offer this device made to the same peer. Refused at once
    /// when the window it came through has closed or another incoming proposal
    /// is in its place, so what a user is reading never changes under them.
    /// Refused later when time runs out or the peer hangs up.
    func ask(
        _ proposal: PairingProposal,
        over connection: SyncConnection,
        exchange: UUID,
        window: UUID
    ) async -> Bool {
        let peer = proposal.peer
        guard desk.window?.id == window else { return false }
        if let offer = desk.takeOffer(to: peer.deviceID) {
            refuse(offer)
            noteOneSided(offer)
        }
        guard desk.hasRoom(for: peer.deviceID) else { return false }
        let id = UUID()
        let shown = SyncProposal(
            id: id,
            deviceID: peer.deviceID,
            name: peer.deviceName,
            platform: peer.platform,
            code: proposal.shortAuthenticationString,
            direction: .incoming,
            stage: .awaitingAnswer,
            expiresAt: refuseLater(id)
        )
        Task { [weak self] in
            await connection.closed()
            await self?.lapse(id)
        }
        return await withCheckedContinuation { reply in
            desk.place(
                PairingDesk.Entry(
                    id: id,
                    deviceID: peer.deviceID,
                    side: .incoming(reply: reply, exchange: exchange),
                    shown: shown,
                    record: peer
                )
            )
            announce()
        }
    }

    // MARK: - The answer

    /// Answers a proposal, once.
    ///
    /// Accepting returns when the pairing is saved and, for an incoming one,
    /// the other device has been told. Refusing an outgoing proposal is allowed
    /// before the other user has decided, and hangs up on them. It raises no
    /// ``SyncProblem/oneSidedPairing(_:name:)``, unlike an offer nobody here
    /// answered: whoever refuses knows this device is not paired.
    ///
    /// - Throws: ``SyncSessionError/proposalGone``,
    ///   ``SyncSessionError/peerHasNotAnswered``, or
    ///   ``SyncSessionError/notRecorded(_:)`` with neither device paired here.
    public func answer(_ id: SyncProposal.ID, accept: Bool) async throws {
        guard let entry = desk[id] else { throw SyncSessionError.proposalGone }
        guard accept else {
            _ = desk.take(id)
            refuse(entry)
            return announce()
        }
        guard entry.record != nil else { throw SyncSessionError.peerHasNotAnswered }
        try await inTurn { try await $0.accept(id) }.get()
        await converge()
    }

    /// Saves a pairing and adds it to the roster, in a turn of its own, so that
    /// an unpair comes wholly before or wholly after.
    ///
    /// The proposal stays on the desk until here. While it is there its window
    /// is open, and so is the listener its confirmation goes out through.
    private func accept(_ id: SyncProposal.ID) async throws {
        guard let entry = desk.take(id), let peer = entry.record else {
            throw SyncSessionError.proposalGone
        }
        announce()
        do {
            try await commit(entry, trusting: peer)
        } catch {
            noteOneSided(entry)
            announce()
            log("Cannot record \(peer.deviceID.fingerprint) as paired: \(error)")
            throw SyncSessionError.notRecorded(error)
        }
        let previous = stack?.links.removeValue(forKey: peer.deviceID)
        stack?.activity[peer.deviceID] = nil
        await previous?.stop()
        roster?.add(peer)
        oneSided[peer.deviceID] = nil
        closeWindow()
    }

    /// Saves an accepted pairing. The responder of an incoming one saves it
    /// itself, between this answer and its confirmation, and takes it back if
    /// that cannot be sent.
    private func commit(_ entry: PairingDesk.Entry, trusting peer: PairedPeer) async throws {
        switch entry.side {
        case .outgoing:
            try await trust.savePairedPeer(peer)
        case .incoming(let reply, let exchange):
            let answering = letFinish(exchange)
            reply.resume(returning: true)
            try await answering?.value
        }
    }

    /// Refuses a proposal this device's user never answered, if it is still
    /// waiting.
    private func lapse(_ id: SyncProposal.ID) {
        guard let entry = desk.take(id) else { return }
        refuse(entry)
        noteOneSided(entry)
        announce()
    }

    /// Releases whatever was waiting on a proposal taken off the desk.
    func refuse(_ entry: PairingDesk.Entry) {
        switch entry.side {
        case .incoming(let reply, let exchange):
            letFinish(exchange)
            reply.resume(returning: false)
        case .outgoing(let dial, _):
            dial.cancel()
        }
    }

    /// Lets the exchange behind an answer send it before its listener closes.
    @discardableResult
    private func letFinish(_ exchange: UUID) -> Task<Void, any Error>? {
        guard let answering = stack?.exchanges[exchange] else { return nil }
        stack?.answered.append(answering)
        return answering
    }

    /// Refuses a proposal when ``SyncPolicy/answerLimit`` runs out.
    ///
    /// - Returns: when that is, or nil when it never does.
    private func refuseLater(_ id: SyncProposal.ID) -> Date? {
        guard let limit = policy.answerLimit else { return nil }
        Task { [weak self] in
            try? await Task.sleep(for: limit)
            await self?.lapse(id)
        }
        return Date().addingTimeInterval(limit / .seconds(1))
    }
}
