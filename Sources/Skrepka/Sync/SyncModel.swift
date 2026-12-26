import Foundation
import Observation
import SkrepkaCore
import SkrepkaSync
import os

/// Sync as the app shows and steers it: ``SyncSession``'s state for the views
/// to read, and what the user clicks turned into calls on it.
///
/// Every switch stores what is wanted at once and reads it again inside its
/// task, so quick flips end where the user left them.
@Observable
final class SyncModel {
    /// How long another device may ask to pair. Long enough to walk to the
    /// other machine and compare a code, short enough not to be left open: this
    /// is the one time a stranger gets as far as a sheet.
    private static let pairingWindow: Duration = .seconds(300)

    /// Whether the user has switched sync on. Off by default, because it opens
    /// a port and publishes this Mac on the local network.
    var isEnabled: Bool {
        didSet {
            guard isEnabled != oldValue else { return }
            preferences.syncEnabled = isEnabled
            applySwitch()
        }
    }

    /// Nil until the session has first reported.
    private(set) var state: SyncState?
    /// What the pairing sheet shows.
    private(set) var prompt = PairingPrompt()
    /// Why the last thing the user asked for did not happen.
    private var failure: String?

    /// What this Mac calls itself on the network: its name in Sharing.
    let displayName: String
    let preferences: Preferences
    let session: SyncSession

    private let store: HistoryStore
    private let trust: KeychainTrustStore
    private let fileSync: FileSyncPolicy
    private var wantsPairingWindow = false
    private var wantedLivePush: [SyncDeviceID: LivePushChoice] = [:]
    private var isPairing = false

    /// Opens no socket; see ``start()``.
    ///
    /// - Parameters:
    ///   - preferences: The saved sync and file-size choices.
    ///   - store: The shared local history.
    ///   - receiver: Prepares live pushes for this Mac's pasteboard.
    ///   - transferProgress: The picker's own, which this fills.
    init(
        preferences: Preferences,
        store: HistoryStore,
        receiver: LivePushReceiver,
        transferProgress: TransferProgress
    ) {
        let name = Host.current().localizedName ?? ""
        displayName = name.isEmpty ? "Mac" : name
        self.preferences = preferences
        self.store = store
        isEnabled = preferences.syncEnabled
        trust = KeychainTrustStore(peers: store)
        fileSync = FileSyncPolicy(maximumBytes: preferences.maximumFileSyncBytes)
        let transfers = TransferMonitor()
        session = SyncSession(
            name: displayName,
            policy: .mac,
            trust: trust,
            history: store,
            fileSync: fileSync,
            transfers: transfers,
            discovery: { BonjourDiscovery() },
            clipboard: { meta, payloads, _ in await receiver.prepare(meta, payloads: payloads) },
            log: { SkrepkaLog.sync.notice("\($0, privacy: .public)") }
        )
        Task { [weak self, session] in
            for await state in await session.states() { self?.take(state) }
        }
        Task {
            for await snapshot in await transfers.updates() {
                transferProgress.apply(snapshot) { store.entryID(forContentHash: $0) }
            }
        }
    }

    // MARK: - What the views read

    var peers: [SyncPeer] { state?.peers.pairedFirst ?? [] }

    /// What the Sync pane warns about: the last failure, then every problem
    /// that still stands.
    var notices: [SyncNotice] {
        let failed = [failure].compactMap(\.self).map { SyncNotice(message: $0, remedy: nil) }
        let standing = (state?.problems ?? []).map(SyncNotice.init)
        return (failed + standing).reduce(into: []) { notices, notice in
            if !notices.contains(notice) { notices.append(notice) }
        }
    }

    private func take(_ state: SyncState) {
        self.state = state
        prompt.follow(state)
    }

    // MARK: - On and off

    /// Brings sync up at launch, if the user has it on.
    func start() {
        if isEnabled { applySwitch() }
    }

    /// Takes this Mac off the network, whatever the switch says. Only turning
    /// sync on can fail.
    func stop() async {
        try? await session.setEnabled(false)
    }

