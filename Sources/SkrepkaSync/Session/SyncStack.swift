import Foundation

/// Everything that exists only while sync is on.
///
/// Turning sync off drops the whole value, so whatever work was in flight
/// belongs to a stack that is gone — see ``SyncSession/running(_:)``.
struct SyncStack: Identifiable, Sendable {
    let id = UUID()
    let runtime: SyncRuntime
    let presence: Presence
    /// The last thing ``presence`` reported.
    var network = Presence.Snapshot()

    /// The listener paired peers dial, with the certificates it was bound to
    /// accept. The set is read once into the TLS callback, so a changed one
    /// takes a new listener.
    var pinned: (server: SyncServer, peers: Set<SyncDeviceID>)?
    /// The listener strangers dial, with the pairing window it serves.
    var pairing: (server: SyncServer, window: UUID)?
    /// Why a listener that should be bound is not.
    var listenerFailure: (any Error)?

    var links: [SyncDeviceID: PeerLink] = [:]
    var activity: [SyncDeviceID: PeerActivity] = [:]
    /// The peers a push is running to.
    var pushing: Set<SyncDeviceID> = []
    /// The newest copy each of them has yet to be sent.
    var waiting: [SyncDeviceID: (meta: SyncClipMeta, payloads: [RepresentationKey: Data])] = [:]
    /// The last pass over all of this, which waits on nothing slower than a
    /// connection closing.
    var pass: Task<Void, Never>?

    /// Connections being answered.
    var exchanges: [UUID: Task<Void, any Error>] = [:]
    /// The ones whose pairing has been answered, which have a confirmation to
    /// send before their listener may close.
    var answered: [Task<Void, any Error>] = []

    /// Closes every connection and listener, and takes this device off the
    /// network.
    func tearDown() async {
        await withTaskGroup { group in
            for link in links.values { group.addTask { await link.stop() } }
            group.addTask { await pinned?.server.stop() }
        }
        for exchange in answered { _ = await exchange.result }
        await pairing?.server.stop()
        await presence.stop()
        await pass?.value
    }
}
