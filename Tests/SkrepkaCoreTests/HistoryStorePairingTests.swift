// `RepresentationIndex` encodes a column only the SwiftData store has, so this
// is the only place it can be exercised.
#if canImport(SwiftData)

    import Foundation
    @testable import SkrepkaSync
    import Testing
    import SwiftData

    @testable import SkrepkaCore

    @Suite("History store mapping")
    @MainActor
    struct HistoryStorePairingTests {
        @Test("An unchanged handshake does not save unrelated pending changes")
        func unchangedIdentityDoesNotSave() throws {
            let store = try HistoryStore(location: nil, retention: .unlimited)
            let peer = EngineFixtures.peer(named: "Peer")
            try store.savePairedPeer(peer)
            let record = try #require(try store.context.fetch(FetchDescriptor<PairedDeviceRecord>()).first)
            record.highestProtocolSeen = 2
            try store.refreshPeerIdentity(
                PeerIdentity(
                    deviceID: peer.deviceID,
                    deviceName: peer.deviceName,
                    platform: peer.platform,
                    protocolVersion: .current,
                    capabilities: SyncCapability.local))
            #expect(store.context.hasChanges)
        }

        @Test("An empty representation index encodes and decodes as empty")
        func representationIndexHandlesEmptyData() throws {
            #expect(try RepresentationIndex.decode(Data()).isEmpty)
            #expect(try RepresentationIndex.decode(RepresentationIndex.encode([:])).isEmpty)
        }
    }

#endif