    private func applySwitch() {
        attempt(SyncFailureText.couldNotStart) { [self] in
            guard isEnabled else { return try await session.setEnabled(false) }
            try await prepareStore()
            if isEnabled { try await session.setEnabled(true) }
        }
    }

    /// Gives the store this device's identity, which it stamps rows and
    /// tombstones with, and uses it once to remove the Universal Clipboard
    /// relays earlier builds recorded.
    ///
    /// Both have to happen before anything is exchanged. Without an identity a
    /// removed relay leaves no tombstone, and comes back from the peer that
    /// sent it.
    private func prepareStore() async throws {
        store.localDeviceID = try await trust.localIdentity().deviceID
        guard !preferences.hasRemovedUniversalClipboardRelays,
            let removed = await store.removeUniversalClipboardRelays()
        else { return }
        preferences.hasRemovedUniversalClipboardRelays = true
        SkrepkaLog.sync.notice(
            "Removed \(removed, privacy: .public) Universal Clipboard relays from history.")
    }

    // MARK: - Pairing

    /// Opens or closes the window in which a new device may ask to pair.
    func setAcceptingPairing(_ accepting: Bool) {
        wantsPairingWindow = accepting
        attempt(SyncFailureText.couldNotListen) { [self] in
            guard wantsPairingWindow else { return await session.closePairing() }
            _ = try await session.openPairing(for: Self.pairingWindow)
        }
    }

    /// Asks a device in sight to pair. The sheet opens by itself once there is
    /// a code to compare.
    func pair(with peer: SyncPeer) {
        guard !isPairing else { return }
        isPairing = true
        failure = nil
        Task {
            defer { isPairing = false }
            do {
                _ = try await session.pair(peer.id)
            } catch SyncSessionError.off, SyncSessionError.proposalGone {
                SkrepkaLog.sync.info("A pairing was called off on this Mac.")
            } catch {
                let reason = PairingFailure(error, pairingWith: peer.name, on: peer.platform).description
                if !prompt.fail(peer.id, because: reason) { failure = reason }
            }
        }
    }

    /// Closes the pairing sheet, answering the proposal on it if it still
    /// wants an answer.
    func closePrompt(accepting: Bool) {
        guard let proposal = prompt.close() else { return }
        let explain = { accepting ? SyncFailureText.couldNotAccept($0, from: proposal.name) : nil }
        attempt(explain) { [session] in
            try await session.answer(proposal.id, accept: accepting)
        }
    }

    /// Forgets a device, or the warning that it may still list this Mac.
    func unpair(_ deviceID: SyncDeviceID) {
        attempt(SyncFailureText.couldNotForget) { [session] in
            try await session.unpair(deviceID)
        }
    }

    // MARK: - Settings and exchanges

    func setLivePush(_ choice: LivePushChoice, for deviceID: SyncDeviceID) {
        wantedLivePush[deviceID] = choice
        attempt(SyncFailureText.couldNotSave) { [self] in
            try await session.setLivePush(wantedLivePush[deviceID] ?? choice, for: deviceID)
        }
    }

    /// Changes how large a copy of files may be and still sync its contents.
    func setFileSyncLimit(_ bytes: Int) {
        preferences.maximumFileSyncBytes = bytes
        Task { await fileSync.setMaximumBytes(preferences.maximumFileSyncBytes) }
    }

    /// Exchanges history with every reachable device now, not on the timer.
    func syncNow() {
        Task { await session.resync() }
    }

    /// Does what the user asked for, and keeps the reason when it fails.
    ///
    /// Work cut short because sync or the pairing window went off is not a
    /// failure: the user did that.
    ///
    /// - Parameter explain: words the failure, or nil to only log it.
    private func attempt(
        _ explain: @escaping (any Error) -> String?,
        _ work: @escaping () async throws -> Void
    ) {
        failure = nil
        Task {
            do {
                try await work()
            } catch SyncSessionError.off, is CancellationError {
                SkrepkaLog.sync.info("Stopped before it was done.")
            } catch {
                failure = explain(error)
                SkrepkaLog.sync.error("Sync: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
