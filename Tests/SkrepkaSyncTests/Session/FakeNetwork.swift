import Foundation

@testable import SkrepkaSync

/// A local network in memory: what each device publishes, every other one sees.
actor FakeNetwork {
    private var records: [SyncDeviceID: ServiceDescriptor] = [:]
    private var members: [FakeDiscovery] = []

    func join(_ member: FakeDiscovery) async {
        members.append(member)
        for record in records.values { await member.receive(.appeared(Self.peer(record))) }
    }

    func leave(_ member: FakeDiscovery) {
        members.removeAll { $0 === member }
    }

    func publish(_ record: ServiceDescriptor) async {
        let isNew = records.updateValue(record, forKey: record.deviceID) == nil
        let peer = Self.peer(record)
        for member in members { await member.receive(isNew ? .appeared(peer) : .changed(peer)) }
    }

    func withdraw(_ deviceID: SyncDeviceID) async {
        guard let record = records.removeValue(forKey: deviceID) else { return }
        for member in members { await member.receive(.disappeared(Self.peer(record))) }
    }

    func record(named name: String) -> ServiceDescriptor? {
        records.values.first { $0.displayName == name }
    }

    static func peer(_ record: ServiceDescriptor) -> DiscoveredPeer {
        DiscoveredPeer(
            instanceName: record.displayName,
            serviceType: ServiceDescriptor.serviceType,
            domain: "local.",
            interfaceIndex: nil,
            advertisement: .read(
                PeerAdvertisement(
                    deviceID: record.deviceID,
                    displayName: record.displayName,
                    platform: record.platform,
                    protocolVersion: record.protocolVersion,
                    pairingPort: record.pairingPort
                )
            )
        )
    }
}

