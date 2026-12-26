import Foundation
import NIOCore
import NIOPosix
import SkrepkaProbe
import SkrepkaTestSupport

@testable import SkrepkaSync

/// One whole device: a ``SyncSession`` with real sockets on loopback, a
/// network it shares with the other devices of its test, and a history that
/// offers only the bytes it holds, as the real ones do.
struct SessionDevice {
    let session: SyncSession
    let deviceID: SyncDeviceID
    let trust: FaultyTrustStore
    let store: ProbeStore
    let discovery: FakeDiscovery
    let clipboard = FakeClipboard()

    /// Builds a device on the fake network, its history in the test's folder.
    ///
    /// - Parameters:
    ///   - name: The device's name.
    ///   - network: The network it is discovered on.
    ///   - carriesRecords: Whether its discovery carries records.
    ///   - adjust: Changes to the loopback policy.
    /// - Throws: What making the identity or the store throws.
    /// - Note: Cleanup switches sync off, then awaits the store so an in-progress
    ///   non-suspending save finishes before the temporary history is removed.
    ///   Cancelled exchanges check cancellation before subsequent history writes.
    init(
        _ name: String,
        on network: FakeNetwork,
        carriesRecords: Bool = true,
        adjusting adjust: (inout SyncPolicy) -> Void = { _ in }
    ) throws {
        var policy = SyncPolicy.linux(ports: .any)
        policy.listenHost = LoopbackHarness.host
        adjust(&policy)
        let identity = try DeviceCertificate.generate()
        deviceID = identity.deviceID
        trust = FaultyTrustStore(identity: identity)
        store = try ProbeStore(
            url: TemporaryFolders.path("session")
                .appending(path: "history.json"))
        discovery = FakeDiscovery(on: network, carriesRecords: carriesRecords)
        session = SyncSession(
            name: name,
            policy: policy,
            trust: trust,
            history: store,
            fileSync: FileSyncPolicy(),
            transfers: TransferMonitor(),
            discovery: { [discovery] in discovery },
            clipboard: { [clipboard] meta, _, arrivedAt in
                await clipboard.prepare(meta, arrivedAt: arrivedAt)
            },
            log: { _ in }
        )
        TemporaryFolders.atEnd { [session, store] in
            try await session.setEnabled(false)
            _ = await store.everything()
        }
    }

    @discardableResult
    func when<Value: Sendable>(
        _ pick: @escaping @Sendable (SyncState) -> Value?
    ) async throws -> Value {
        try await session.when(pick)
    }

    func when(_ holds: @escaping @Sendable (SyncState) -> Bool) async throws {
        try await session.when(holds)
    }

    /// Waits until this device's own link has exchanged history with `peer`.
    func whenSynced(with peer: SessionDevice) async throws {
        try await when { $0.peer(peer.deviceID)?.activity.lastSyncedAt != nil }
    }

    /// Opens a window and waits until `other` can see it.
    func acceptPairing(from other: SessionDevice, for duration: Duration = .seconds(60)) async throws {
        let window = try await session.openPairing(for: duration)
        try await other.when {
            $0.peer(deviceID)?.sighting?.advertisement.pairingPort == UInt16(window.port)
        }
    }

    /// The proposal waiting for this device's user.
    func whenAsked(_ direction: SyncProposal.Direction = .incoming) async throws -> SyncProposal {
        try await when { state in
            state.proposals.first { $0.direction == direction && $0.stage == .awaitingAnswer }
        }
    }

    /// Pairs with `other`, both users agreeing.
    func pair(with other: SessionDevice) async throws {
        try await other.acceptPairing(from: self)
        async let offer = session.pair(other.deviceID)
        try await other.session.answer(try await other.whenAsked().id, accept: true)
        try await session.answer(try await offer.id, accept: true)
    }
}

extension SyncSession {
    /// The first state `pick` answers for, now or later.
    nonisolated func when<Value: Sendable>(
        _ pick: @escaping @Sendable (SyncState) -> Value?
    ) async throws -> Value {
        try await Deadline.run(.seconds(20), expiry: HarnessTimeout()) {
            for await state in await self.states() {
                if let value = pick(state) { return value }
            }
            throw HarnessTimeout()
        }
    }

    nonisolated func when(_ holds: @escaping @Sendable (SyncState) -> Bool) async throws {
        _ = try await when { holds($0) ? true : nil }
    }
}

extension SyncState {
    func peer(_ deviceID: SyncDeviceID) -> SyncPeer? { peers.first { $0.id == deviceID } }

    func isPaired(with device: SessionDevice) -> Bool { peer(device.deviceID)?.paired != nil }

    /// The devices this one says may list it without being listed back.
    var oneSided: [SyncDeviceID] {
        problems.compactMap { if case .oneSidedPairing(let deviceID, _) = $0 { deviceID } else { nil } }
    }
}

/// Two devices on one network, on and in sight of each other.
func twoDevices(
    adjusting adjust: (inout SyncPolicy) -> Void = { _ in }
) async throws -> (alpha: SessionDevice, beta: SessionDevice) {
    let network = FakeNetwork()
    let alpha = try SessionDevice("alpha", on: network, adjusting: adjust)
    let beta = try SessionDevice("beta", on: network, adjusting: adjust)
    try await alpha.session.setEnabled(true)
    try await beta.session.setEnabled(true)
    try await alpha.when { $0.peer(beta.deviceID)?.sighting != nil }
    try await beta.when { $0.peer(alpha.deviceID)?.sighting != nil }
    return (alpha, beta)
}

