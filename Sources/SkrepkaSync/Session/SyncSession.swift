import Foundation

/// Prepares content a peer pushed for this device's clipboard, and answers with
/// the write — or nil to decline it.
///
/// The arguments are the pushed row, its payloads and its original local arrival
/// time, before fetching bytes.
///
/// Two steps so that preparing may take its time: the session runs the write
/// only if nothing was copied or pushed here meanwhile and sync is still on.
public typealias ClipboardHandover =
    @Sendable (SyncClipMeta, [RepresentationKey: Data], Date) async -> (@Sendable () async -> Void)?

/// Sync with every paired device: being found, pairing, serving, dialling and
/// live push.
///
/// One actor behind both platforms. A caller turns it on, passes on what the
/// user decides and what was copied, and shows ``SyncState``; what is bound,
/// published, pinned and dialled follows from that by itself.
///
/// Internally each event only records what is now wanted and asks for a pass of
/// ``converge()``, which compares that with what is really held and acts on the
/// difference.
public actor SyncSession {
    let name: String
    let policy: SyncPolicy
    let trust: any TrustStore
    let history: any HistoryStoring
    let fileSync: FileSyncPolicy
    let transfers: TransferMonitor
    let openDiscovery: @Sendable () async throws -> any PeerDiscovery
    let clipboard: ClipboardHandover
    let log: @Sendable (String) -> Void

    var isWanted = false
    var stack: SyncStack?
    /// The last stack to go, still giving its ports back.
    var teardown: Task<Void, Never>?
    /// Why the last attempt to turn sync on is not listening. Gone with the next
    /// attempt, or once sync is not wanted.
    var startFailure: (any Error)?

    /// Nil until the trust store has been read.
    var roster: Roster?
    var rosterFailure: (any Error)?
    var desk: PairingDesk
    /// Devices that may list this one as paired while it does not list them.
    var oneSided: [SyncDeviceID: String] = [:]
    var gate = LivePushGate()

    private var tail: Task<Void, Never>?
    private var observers = EventFanout<SyncState>()

    /// Opens no socket and reads nothing until it is asked to.
    ///
    /// - Parameters:
    ///   - name: what this device calls itself on the network.
    ///   - fileSync: the file-size limit, which the caller may change any time.
    ///   - transfers: where fetches report their progress.
    ///   - discovery: opens the platform's discovery, once each time sync comes
    ///     on. Throwing leaves sync on and reported as
    ///     ``SyncProblem/discovery(_:)``.
    ///   - clipboard: puts what a peer pushed on this device's clipboard.
    ///   - log: told what is worth keeping for whoever reads the log.
    public init(
        name: String,
        policy: SyncPolicy,
        trust: any TrustStore,
        history: any HistoryStoring,
        fileSync: FileSyncPolicy,
        transfers: TransferMonitor,
        discovery: @escaping @Sendable () async throws -> any PeerDiscovery,
        clipboard: @escaping ClipboardHandover,
        log: @escaping @Sendable (String) -> Void
    ) {
        self.name = name
        self.policy = policy
        self.trust = trust
        self.history = history
        self.fileSync = fileSync
        self.transfers = transfers
        openDiscovery = discovery
        self.clipboard = clipboard
        self.log = log
        desk = PairingDesk(prompts: policy.prompts)
    }

    // MARK: - What it is

    /// Everything as of now. Answers with the paired devices whether or not
    /// sync is on.
    public var state: SyncState {
        get async {
            // A roster that cannot be read is in the answer as a problem.
            try? await loadRoster()
            return snapshot
        }
    }

    /// The state now and after every change. A slow reader misses states in
    /// between, never the newest.
    public func states() -> AsyncStream<SyncState> {
        let stream = observers.subscribe(buffering: .bufferingNewest(1)) { [weak self] token in
            Task { await self?.dropObserver(token) }
        }.stream
        Task { observers.deliver(await state) }
        return stream
    }

    private func dropObserver(_ token: EventFanout<SyncState>.Token) {
        observers.remove(token)
    }

    /// Tells every reader of ``states()`` that something changed.
    func announce() {
        observers.deliver(snapshot)
    }

    // MARK: - What the user decides

    /// Turns sync on or off.
    ///
    /// Off takes effect before the call first suspends, and returns once every
    /// connection is closed and the ports are free. On returns once this device
    /// is listening; being found follows, and shows in ``state``.
    ///
    /// - Throws: whatever stopped it from listening, with nothing left running;
    ///   ``SyncSessionError/off`` when it was turned off again meanwhile.
    public func setEnabled(_ enabled: Bool) async throws {
        isWanted = enabled
        guard enabled else {
            startFailure = nil
            return await takeDown()
        }
        try await inTurn { try await $0.bringUp() }.get()
    }

    /// Forgets a device: its pairing, and any
    /// ``SyncProblem/oneSidedPairing(_:name:)`` about it. Works with sync off
    /// too.
    public func unpair(_ deviceID: SyncDeviceID) async throws {
        try await loadRoster()
        try await inTurn { session in
            try await session.trust.forgetPairedPeer(deviceID)
            session.roster?.remove(deviceID)
            session.oneSided[deviceID] = nil
        }.get()
        await converge()
    }

    /// Records whether what is copied here goes to one paired device at once.
    /// Works with sync off too, and calls take effect in the order they came.
    ///
    /// - Returns: the setting that now applies.
    @discardableResult
    public func setLivePush(
        _ choice: LivePushChoice,
        for deviceID: SyncDeviceID
    ) async throws -> LivePushSetting {
        try await loadRoster()
        return try await inTurn { session in
            try await session.trust.setLivePushChoice(choice, for: deviceID)
            session.roster?.choose(choice, for: deviceID)
            session.announce()
            return session.livePush(for: deviceID)
        }.get()
    }

    /// Exchanges indexes with every reachable peer now rather than on the timer.
    ///
    /// - Returns: how many peers were asked.
    @discardableResult
    public func resync() async -> Int {
        await converge()
        let links = stack?.links ?? [:]
        for link in links.values { await link.resync() }
        return links.count
    }

    // MARK: - The roster

    var paired: [SyncDeviceID: PairedPeer] { roster?.peers ?? [:] }

    func livePush(for deviceID: SyncDeviceID) -> LivePushSetting {
        roster?.livePush(for: deviceID, from: policy.platform)
            ?? LivePushSetting(local: policy.platform, remote: .unknown)
    }

    /// Reads the paired devices, unless they have been read already.
    func loadRoster() async throws {
        guard roster == nil else { return }
        do {
            let read = try await Roster(reading: trust)
            roster = roster ?? read
            rosterFailure = nil
        } catch {
            rosterFailure = error
            log("Cannot read the paired devices: \(error)")
            throw error
        }
    }

    // MARK: - One at a time

    /// Runs `work` after everything queued here before it, so that no two
    /// changes to a listener or a setting overlap.
    ///
    /// Work already inside a turn must not ask for another: it would wait for
    /// itself.
    func inTurn<Answer: Sendable>(
        _ work: @escaping @Sendable (isolated SyncSession) async throws -> Answer
    ) async -> Result<Answer, any Error> {
        let previous = tail
        let turn = Task {
            await previous?.value
            return try await work(self)
        }
        tail = Task { _ = await turn.result }
        return await turn.result
    }
}

