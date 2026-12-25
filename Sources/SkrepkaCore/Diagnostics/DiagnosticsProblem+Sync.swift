import SkrepkaSync

extension DiagnosticsProblem {
    public init(_ problem: SyncProblem) {
        self =
            switch problem {
            case .discovery(DiscoveryError.localNetworkDenied),
                .publishing(DiscoveryError.localNetworkDenied, willRetry: _):
                .localNetworkDenied
            case .discovery(let error): .networkUnseen(reason: String(describing: error))
            case .publishing(let error, let willRetry):
                .notPublished(reason: String(describing: error), willRetry: willRetry)
            case .listener(let error): .listenerFailed(reason: String(describing: error))
            case .roster(let error): .rosterUnreadable(reason: String(describing: error))
            case .oneSidedPairing(_, let name): .oneSidedPairing(name: name)
            }
    }
}
