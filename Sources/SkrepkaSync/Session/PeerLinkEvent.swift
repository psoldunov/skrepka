import Foundation

/// What one outbound connection tells the coordinator about itself.
///
/// A closed set of events rather than the link exposing state to be polled: the
/// link is an actor and the coordinator is on the main actor, so every read
/// would be a hop and a snapshot that is already out of date. Reporting pushes
/// the hop to the moment something actually changed.
public enum PeerLinkEvent: Sendable, Hashable {
    /// Resolving and dialling. Reported before the network work starts, so a
    /// row that never gets further still shows the attempt.
    case connecting

    /// The tunnel is up and the peer identified itself inside it.
    ///
    /// Carries the name and platform from `hello`, which outrank the discovery
    /// record's: those arrived unauthenticated, these arrived inside the tunnel
    /// from the device whose certificate is pinned.
    case connected(name: String, platform: PeerPlatform)

    /// One index exchange finished. `learned` counts items this device did not
    /// have before.
    case synced(learned: Int, at: Date)

    /// One live push was written to the peer.
    case pushed

    /// The connection ended, or never started. The string is written for the
    /// settings pane rather than for a log.
    case failed(reason: String)
}

extension PeerLinkEvent {
    /// `event` as the callers that word failures themselves receive it.
    init(_ event: LinkEvent, describeFailure: (any Error) -> String) {
        self =
            switch event {
            case .connecting: .connecting
            case .connected(let peer): .connected(name: peer.deviceName, platform: peer.platform)
            case .synced(let learned): .synced(learned: learned, at: Date())
            case .pushed: .pushed
            case .failed(let error): .failed(reason: describeFailure(error))
            }
    }
}

extension PeerLink {
    /// The link as the daemon and the Mac app assemble it by hand, with the
    /// failure already worded. Goes with ``PeerLinkEvent`` once both run a
    /// ``SyncSession``.
    public init(
        peerDeviceID: SyncDeviceID,
        runtime: SyncRuntime,
        resolve: @escaping @Sendable () async throws -> ResolvedPeer,
        report: @escaping @Sendable (SyncDeviceID, PeerLinkEvent) async -> Void,
        describeFailure: @escaping @Sendable (any Error) -> String = { String(describing: $0) },
        onPushFetched: @escaping LivePushSink = { _, _ in }
    ) {
        self.init(
            peerDeviceID: peerDeviceID,
            runtime: runtime,
            resolve: resolve,
            onEvent: { event in
                await report(peerDeviceID, PeerLinkEvent(event, describeFailure: describeFailure))
            },
            onPushFetched: onPushFetched
        )
    }
}
