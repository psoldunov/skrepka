import Foundation

/// One dial to a device nobody here has approved yet: resolves it, connects,
/// and asks its user.
struct PairingDial: Sendable {
    let peer: SyncDeviceID
    let runtime: SyncRuntime
    let resolve: @Sendable () async throws -> ResolvedPeer
    /// Given the code to put on screen, before the peer is asked anything.
    ///
    /// Early, because this side can already derive it: a user left looking at
    /// nothing while the other one compares is a user who clicks through.
    let show: @Sendable (String) async -> Void

    /// Runs the exchange and closes the connection, whichever way it ends.
    ///
    /// Cancelling closes it too, so a peer whose user answers afterwards finds
    /// nobody there and takes its own record back.
    ///
    /// - Returns: what this device's user has left to answer.
    func run() async throws -> PairingProposal {
        let connection = try await connect(to: try await resolve())
        return try await withTaskCancellationHandler {
            do {
                let proposal = try await ask(over: connection)
                await connection.close()
                return proposal
            } catch {
                await connection.close()
                throw error
            }
        } onCancel: {
            Task { await connection.close() }
        }
    }

    /// Whether a peer that was asked may have recorded this device, going by
    /// how ``run()`` ended.
    ///
    /// It saves the pairing before it confirms, and takes it back when the
    /// confirmation cannot be sent. So a connection it said goodbye on without
    /// confirming left nothing behind.
    static func mayBeRecorded(after outcome: Result<PairingProposal, any Error>) -> Bool {
        switch outcome {
        case .success: true
        case .failure(is CancellationError), .failure(PairingError.rejectedByPeer),
            .failure(SyncProtocolError.connectionClosed):
            false
        case .failure: true
        }
    }

    /// Dials the pairing port the peer advertises now rather than when it was
    /// first seen, so a window that reopened on another port is still reached.
    private func connect(to resolved: ResolvedPeer) async throws -> SyncConnection {
        guard let port = resolved.advertisement.pairingPort else {
            throw SyncSessionError.notAcceptingPairing
        }
        do {
            return try await SyncClient.connect(
                host: resolved.host,
                port: Int(port),
                identity: runtime.certificate,
                policy: .pairing,
                group: runtime.group
            )
        } catch {
            guard let failure = DialFailure(error) else { throw error }
            throw SyncSessionError.unreachable(
                failure, pairingPort: Int(port), syncPort: Int(resolved.port))
        }
    }

    /// Checks the certificate against the device that was picked, shows the
    /// code derived from it, and waits for the peer's user.
    private func ask(over connection: SyncConnection) async throws -> PairingProposal {
        let initiator = try SyncInitiator(
            connection: connection,
            session: runtime.pairing,
            trust: runtime.trust,
            expecting: peer
        )
        let pairedAt = Date()
        let peerKey = try DeviceCertificate.publicKeyBytes(
            fromCertificateDER: connection.peerCertificateDER)
        await show(
            ShortAuthString.derive(
                publicKeys: [runtime.certificate.publicKeyBytes, peerKey], pairedAt: pairedAt))
        try Task.checkCancellation()
        return try await initiator.pair(at: pairedAt)
    }
}
