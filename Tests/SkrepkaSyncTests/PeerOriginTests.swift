import Foundation
import Testing

@testable import SkrepkaSync

/// A peer cannot attribute what it sends to the device receiving it.
///
/// Origin decides whether a row's file references may reach the clipboard, and
/// it arrives as the sender's claim.
@Suite("Peer-claimed origin")
struct PeerOriginTests {
    @Test("A pushed item claiming the receiver as its origin is credited to the sender")
    func aPushCannotClaimTheReceiver() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await Self.pinnedPair(harness)
        let received = ReceivedPushes()
        let responder = harness.responder(for: pair.serverSide, onLivePush: received.record)
        let initiator = try harness.initiator(
            for: pair.client, expecting: harness.serverIdentity.deviceID)
        let meta = SyncFixtures.meta(
            SyncFixtures.wireHash("aa"), createdAt: 0, origin: harness.serverIdentity.deviceID)
        let key = try #require(meta.representations.first).key

        async let served: Void = try responder.serve()
        try await initiator.push(meta, payloads: [key: Data("pushed".utf8)])

        let arrival = try await harness.eventually { await received.first() }
        #expect(arrival.meta.originDeviceID == harness.clientIdentity.deviceID)
        await pair.close()
        _ = try? await served
    }

    @Test("An offered item claiming the asking device as its origin is credited to the peer")
    func anOfferCannotClaimTheReceiver() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await Self.pinnedPair(harness)
        let store = FakeHistoryStore(items: [
            SyncFixtures.meta(SyncFixtures.wireHash("aa"), origin: harness.clientIdentity.deviceID)
        ])
        let responder = harness.responder(for: pair.serverSide, store: store)
        let initiator = try harness.initiator(
            for: pair.client, expecting: harness.serverIdentity.deviceID)

        async let served: Void = try responder.serve()
        let offer = try await initiator.requestIndex(since: nil)

        #expect(offer.items.map(\.originDeviceID) == [harness.serverIdentity.deviceID])
        await pair.close()
        _ = try? await served
    }

    private static func pinnedPair(_ harness: LoopbackHarness) async throws -> ConnectedPair {
        try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID])
        )
    }
}
