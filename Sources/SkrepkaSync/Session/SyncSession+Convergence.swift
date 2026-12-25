import Foundation
import NIOPosix

/// Bringing the stack up, taking it down, and keeping what is held in line with
/// what is wanted in between.
extension SyncSession {
    // MARK: - On and off

    /// Builds a stack and binds its listener, in a turn of its own.
    func bringUp() async throws {
        guard stack == nil else { return }
        startFailure = nil
        await teardown?.value
        try await loadRoster()
        let runtime = runtime(identity: try await trust.localIdentity())
        guard isWanted else { throw SyncSessionError.off }

        let fresh = SyncStack(
            runtime: runtime, presence: Presence(localDeviceID: runtime.deviceID, log: log))
        stack = fresh
        await reconcile()
        guard let held = running(fresh.id) else { throw SyncSessionError.off }
        guard held.pinned != nil else {
            startFailure = held.listenerFailure
            await takeDown()
            throw held.listenerFailure ?? SyncSessionError.off
        }
        follow(fresh)
    }

    /// Drops the stack and refuses every proposal at once, then waits for its
    /// sockets to close.
    func takeDown() async {
        closeWindow()
        for entry in desk.takeAll() {
            refuse(entry)
            noteOneSided(entry)
        }
        if let gone = stack {
            stack = nil
            teardown = Task { await gone.tearDown() }
        }
        announce()
        await teardown?.value
    }

    /// What every connection of a new stack shares.
    ///
    /// The event loops are the process's own and are never shut down, because a
    /// dial that is still unwinding after its stack has gone needs one to
    /// finish on.
    private func runtime(identity certificate: DeviceCertificate) -> SyncRuntime {
        SyncRuntime(
            certificate: certificate,
            pairing: PairingSession(
                localIdentity: PeerIdentity(
                    deviceID: certificate.deviceID,
                    deviceName: name,
                    platform: policy.platform,
                    protocolVersion: .current,
                    capabilities: SyncCapability.local
                ),
                localCertificate: certificate
            ),
            trust: trust,
            store: history,
            group: MultiThreadedEventLoopGroup.singleton,
            fileSync: fileSync,
            transfers: transfers
        )
    }

    /// Starts browsing for `stack`, and turns each thing it learns into a pass.
    private func follow(_ stack: SyncStack) {
        Task { [openDiscovery] in await stack.presence.start(openDiscovery) }
        Task { [weak self] in
            for await network in stack.presence.snapshots {
                await self?.networkChanged(network, stack: stack.id)
            }
        }
    }

    /// Updates network state and wakes delayed links to newly sighted or changed peers.
    /// - Parameters:
    ///   - network: The latest presence snapshot.
    ///   - id: The stack that owns the snapshot.
    private func networkChanged(_ network: Presence.Snapshot, stack id: SyncStack.ID) async {
        let previous = running(id)?.network.sightings ?? [:]
        update(id) { $0.network = network }
        for (peer, sighting) in network.sightings where previous[peer] != sighting {
            await running(id)?.links[peer]?.retryNow()
        }
        announce()
        await converge()
    }

    // MARK: - Whose work it is

    /// The stack `id` names, or nil once it is no longer the one running.
    ///
    /// The one place that asks. Everything that suspends carries the id it
    /// began under and comes back through here or ``update(_:_:)``, so nothing
    /// started under a stack can touch the next one or outlive its own.
    func running(_ id: SyncStack.ID) -> SyncStack? {
        guard let stack, stack.id == id else { return nil }
        return stack
    }

    /// Changes the stack `id` names if it is still running.
    ///
    /// - Returns: whether it was.
    @discardableResult
    func update(_ id: SyncStack.ID, _ change: (inout SyncStack) -> Void) -> Bool {
        guard var current = running(id) else { return false }
        change(&current)
        stack = current
        return true
    }

    // MARK: - Converging

    /// Brings what is held into line with what is wanted, and returns when it
    /// is.
    func converge() async {
        _ = await inTurn { await $0.reconcile() }
    }

    /// One pass, in a turn of its own. Each step compares against the thing
    /// itself, so it does not matter which event asked, or how many did.
    ///
    /// The stack holds the pass, because what the pass is closing or binding is
    /// in nobody else's hands until it is done.
    private func reconcile() async {
        guard let id = stack?.id else { return announce() }
        let pass = Task {
            await holdPinnedListener(id)
            await holdPairingListener(id)
            await holdAdvertisement(id)
            await holdLinks(id)
        }
        update(id) { ($0.listenerFailure, $0.pass) = (nil, pass) }
        await pass.value
        announce()
    }

