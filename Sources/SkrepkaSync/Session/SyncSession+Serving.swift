import Foundation

/// Answering the connections other devices make.
extension SyncSession {
    /// Answers everything `server` accepts, each in a task of its own, until it
    /// is stopped.
    func serveConnections(from server: SyncServer, stack id: SyncStack.ID, window: UUID?) {
        Task { [weak self] in
            while let connection = await server.nextConnection() {
                await self?.serve(connection, stack: id, window: window)
            }
        }
    }

    /// Answers one connection until the peer goes.
    ///
    /// - Parameter window: the pairing window it came through, or nil for the
    ///   pinned listener, where nobody has anything to pair.
    private func serve(_ connection: SyncConnection, stack id: SyncStack.ID, window: UUID?) {
        guard let runtime = running(id)?.runtime else { return }
        let exchange = UUID()
        let peer = connection.peerDeviceID
        let responder = SyncResponder(
            connection: connection,
            session: runtime.pairing,
            trust: runtime.trust,
            store: runtime.store,
            confirmPairing: { [weak self] proposal in
                guard let window else { return false }
                return await self?.ask(proposal, over: connection, exchange: exchange, window: window)
                    ?? false
            },
            onLivePush: { [weak self] in await self?.pushArrived($0, inline: $1, from: peer, stack: id) },
            onPushWithoutBytes: { [weak self] in await self?.fetchPush($1, from: $0, stack: id) },
            fileSync: runtime.fileSync
        )
        let serving = Task { try await responder.serve() }
        update(id) {
            $0.exchanges[exchange] = serving
            if window == nil { $0.activity[peer, default: PeerActivity()].hasDialledIn = true }
        }
        if window == nil, let link = running(id)?.links[peer] {
            Task { await link.retryNow() }
        }
        announce()
        Task { [weak self, log] in
            if case .failure(let error) = await serving.result { log("A peer connection ended: \(error)") }
            await connection.close()
            await self?.update(id) { $0.exchanges[exchange] = nil }
        }
    }
}