/// A published `beta`, and a record-less `alpha` whose resolve of it is held.
///
/// - Parameter network: The network both devices join.
/// - Returns: Both devices, and the checkpoint holding the resolve.
/// - Throws: When a device does not start or publish.
func heldResolve(
    on network: FakeNetwork
) async throws -> (beta: SessionDevice, alpha: SessionDevice, slow: Checkpoint) {
    let beta = try SessionDevice("beta", on: network)
    try await beta.session.setEnabled(true)
    try await beta.when { $0.isPublished }
    let alpha = try SessionDevice("alpha", on: network, carriesRecords: false)
    let slow = Checkpoint()
    await alpha.discovery.slowResolving(at: slow)
    try await alpha.session.setEnabled(true)
    await slow.reached()
    return (beta, alpha, slow)
}

/// An ``InMemoryTrustStore`` that can fail, or be caught in the act.
actor FaultyTrustStore: TrustStore {
    struct Fault: Error {}

    private let held: InMemoryTrustStore
    private var failingReads = 0
    private var savesFail = false
    private var beforeSave: (@Sendable () async -> Void)?
    private var choiceCheckpoint: Checkpoint?

    init(identity: DeviceCertificate) { held = InMemoryTrustStore(identity: identity) }

    func failReads(_ count: Int) { failingReads = count }
    func failSaves() { savesFail = true }
    func beforeSaving(_ act: @escaping @Sendable () async -> Void) { beforeSave = act }
    func holdChoices(at checkpoint: Checkpoint) { choiceCheckpoint = checkpoint }

    func localIdentity() async throws -> DeviceCertificate { try await held.localIdentity() }

    func pairedPeers() async throws -> [PairedPeer] {
        if failingReads > 0 {
            failingReads -= 1
            throw Fault()
        }
        return await held.pairedPeers()
    }

    func pairedPeer(_ deviceID: SyncDeviceID) async -> PairedPeer? { await held.pairedPeer(deviceID) }

    /// Writes a pin, running the injected hook and failure first.
    ///
    /// - Parameter peer: The peer to pin.
    /// - Throws: The injected fault, or what the held store throws.
    func savePairedPeer(_ peer: PairedPeer) async throws {
        await beforeSave?()
        if savesFail { throw Fault() }
        try await held.savePairedPeer(peer)
    }

    func refreshPeerIdentity(_ identity: PeerIdentity) async { await held.refreshPeerIdentity(identity) }

    func forgetPairedPeer(_ deviceID: SyncDeviceID) async { await held.forgetPairedPeer(deviceID) }

    func highestProtocolVersion(for deviceID: SyncDeviceID) async -> ProtocolVersion? {
        await held.highestProtocolVersion(for: deviceID)
    }

    func recordProtocolVersion(_ version: ProtocolVersion, for deviceID: SyncDeviceID) async {
        await held.recordProtocolVersion(version, for: deviceID)
    }

    func livePushChoice(for deviceID: SyncDeviceID) async -> LivePushChoice {
        await held.livePushChoice(for: deviceID)
    }

    func setLivePushChoice(_ choice: LivePushChoice, for deviceID: SyncDeviceID) async {
        await choiceCheckpoint?.pass()
        await held.setLivePushChoice(choice, for: deviceID)
    }
}

/// What a device's clipboard was handed, in order.
actor FakeClipboard {
    private(set) var written: [String] = []
    private(set) var arrivals: [String: Date] = [:]
    private let (writes, sink) = AsyncStream<String>.makeStream()
    private var whilePreparing: (@Sendable (SyncClipMeta) async -> Void)?

    /// Runs `act` between a push arriving and being ready to write.
    func whilePreparing(_ act: @escaping @Sendable (SyncClipMeta) async -> Void) { whilePreparing = act }

    /// Records a push's original arrival before preparing its clipboard write.
    /// - Parameters:
    ///   - meta: The pushed row.
    ///   - arrivedAt: When the push arrived, before fetching its bytes.
    /// - Returns: The deferred clipboard write.
    func prepare(_ meta: SyncClipMeta, arrivedAt: Date) async -> (@Sendable () async -> Void)? {
        arrivals[meta.contentHash] = arrivedAt
        await whilePreparing?(meta)
        return { await self.write(meta.contentHash) }
    }

    private func write(_ contentHash: String) {
        written.append(contentHash)
        sink.yield(contentHash)
    }

    /// Returns once `contentHash` has been written.
    nonisolated func received(_ contentHash: String) async throws {
        while try await writes.next() != contentHash {}
    }
}

/// A listener that completes the TCP connect and then says nothing.
struct SilentListener {
    let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
    let channel: any Channel
    /// Yields once for each connection the other side has closed.
    let closures: AsyncStream<Void>
    let arrivals: AsyncStream<Void>

    var port: Int { channel.localAddress?.port ?? 0 }

    init() async throws {
        let (closures, closed) = AsyncStream<Void>.makeStream()
        let (arrivals, arrived) = AsyncStream<Void>.makeStream()
        (self.closures, self.arrivals) = (closures, arrivals)
        channel = try await ServerBootstrap(group: group)
            .childChannelInitializer { child in
                arrived.yield()
                child.closeFuture.whenComplete { _ in closed.yield() }
                return child.eventLoop.makeSucceededVoidFuture()
            }
            .bind(host: LoopbackHarness.host, port: 0)
            .get()
    }

    func stop() { group.shutdownGracefully { _ in } }
}

extension AsyncStream where Element: Sendable {
    /// The next element, or a failed test.
    func next(within limit: Duration = .seconds(20)) async throws -> Element {
        try await Deadline.run(limit, expiry: HarnessTimeout()) {
            for await element in self { return element }
            throw HarnessTimeout()
        }
    }
}