    /// A listener that accepts exactly the paired devices, on the port it
    /// already had, so a peer reached by a written-down address still finds it.
    private func holdPinnedListener(_ id: SyncStack.ID) async {
        let wanted = Set(paired.keys)
        guard let held = running(id), held.pinned?.peers != wanted else { return }
        update(id) { $0.pinned = nil }
        await held.pinned?.server.stop()
        let port = held.pinned?.server.port ?? policy.ports.sync
        guard let server = await bind(port, accepting: .pinned(wanted), for: held) else { return }
        guard update(id, { $0.pinned = (server, wanted) }) else { return await server.stop() }
        serveConnections(from: server, stack: id, window: nil)
    }

    /// A listener that accepts strangers, while a pairing window is open and
    /// for that window alone.
    private func holdPairingListener(_ id: SyncStack.ID) async {
        let wanted = desk.window?.id
        guard let held = running(id), held.pairing?.window != wanted else { return }
        if let old = held.pairing {
            update(id) { ($0.pairing, $0.answered) = (nil, []) }
            for exchange in held.answered { _ = await exchange.result }
            await old.server.stop()
        }
        guard let wanted else { return }
        guard let server = await bind(policy.ports.pairing, accepting: .pairing, for: held) else {
            if desk.window?.id == wanted { closeWindow() }
            return
        }
        guard update(id, { $0.pairing = (server, wanted) }) else { return await server.stop() }
        serveConnections(from: server, stack: id, window: wanted)
    }

    /// Binds one listener, or records why it could not.
    private func bind(_ port: Int, accepting peers: PinPolicy, for stack: SyncStack) async -> SyncServer? {
        do {
            return try await policy.ports.bind(port) { [host = policy.listenHost] port in
                try await SyncServer.start(
                    identity: stack.runtime.certificate,
                    policy: peers,
                    host: host,
                    port: port,
                    group: stack.runtime.group
                )
            }
        } catch {
            if update(stack.id, { $0.listenerFailure = error }) { log("Cannot listen: \(error)") }
            return nil
        }
    }

    /// A record naming the ports really bound. `pair=` is there only while a
    /// window is open, so its absence tells a peer not to try.
    private func holdAdvertisement(_ id: SyncStack.ID) async {
        guard let held = running(id), let sync = held.pinned?.server.port else { return }
        await held.presence.advertise(
            ServiceDescriptor(
                displayName: name,
                port: UInt16(sync),
                deviceID: held.runtime.deviceID,
                platform: policy.platform,
                pairingPort: (held.pairing?.server.port).map { UInt16($0) }
            )
        )
    }

    /// A link to every paired device and to no other, once the network allows
    /// dialling at all.
    private func holdLinks(_ id: SyncStack.ID) async {
        guard let held = running(id) else { return }
        for (deviceID, link) in held.links where paired[deviceID] == nil {
            update(id) {
                $0.links[deviceID] = nil
                $0.activity[deviceID] = nil
            }
            await link.stop()
        }
        guard held.network.isReady else { return }
        for deviceID in paired.keys where held.links[deviceID] == nil {
            let link = link(to: deviceID, in: held)
            if update(id, { $0.links[deviceID] = link }) { await link.start() }
        }
    }

    private func link(to deviceID: SyncDeviceID, in stack: SyncStack) -> PeerLink {
        PeerLink(
            peerDeviceID: deviceID,
            runtime: stack.runtime,
            resolve: { [presence = stack.presence] in try await presence.resolve(deviceID) },
            onEvent: { [weak self, id = stack.id] in await self?.note($0, from: deviceID, stack: id) },
            onPushFetched: { [weak self, id = stack.id] in
                await self?.handOver($0, $1, from: deviceID, stack: id)
            }
        )
    }

    private func note(_ event: LinkEvent, from deviceID: SyncDeviceID, stack id: SyncStack.ID) {
        guard running(id)?.links[deviceID] != nil else { return }
        update(id) { $0.activity[deviceID, default: PeerActivity()].note(event, at: Date()) }
        if case .connected(let identity) = event { roster?.refresh(identity) }
        announce()
    }
}
