import NIOSSL
import SkrepkaRules

extension PeerActivity {
    public var linkStatus: LinkStatus {
        switch link {
        case nil: .idle
        case .connecting: .connecting
        case .connected, .synced, .pushed: .up
        case .failed(let error): .failed(LinkFailure(error))
        }
    }
}

extension LinkFailure {
    /// Classifies a connection error for peer status.
    /// - Parameter error: The failure returned by the connection.
    public init(_ error: any Error) {
        self =
            switch error {
            case let error as SyncTLSError: Self(error)
            case let error as PairingError: Self(error)
            case DiscoveryError.localNetworkDenied: .localNetworkDenied
            case is DiscoveryError: .notFound
            case is NIOSSLError, is BoringSSLError: .insecure
            default: DialFailure(error).map(Self.init) ?? .other
            }
    }

    public init(_ failure: DialFailure) {
        self =
            switch failure {
            case .noAnswer: .noAnswer
            case .refused: .refused
            case .unreachable: .unreachable
            case .notFound: .notFound
            }
    }

    private init(_ error: SyncTLSError) {
        self =
            switch error {
            case .unpinnedCertificate: .identityChanged
            case .verificationDisabled, .minimumVersionTooLow, .emptyCertificateChain,
                .peerCertificateUnreadable, .handshakeIncomplete, .handshakeTimedOut:
                .insecure
            }
    }

    /// The link problem a pairing failure amounts to.
    ///
    /// - Parameter error: Why pairing refused the peer.
    private init(_ error: PairingError) {
        self =
            switch error {
            case .reachedTheWrongPeer, .identityChangedInsideTunnel, .certificateDoesNotMatchTunnel,
                .certificateDoesNotMatchClaim:
                .wrongDevice
            case .protocolDowngrade: .olderProtocol
            case .stalePairingTimestamp, .selfPairing, .shortAuthenticationStringMismatch, .rejectedByPeer:
                .other
            }
    }
}
