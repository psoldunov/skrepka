import Foundation
import Logging
import SkrepkaCore
import SkrepkaLinuxPlatform
import SkrepkaSync

/// The one ``SkrepkaSync/SyncSession``: what it is built from, when it is on,
/// and what clients hear of it without asking.
extension Daemon {
    /// The ports `--port` asked for, or Skrepka's own pair.
    var listenerPorts: ListenerPorts { ListenerPorts(configured: options.port) }

    func makeSession() -> SyncSession {
        SyncSession(
            name: displayName,
            policy: .linux(ports: listenerPorts),
            trust: trust,
            history: store,
            fileSync: fileSync,
            transfers: transfers,
            discovery: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await openDiscovery()
            },
            clipboard: { [weak self] in await self?.handoff($0, payloads: $1) },
            log: { [logger] in logger.info("\($0)") }
        )
    }

    /// Opens discovery through avahi.
    ///
    /// - Throws: ``SkrepkaSync/DiscoveryError`` when avahi is not running. The
    ///   daemon carries on without finding peers, `skrepka doctor` says so, and
    ///   the session calls this again until it succeeds.
    private func openDiscovery() async throws -> any PeerDiscovery {
        discovery = nil
        let opened = AvahiDiscovery(session: systemBus, logger: logger)
        do {
            let version = try await opened.probe().get()
            logger.info("found avahi", metadata: ["version": .string(version)])
        } catch {
            await opened.stopEverything()
            throw error
        }
        discovery = opened
        return opened
    }

    // MARK: - On and off

    /// True when the daemon was started with `--no-sync`, which no setting
    /// overrides.
    var isSyncLockedOff: Bool { !options.syncEnabled }

    /// Whether this device should be on the network now.
    var isSyncWanted: Bool { !isSyncLockedOff && settings.sync.enabled }

    func turnSyncOn() async throws {
        await store.setLocalDeviceID(try await trust.localIdentity().deviceID)
        try await session.setEnabled(true)
        for problem in DoctorFacts.takenPorts(await session.state, wanted: listenerPorts) {
            logger.notice("\(problem.detail)")
        }
    }

    func turnSyncOff() async {
        // Only turning sync on can fail.
        try? await session.setEnabled(false)
    }

    /// Brings sync up or takes it down to match ``isSyncWanted``.
    ///
    /// - Returns: a sentence saying what went wrong, or nil.
    func performReconcileSync() async -> String? {
        guard !isStopping, await session.state.isOn != isSyncWanted else { return nil }
        guard isSyncWanted else {
            await turnSyncOff()
            logger.notice("sync turned off")
            return nil
        }
        do {
            try await turnSyncOn()
            logger.notice("sync turned on")
            return nil
        } catch {
            logger.error(
                "could not turn sync on",
                metadata: ["error": .string(String(describing: error))])
            return "sync could not start: \(error)"
        }
    }

    // MARK: - What clients hear

    /// Tells clients whenever a peer changes visible history, including removals and metadata.
    func watchReceived() async {
        let states = await session.states()
        receivedWatch = Task { [weak self] in
            var received: [SyncDeviceID: Int] = [:]
            for await state in states {
                let counts = Dictionary(
                    uniqueKeysWithValues: state.peers.map { ($0.id, $0.activity.received) })
                if counts.contains(where: { $1 > received[$0, default: 0] }) {
                    await self?.notifyHistoryChanged()
                }
                received = counts
            }
        }
    }
}
