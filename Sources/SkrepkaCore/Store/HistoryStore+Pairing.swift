// The paired-peer surface of the SwiftData store.
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import SwiftData
    import os

    /// The macOS backing store for the app target's `KeychainTrustStore`, which
    /// adds this device's private key to conform to `SkrepkaSync.TrustStore`.
    ///
    /// The methods are main-actor and synchronous, and witness `async`
    /// requirements. The conformance is `nonisolated` because
    /// `PairedDeviceStoring` refines `Sendable`, which an isolated conformance
    /// cannot satisfy.
    extension HistoryStore: nonisolated PairedDeviceStoring {
        /// Every paired peer, oldest pairing first.
        public func pairedPeers() throws -> [PairedPeer] {
            let descriptor = FetchDescriptor<PairedDeviceRecord>(
                sortBy: [SortDescriptor(\.pairedAt, order: .forward)]
            )
            var result: [PairedPeer] = []
            for record in try context.fetch(descriptor) {
                guard let peer = PairedDeviceMapping.peer(from: record) else {
                    SkrepkaLog.store.error(
                        "Skipping a paired device whose stored identifier does not match its certificate."
                    )
                    continue
                }
                result.append(peer)
            }
            return result
        }

        public func pairedPeer(_ deviceID: SyncDeviceID) throws -> PairedPeer? {
            try pairedDeviceRecord(deviceID).flatMap(PairedDeviceMapping.peer(from:))
        }

        /// Inserts or replaces the record for `peer.deviceID`, leaving that peer's
        /// protocol high-water mark alone.
        /// - Parameter peer: The peer to trust from now on.
        /// - Throws: When the store refuses, in which case nobody new is trusted.
        public func savePairedPeer(_ peer: PairedPeer) throws {
            if let existing = try pairedDeviceRecord(peer.deviceID) {
                PairedDeviceMapping.update(existing, from: peer)
            } else {
                context.insert(PairedDeviceMapping.makeRecord(from: peer))
            }
            try saveOrRollBack()
        }

        /// Moves a paired peer's name and platform to what it proved inside the
        /// tunnel. Does nothing for a device that is not paired.
        /// - Parameter identity: The name and platform proved by the peer.
        /// - Throws: When the store refuses, leaving the old name and platform.
        public func refreshPeerIdentity(_ identity: PeerIdentity) throws {
            guard let record = try pairedDeviceRecord(identity.deviceID),
                record.deviceName != identity.deviceName || record.platformRaw != identity.platform.rawValue
            else { return }
            record.deviceName = identity.deviceName
            record.platformRaw = identity.platform.rawValue
            try saveOrRollBack()
        }

        /// Forgets a peer and its high-water mark — a forgotten device is a
        /// stranger again, which is what makes re-pairing mean anything.
        ///
        /// Silent when it was not paired: unpairing twice is the same outcome as
        /// unpairing once.
        /// - Parameter deviceID: The device to forget.
        /// - Throws: When the store refuses, in which case the peer stays paired.
        public func forgetPairedPeer(_ deviceID: SyncDeviceID) throws {
            guard let record = try pairedDeviceRecord(deviceID) else { return }
            context.delete(record)
            try saveOrRollBack()
        }

        /// The highest protocol version this peer has ever advertised, or `nil` if
        /// it has never connected.
        ///
        /// Design §9's anti-downgrade rule compares against this: a peer that once
        /// spoke v2 and now advertises v1 is either an attacker stripping features
        /// or a rollback nobody asked for. Making that comparison is
        /// `PairingSession.verifyNoDowngrade(offered:remembered:)`; remembering the
        /// number is this store's job.
        public func highestProtocolVersion(for deviceID: SyncDeviceID) throws -> ProtocolVersion? {
            try pairedDeviceRecord(deviceID)?.highestProtocolSeen.map(ProtocolVersion.init(rawValue:))
        }

        /// Raises the mark when `version` is higher, and does nothing when it is
        /// not.
        ///
        /// **Never lowers it.** A store that lowered the mark would defeat the
        /// downgrade check silently — the handshake would keep comparing against a
        /// number an attacker had already talked it down to. Also does nothing for
        /// a peer that is not paired: there is no record to raise, and inventing
        /// one would create a trusted peer out of a connection attempt.
        /// - Parameters:
        ///   - version: The version the peer advertised.
        ///   - deviceID: The peer.
        /// - Throws: When the store refuses, leaving the old mark.
        public func recordProtocolVersion(
            _ version: ProtocolVersion,
            for deviceID: SyncDeviceID
        ) throws {
            guard let record = try pairedDeviceRecord(deviceID) else { return }
            if let seen = record.highestProtocolSeen, seen >= version.rawValue { return }
            record.highestProtocolSeen = version.rawValue
            try saveOrRollBack()
        }

        /// The user's live-push choice for this peer, or
        /// ``LivePushChoice/followsPlatformDefault`` when they have made none —
        /// and the same answer for a device that is not paired, which has no
        /// record to have made one on.
        public func livePushChoice(for deviceID: SyncDeviceID) throws -> LivePushChoice {
            LivePushChoice(storedValue: try pairedDeviceRecord(deviceID)?.livePushChoiceRaw)
        }

        /// Records the user's choice, or clears it back to the platform default.
        ///
        /// Does nothing for a device that is not paired: there is no record to
        /// write on, and inventing one would turn a preference into a trusted
        /// peer.
        /// - Parameters:
        ///   - choice: What the user picked.
        ///   - deviceID: The peer it applies to.
        /// - Throws: When the store refuses, leaving the old choice.
        public func setLivePushChoice(
            _ choice: LivePushChoice,
            for deviceID: SyncDeviceID
        ) throws {
            guard let record = try pairedDeviceRecord(deviceID) else { return }
            record.livePushChoiceRaw = choice.storedValue
            try saveOrRollBack()
        }

        private func pairedDeviceRecord(_ deviceID: SyncDeviceID) throws -> PairedDeviceRecord? {
            let hex = deviceID.hex
            var descriptor = FetchDescriptor<PairedDeviceRecord>(
                predicate: #Predicate { $0.deviceIDHex == hex }
            )
            descriptor.fetchLimit = 1
            return try context.fetch(descriptor).first
        }
    }

#endif