// MARK: - The state, assembled

extension SyncSession {
    private var snapshot: SyncState {
        SyncState(
            deviceID: stack?.runtime.deviceID,
            syncPort: stack?.pinned?.server.port,
            isPublished: stack?.network.isPublished ?? false,
            window: openWindow,
            peers: peers,
            proposals: desk.proposals,
            problems: problems
        )
    }

    /// The pairing window once its listener is bound.
    var openWindow: PairingWindow? {
        guard let window = desk.window, let held = stack?.pairing, held.window == window.id else {
            return nil
        }
        return PairingWindow(port: held.server.port, closesAt: window.closesAt)
    }

    private var peers: [SyncPeer] {
        let sightings = stack?.network.sightings ?? [:]
        return Set(paired.keys).union(sightings.keys).map { deviceID in
            SyncPeer(
                id: deviceID,
                paired: paired[deviceID],
                sighting: sightings[deviceID],
                livePush: livePush(for: deviceID),
                activity: stack?.activity[deviceID] ?? PeerActivity()
            )
        }
    }

    private var problems: [SyncProblem] {
        var problems: [SyncProblem] = []
        if let error = stack?.network.browseFailure { problems.append(.discovery(error)) }
        if let failure = stack?.network.publishFailure {
            problems.append(.publishing(failure))
        }
        if let error = stack?.listenerFailure ?? startFailure { problems.append(.listener(error)) }
        if let error = rosterFailure { problems.append(.roster(error)) }
        problems += peers.filter { $0.paired != nil && $0.activity.pairingRefused }
            .map { .pairingRefused($0.id, name: $0.name) }
        return problems + oneSided.map { .oneSidedPairing($0, name: $1) }
    }
}
