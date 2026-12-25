import Foundation

/// This device on the local network: the peers it sees, and the record they
/// find it by.
///
/// Owns one ``PeerDiscovery`` from the browse to the goodbye. Browsing goes
/// first and alone, because on a Mac it is the operation that waits for the
/// Local Network permission where publishing and resolving are refused outright;
/// both wait here for ``DiscoveryEvent/ready``.
actor Presence {
    /// The picture after each change, newest only.
    nonisolated let snapshots: AsyncStream<Snapshot>

    private let localDeviceID: SyncDeviceID
    private let log: @Sendable (String) -> Void
    private let sink: AsyncStream<Snapshot>.Continuation
    private var snapshot = Snapshot() {
        didSet { sink.yield(snapshot) }
    }

    private var discovery: (any PeerDiscovery)?
    private var isStopped = false
    /// Browses that have ended since the network last let this device on.
    private var failedBrowses = 0
    private var browsePause: Task<Void, Never>?

    /// Peers whose record the browse did not carry, seen before resolving was
    /// allowed.
    private var unread: [DiscoveredPeer] = []
    private var readCount = 0
    /// The newest read each record has been taken from, by instance name.
    private var newestRead: [String: Int] = [:]
    /// The last read an ended browse started. Its answer, and every one before
    /// it, is about a peer that may have left unseen.
    private var lastVoidRead = 0

    private var wanted: ServiceDescriptor?
    /// What the responder was last asked for, or nil when it has to be asked
    /// again.
    private var published: ServiceDescriptor?
    private var isPublishing = false
    /// The record's loss while its update was being confirmed.
    private var lossWhilePublishing: DiscoveryError?
    private var publishedSince: ContinuousClock.Instant?
    private var failedAttempts = 0
    private var retry: Task<Void, Never>?

    init(localDeviceID: SyncDeviceID, log: @escaping @Sendable (String) -> Void) {
        self.localDeviceID = localDeviceID
        self.log = log
        (snapshots, sink) = AsyncStream.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Browses through the discovery `open` answers with until stopped, opening
    /// it again until there is one and browsing again when a browse ends.
    ///
    /// A device with no responder still listens and still dials nobody, so
    /// failing to open one is reported rather than thrown. A browse that is
    /// only ``DiscoveryEvent/stalled(_:)`` has not ended, and is left to
    /// recover by itself.
    func start(_ open: @escaping @Sendable () async throws -> any PeerDiscovery) {
        Task {
            repeat { await browse(open) } while await waitToBrowseAgain()
        }
    }

    /// One browse, from opening whatever is not open yet to the end of its events.
    ///
    /// However it ends, what it found goes with it: the next one reports
    /// whoever is still there, and never who left in between.
    private func browse(_ open: @Sendable () async throws -> any PeerDiscovery) async {
        do {
            if discovery == nil {
                let opened = try await open()
                let losses = await opened.advertisementFailures()
                guard !isStopped else { return await opened.stopEverything() }
                discovery = opened
                Task { for await loss in losses { lost(loss) } }
            }
            guard let discovery else { return }
            for await event in try await discovery.startBrowsing() where !isStopped {
                note(event)
            }
        } catch {
            browsingFailed(error)
        }
        unread = []
        newestRead = [:]
        lastVoidRead = readCount
        snapshot.sightings = [:]
    }

    /// Waits as long as ``PublishRetryPolicy/delays`` says, staying at the last
    /// of them, because a responder may be started at any time.
    ///
    /// - Returns: whether there is still something to browse for.
    private func waitToBrowseAgain() async -> Bool {
        guard !isStopped else { return false }
        let delays = PublishRetryPolicy.delays
        let delay = delays[min(failedBrowses, delays.count - 1)]
        failedBrowses += 1
        // Ends early only when `stop()` cancels it, which `isStopped` tells.
        let pause = Task { _ = try? await Task.sleep(for: delay) }
        browsePause = pause
        await pause.value
        return !isStopped
    }

    /// Takes this device off the network for good. A publish still in flight
    /// is withdrawn when it lands rather than waited for.
    func stop() async {
        isStopped = true
        browsePause?.cancel()
        retry?.cancel()
        sink.finish()
        await discovery?.stopEverything()
    }

    /// A peer's address as of now: it outlives neither sleep nor a network
    /// change, so ask immediately before dialling.
    func resolve(_ deviceID: SyncDeviceID) async throws -> ResolvedPeer {
        guard snapshot.isReady, let discovery, let sighting = snapshot.sightings[deviceID] else {
            throw DiscoveryError.resolutionFailed(
                peer: deviceID.fingerprint, reason: "not on the network")
        }
        return try await discovery.resolve(sighting.peer)
    }

    // MARK: - Browsing

    /// Applies a browse event, invalidating sightings and reads when the browse stalls.
    private func note(_ event: DiscoveryEvent) {
        switch event {
        case .appeared(let peer), .changed(let peer):
            sight(peer)
        case .disappeared(let peer):
            newestRead[peer.instanceName] = readCount
            unread.removeAll { $0.instanceName == peer.instanceName }
            snapshot.sightings = snapshot.sightings.filter { $1.peer.instanceName != peer.instanceName }
        case .ready:
            failedBrowses = 0
            snapshot.isReady = true
            snapshot.browseFailure = nil
            for peer in unread { read(peer) }
            unread = []
            published = nil
            publish()
        case .stalled(let error):
            unread = []
            newestRead = [:]
            lastVoidRead = readCount
            snapshot.isReady = false
            snapshot.sightings = [:]
            snapshot.browseFailure = error
            log("Cannot see the network: \(error)")
        case .failed(let error):
            browsingFailed(error)
        }
    }

    /// Reports a browse that ended or never began, in the log only the first
    /// time in a row.
    private func browsingFailed(_ error: any Error) {
        guard !isStopped else { return }
        snapshot.isReady = false
        snapshot.browseFailure = error
        if failedBrowses == 0 { log("Cannot look for peers: \(error)") }
    }

    private func sight(_ peer: DiscoveredPeer) {
        switch peer.advertisement {
        case .read(let advertisement):
            newestRead[peer.instanceName] = readCount
            record(advertisement, of: peer)
        case .unread where snapshot.isReady: read(peer)
        case .unread: unread.append(peer)
        case .unreadable(let error): log("Ignoring \(peer.instanceName): \(error)")
        }
    }

    /// Resolves a peer for its record.
    ///
    /// Avahi reports one peer once per interface, and any of those may be the
    /// one that resolves, so reads run side by side. An answer is dropped only
    /// when the peer has gone or the browse has ended since, or a later read
    /// has answered or arrived with the browse.
    private func read(_ peer: DiscoveredPeer) {
        guard let discovery else { return }
        readCount += 1
        let number = readCount
        Task {
            do {
                let advertisement = try await discovery.resolve(peer).advertisement
                guard number > newestRead[peer.instanceName] ?? lastVoidRead else { return }
                newestRead[peer.instanceName] = number
                record(advertisement, of: peer)
            } catch {
                log("Cannot resolve \(peer.instanceName): \(error)")
            }
        }
    }

    private func record(_ advertisement: PeerAdvertisement, of peer: DiscoveredPeer) {
        guard advertisement.deviceID != localDeviceID else { return }
        snapshot.sightings[advertisement.deviceID] = PeerSighting(
            peer: peer, advertisement: advertisement)
    }

    // MARK: - Being found

    /// Publishes `descriptor`, and keeps it published, as soon as the network
    /// allows it.
    func advertise(_ descriptor: ServiceDescriptor) {
        guard descriptor != wanted else { return }
        wanted = descriptor
        publish()
    }

    /// Brings the published record to ``wanted``, one update at a time. A
    /// record lost while its update was being confirmed is a failed attempt.
    /// A surviving record remains writable while browsing is stalled.
    private func publish() {
        retry?.cancel()
        guard snapshot.isReady || snapshot.isPublished, !isStopped, !isPublishing, let discovery else {
            return
        }
        isPublishing = true
        Task {
            defer { isPublishing = false }
            while !isStopped, let wanted, wanted != published {
                published = wanted
                lossWhilePublishing = nil
                do {
                    try await discovery.updateAdvertisement(wanted)
                    guard !isStopped else { return await discovery.stopAdvertising() }
                    if let lossWhilePublishing { throw lossWhilePublishing }
                } catch {
                    return publishingFailed(error)
                }
                if !snapshot.isPublished { publishedSince = .now }
                snapshot.isPublished = true
                snapshot.publishFailure = nil
            }
        }
    }

    /// Reports a record that is not up and decides whether to try again — see
    /// ``PublishRetryPolicy``.
    private func publishingFailed(_ error: any Error) {
        guard !isStopped else { return }
        if let publishedSince, publishedSince.duration(to: .now) >= PublishRetryPolicy.stablePublication {
            failedAttempts = 0
        }
        publishedSince = nil
        published = nil
        snapshot.isPublished = false
        log("Cannot publish this device: \(error)")
        snapshot.publishFailure = error
        switch PublishRetryPolicy.recovery(from: error, afterAttempts: failedAttempts) {
        case .waitForAccess:
            break
        case .retry(let delay):
            failedAttempts = min(failedAttempts + 1, PublishRetryPolicy.delays.count)
            retry = Task {
                try? await Task.sleep(for: delay)
                if !Task.isCancelled { publish() }
            }
        }
    }

    /// Takes note of a record that was up and is not any more. One already known
    /// to be down is not counted twice, and one lost during an update is left for
    /// ``publish()`` to report once that returns.
    private func lost(_ error: DiscoveryError) {
        guard published != nil else { return }
        guard isPublishing else { return publishingFailed(error) }
        published = nil
        lossWhilePublishing = error
    }
}

// MARK: - State

extension Presence {
    struct Snapshot: Sendable {
        /// Whether the browse is currently ready to discover peers.
        var isReady = false
        var isPublished = false
        var sightings: [SyncDeviceID: PeerSighting] = [:]
        var browseFailure: (any Error)?
        var publishFailure: (any Error)?
    }
}