/// One device's way onto a ``FakeNetwork``, with the faults a real responder
/// has: access withheld, publishing refused, a record lost, a lying address.
actor FakeDiscovery: PeerDiscovery {
    private let network: FakeNetwork
    private var hasAccess: Bool
    private var carriesRecords: Bool
    private var events: AsyncStream<DiscoveryEvent>.Continuation?
    private var losses: [AsyncStream<DiscoveryError>.Continuation] = []
    private var refusals: [DiscoveryError] = []
    private var losesNextConfirmed = false
    private var slowPublish: Checkpoint?
    private var slowResolve: Checkpoint?
    private var detours: [SyncDeviceID: Int] = [:]

    private(set) var published: ServiceDescriptor?
    private(set) var publishAttempts = 0
    private(set) var browses = 0
    private(set) var resolutions = 0

    /// - Parameters:
    ///   - hasAccess: whether the browse is running from the start, or waits
    ///     for ``grantAccess()`` as a Mac's does for its permission.
    ///   - carriesRecords: whether a peer appears with its record read, as
    ///     Bonjour's do, or has to be resolved for it, as avahi's do.
    init(on network: FakeNetwork, hasAccess: Bool = true, carriesRecords: Bool = true) {
        self.network = network
        self.hasAccess = hasAccess
        self.carriesRecords = carriesRecords
    }

    // MARK: - Faults

    func grantAccess() {
        hasAccess = true
        events?.yield(.ready)
    }

    /// Ends the browse for good, which only another ``startBrowsing()`` gets
    /// past. What leaves the network meanwhile is missed.
    ///
    /// - Parameter sayingWhy: whether `.failed` comes before the end.
    func failBrowsing(sayingWhy: Bool = true) async {
        await network.leave(self)
        if sayingWhy { events?.yield(.failed(.browsingFailed(reason: "a test ended it"))) }
        events?.finish()
        events = nil
    }

    /// Fails the next publishes, one per error.
    func refusePublishing(with errors: DiscoveryError...) { refusals = errors }

    /// Loses the next record it confirms before whoever published it hears so.
    func loseNextConfirmed() { losesNextConfirmed = true }

    /// Holds every publish at `checkpoint`.
    func slowPublishing(at checkpoint: Checkpoint) { slowPublish = checkpoint }

    /// Holds every resolve at `checkpoint`, with its answer already taken.
    func slowResolving(at checkpoint: Checkpoint) { slowResolve = checkpoint }

    /// Changes whether peers appear with their record read.
    func carryRecords(_ carries: Bool) { carriesRecords = carries }

    /// Sends whoever resolves `deviceID` to another port, for both listeners.
    func misdirect(_ deviceID: SyncDeviceID, to port: Int) { detours[deviceID] = port }

    func receive(_ event: DiscoveryEvent) {
        events?.yield(carriesRecords ? event : Self.unread(event))
    }

    private static func unread(_ event: DiscoveryEvent) -> DiscoveryEvent {
        func stripped(_ peer: DiscoveredPeer) -> DiscoveredPeer {
            DiscoveredPeer(
                instanceName: peer.instanceName,
                serviceType: peer.serviceType,
                domain: peer.domain,
                interfaceIndex: nil,
                advertisement: .unread
            )
        }
        return switch event {
        case .appeared(let peer): .appeared(stripped(peer))
        case .changed(let peer): .changed(stripped(peer))
        case .disappeared(let peer): .disappeared(stripped(peer))
        case .ready, .stalled, .failed: event
        }
    }

    /// Takes the record off the network without having been asked to.
    func loseAdvertisement() async {
        guard let lost = published else { return }
        published = nil
        await network.withdraw(lost.deviceID)
        for loss in losses { loss.yield(.advertisingLost(reason: "a test took it down")) }
    }

    // MARK: - PeerDiscovery

    func updateAdvertisement(_ descriptor: ServiceDescriptor) async throws {
        publishAttempts += 1
        await slowPublish?.pass()
        if !refusals.isEmpty { throw refusals.removeFirst() }
        published = descriptor
        await network.publish(descriptor)
        guard losesNextConfirmed else { return }
        losesNextConfirmed = false
        await loseAdvertisement()
        // Long enough for the loss to be heard before this answers.
        try await Task.sleep(for: .milliseconds(100))
    }

    func advertisementFailures() -> AsyncStream<DiscoveryError> {
        let (stream, loss) = AsyncStream<DiscoveryError>.makeStream()
        losses.append(loss)
        return stream
    }

    func stopAdvertising() {
        guard let gone = published else { return }
        published = nil
        Task { await network.withdraw(gone.deviceID) }
    }

    func startBrowsing() -> AsyncStream<DiscoveryEvent> {
        browses += 1
        let (stream, events) = AsyncStream<DiscoveryEvent>.makeStream()
        self.events = events
        if hasAccess { events.yield(.ready) } else { events.yield(.stalled(.localNetworkDenied)) }
        Task { await network.join(self) }
        return stream
    }

    func stopEverything() {
        stopAdvertising()
        for loss in losses { loss.finish() }
        losses = []
        events?.finish()
        events = nil
        Task { await network.leave(self) }
    }

    func resolve(_ peer: DiscoveredPeer, timeout: Duration) async throws -> ResolvedPeer {
        resolutions += 1
        guard let record = await network.record(named: peer.instanceName) else {
            throw DiscoveryError.resolutionTimedOut(peer: peer.instanceName)
        }
        await slowResolve?.pass()
        let detour = detours[record.deviceID].map { UInt16($0) }
        let advertisement = PeerAdvertisement(
            deviceID: record.deviceID,
            displayName: record.displayName,
            platform: record.platform,
            protocolVersion: record.protocolVersion,
            pairingPort: detour ?? record.pairingPort
        )
        return ResolvedPeer(
            peer: peer,
            host: LoopbackHarness.host,
            port: detour ?? record.port,
            advertisement: advertisement
        )
    }
}

/// A place in the code under test to stop at, so a test can act there.
actor Checkpoint {
    private var isOpen = false
    private var isReached = false
    private var held: [CheckedContinuation<Void, Never>] = []
    private var watching: [CheckedContinuation<Void, Never>] = []

    /// Stops here until ``open()``.
    func pass() async {
        isReached = true
        for watcher in watching { watcher.resume() }
        watching = []
        if !isOpen { await withCheckedContinuation { held.append($0) } }
    }

    /// Returns once somebody has stopped here.
    func reached() async {
        if !isReached { await withCheckedContinuation { watching.append($0) } }
    }

    func open() {
        isOpen = true
        for waiter in held { waiter.resume() }
        held = []
    }
}
