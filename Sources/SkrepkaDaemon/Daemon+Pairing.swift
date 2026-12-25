import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync

/// Pairing, as a client on the bus drives it.
extension Daemon {
    /// Lets a device that has never paired with this one connect, for
    /// `duration` or ``maximumPairingWindow``, whichever is shorter.
    public func openPairing(for duration: Duration) async throws -> PairingWindowDocument {
        do {
            let window = try await session.openPairing(for: min(duration, Self.maximumPairingWindow))
            return PairingWindowDocument(port: UInt16(window.port), expiresAt: window.closesAt)
        } catch SyncSessionError.off {
            throw PairError.syncIsOff
        }
    }

    public func closePairing() async {
        await session.closePairing()
    }

    /// Asks a device in sight to pair, and answers once its user has agreed.
    ///
    /// The caller then compares the code against the other machine's screen and
    /// calls ``answerPairing(deviceID:accept:)``, which is what completes the
    /// pairing.
    ///
    /// - Throws: ``PairError`` or ``SkrepkaCore/PairingFailure``.
    public func pair(withFingerprint selector: String) async throws -> PairingProposalDocument {
        guard Self.selector(selector) != nil else { throw PairError.noDeviceNamed }
        let state = await session.state
        guard state.isOn else { throw PairError.syncIsOff }
        guard let peer = Self.sighted(matching: selector, in: state.peers) else {
            throw PairError.notOnTheNetwork(selector)
        }
        do {
            return Self.document(try await session.pair(peer.id))
        } catch SyncSessionError.off {
            throw PairError.syncIsOff
        } catch {
            throw PairingFailure(error, pairingWith: PeerLabels.name(of: peer), on: peer.platform)
        }
    }

    /// Answers the proposal waiting between this device and `deviceID`, and
    /// says what that meant.
    public func answerPairing(deviceID: SyncDeviceID, accept: Bool) async -> ActionDocument {
        let subject = deviceID.hex
        guard let proposal = Self.proposal(with: deviceID, in: await session.state) else {
            return .refused("no pairing is waiting for that device", subject: subject)
        }
        do {
            try await session.answer(proposal.id, accept: accept)
        } catch {
            return .refused(Self.failure(error, of: proposal), subject: subject)
        }
        return .succeeded(accept ? "paired" : Self.refusal(of: proposal), subject: subject)
    }

    /// The live proposal a client means when it names a device. There is one
    /// at most: ``SkrepkaSync/SyncPolicy/Prompts/onePerPeer``.
    static func proposal(with deviceID: SyncDeviceID, in state: SyncState) -> SyncProposal? {
        state.proposals.first { $0.deviceID == deviceID }
    }

    /// Clients compare a plain refusal with ``SkrepkaIPC/ActionDocument/refusedDetail``
    /// exactly, so the warning is added only where it applies.
    static func refusal(of proposal: SyncProposal) -> String {
        switch proposal.direction {
        case .incoming: ActionDocument.refusedDetail
        case .outgoing: "\(ActionDocument.refusedDetail). \(oneSidedWarning(proposal))"
        }
    }

    /// The other side records this device the moment its own user accepts.
    private static func oneSidedWarning(_ proposal: SyncProposal) -> String {
        let name = SafeText.oneLine(proposal.name, limit: SafeText.nameLimit)
        return DiagnosticsProblem.oneSidedPairing(name: name).detail
    }

    static func failure(_ error: any Error, of proposal: SyncProposal) -> String {
        switch error {
        case SyncSessionError.notRecorded where proposal.direction == .outgoing:
            "this device could not be recorded as paired. \(oneSidedWarning(proposal))"
        case SyncSessionError.notRecorded(let reason):
            "this device could not be recorded as paired: \(reason)"
        case SyncSessionError.peerHasNotAnswered:
            "the other device has not accepted yet"
        default:
            "that pairing is no longer waiting"
        }
    }

    // MARK: - Telling clients

    /// Every request to pair that arrives, starting with the ones waiting now.
    public func pairingProposals() async -> AsyncStream<PairingProposalDocument> {
        Self.requests(in: await session.states())
    }

    /// The proposals other devices made that still wait for an answer.
    static func waitingRequests(in state: SyncState) -> [SyncProposal] {
        state.proposals.filter { $0.direction == .incoming }
    }

    /// Each proposal another device made, once. One this device made is
    /// ``pair(withFingerprint:)``'s answer instead.
    static func requests(in states: AsyncStream<SyncState>) -> AsyncStream<PairingProposalDocument> {
        let (requests, sink) = AsyncStream<PairingProposalDocument>.makeStream()
        let task = Task {
            var known: Set<SyncProposal.ID> = []
            for await state in states {
                let waiting = waitingRequests(in: state)
                for proposal in waiting where !known.contains(proposal.id) {
                    sink.yield(document(proposal))
                }
                known = Set(waiting.map(\.id))
            }
            sink.finish()
        }
        sink.onTermination = { _ in task.cancel() }
        return requests
    }

    /// - Note: The name is whatever a stranger on the network sent, and it is
    ///   printed into a terminal, so it is sanitised. A bare fingerprint is no
    ///   name at all.
    static func document(_ proposal: SyncProposal) -> PairingProposalDocument {
        let fingerprint = proposal.deviceID.fingerprint
        return PairingProposalDocument(
            deviceID: proposal.deviceID.hex,
            fingerprint: fingerprint,
            name: proposal.name == fingerprint
                ? nil : SafeText.oneLine(proposal.name, limit: SafeText.nameLimit),
            platform: proposal.platform.rawValue,
            shortAuthString: proposal.code,
            direction: proposal.direction == .incoming
                ? PairingProposalDocument.Direction.incoming : PairingProposalDocument.Direction.outgoing,
            expiresAt: proposal.expiresAt ?? .distantFuture
        )
    }
}
