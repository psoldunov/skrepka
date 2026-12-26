#if canImport(SwiftData)
    import Foundation
    @testable import SkrepkaSync
    import Testing

    @testable import SkrepkaCore

    @Suite("SwiftData save failure recovery")
    @MainActor
    struct HistoryStoreSaveFailureTests {
        /// The pairing updates exercised independently by the failure test.
        private enum PairingUpdate: CaseIterable {
            case replace
            case identity
            case version
            case choice
        }

        /// Proves a refused pairing cannot become trusted through a later successful save.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test("A failed pairing stays untrusted after another pairing succeeds")
        func failedPairing() throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            let refused = EngineFixtures.peer(named: "refused")
            let accepted = EngineFixtures.peer(named: "accepted")
            try fixture.rejectWrites(to: "ZPAIREDDEVICERECORD", operation: "INSERT")
            #expect(throws: (any Error).self) { try fixture.store.savePairedPeer(refused) }
            #expect(try fixture.store.pairedPeer(refused.deviceID) == nil)
            try fixture.allowWrites()
            try fixture.store.savePairedPeer(accepted)
            #expect(try fixture.store.pairedPeers().map(\.deviceID) == [accepted.deviceID])
            let reopened = try HistoryStore(location: fixture.location, retention: .unlimited)
            #expect(try reopened.pairedPeers().map(\.deviceID) == [accepted.deviceID])
        }

        /// Proves a refused unpair leaves the peer trusted after another write commits.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test("A failed unpair does not hitchhike on the next save")
        func failedUnpair() throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            let peer = EngineFixtures.peer(named: "original")
            try fixture.store.savePairedPeer(peer)
            try fixture.rejectWrites(to: "ZPAIREDDEVICERECORD", operation: "DELETE")
            #expect(throws: (any Error).self) { try fixture.store.forgetPairedPeer(peer.deviceID) }
            #expect(try fixture.store.pairedPeer(peer.deviceID) == peer)
            try fixture.allowWrites()
            try fixture.store.savePairedPeer(EngineFixtures.peer(named: "another"))
            let reopened = try HistoryStore(location: fixture.location, retention: .unlimited)
            #expect(try reopened.pairedPeer(peer.deviceID) == peer)
        }

        /// Proves each pairing metadata write restores the previous value on failure.
        /// - Parameter operation: The public pairing write to reject.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test(
            "Failed pairing updates cannot commit later",
            arguments: PairingUpdate.allCases)
        private func failedPairingUpdate(operation: PairingUpdate) throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            let peer = EngineFixtures.peer(named: "original")
            try fixture.store.savePairedPeer(peer)
            try fixture.rejectWrites(to: "ZPAIREDDEVICERECORD", operation: "UPDATE")
            #expect(throws: (any Error).self) {
                try updatePeer(peer, in: fixture.store, operation: operation)
            }
            try expectOriginalPeer(peer, in: fixture.store)
            try fixture.allowWrites()
            try fixture.store.savePairedPeer(EngineFixtures.peer(named: "another"))
            let reopened = try HistoryStore(location: fixture.location, retention: .unlimited)
            try expectOriginalPeer(peer, in: reopened)
        }

        /// Issues one pairing update through its public store boundary.
        /// - Parameters:
        ///   - peer: The existing trusted peer.
        ///   - store: The store to update.
        ///   - operation: The selected update.
        /// - Throws: The store's save error.
        private func updatePeer(_ peer: PairedPeer, in store: HistoryStore, operation: PairingUpdate) throws {
            switch operation {
            case .replace:
                try store.savePairedPeer(
                    PairedPeer(
                        certificateDER: peer.certificateDER,
                        deviceName: "changed",
                        platform: .macos,
                        pairedAt: peer.pairedAt))
            case .identity:
                try store.refreshPeerIdentity(
                    PeerIdentity(
                        deviceID: peer.deviceID,
                        deviceName: "changed",
                        platform: .macos,
                        protocolVersion: .current))
            case .version:
                try store.recordProtocolVersion(.current, for: peer.deviceID)
            case .choice:
                try store.setLivePushChoice(.off, for: peer.deviceID)
            }
        }

        /// Checks the original trust record and its unset metadata through public reads.
        /// - Parameters:
        ///   - peer: The original peer.
        ///   - store: The store to read.
        /// - Throws: A store fetch error.
        private func expectOriginalPeer(_ peer: PairedPeer, in store: HistoryStore) throws {
            #expect(try store.pairedPeer(peer.deviceID) == peer)
            #expect(try store.highestProtocolVersion(for: peer.deviceID) == nil)
            #expect(try store.livePushChoice(for: peer.deviceID) == .followsPlatformDefault)
        }

        /// Proves refused tombstones are neither offered nor committed by another write.
        /// - Throws: Fixture setup or an unexpected store error.
        @Test("A failed tombstone stays absent after the next save")
        func failedTombstone() throws {
            let fixture = try SaveFailureFixture()
            defer { fixture.cleanUp() }
            let deletion = Tombstone(
                contentHash: "refused", deletedAt: Date(), deviceID: EngineFixtures.localDevice)
            try fixture.rejectWrites(to: "ZTOMBSTONERECORD", operation: "INSERT")
            #expect(throws: (any Error).self) { try fixture.store.recordTombstone(deletion) }
            #expect(try fixture.store.tombstones(since: nil).isEmpty)
            try fixture.allowWrites()
            try fixture.store.savePairedPeer(EngineFixtures.peer(named: "another"))
            let reopened = try HistoryStore(location: fixture.location, retention: .unlimited)
            #expect(try reopened.tombstones(since: nil).isEmpty)
        }
    }
#endif
