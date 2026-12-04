import Foundation
import Testing

@testable import SkrepkaSync

/// An index too large for one frame, and a peer that never stops paging.
@Suite("Paged index offers")
struct IndexPagingTests {
    /// Four representations make one entry 65 decoded values, so this many
    /// entries pass ``SyncLimits/maximumWireItemCount`` in a single frame.
    private static let largeHistory = 20_000

    /// Checks that every item and tombstone survives a paged request over TLS.
    @Test("A history too large for one frame arrives whole over the wire")
    func aLargeIndexArrivesWhole() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID])
        )
        let store = FakeHistoryStore(
            items: (0..<Self.largeHistory).map(Self.richMeta),
            tombstones: (0..<100).map {
                SyncFixtures.tombstone(String(format: "%064x", Self.largeHistory + $0))
            }
        )
        let responder = harness.responder(for: pair.serverSide, store: store)
        let initiator = try harness.initiator(
            for: pair.client, expecting: harness.serverIdentity.deviceID)

        async let served: Void = try responder.serve()
        let timeout = Task {
            try await Task.sleep(for: .seconds(20))
            await pair.close()
        }
        defer { timeout.cancel() }
        let offer = try await initiator.requestIndex(since: nil)

        #expect(offer.items.count == Self.largeHistory)
        #expect(offer.tombstones.count == 100)
        await pair.close()
        _ = try? await served
    }

    /// Drives a connection that sends more than the maximum number of index pages.
    @Test("A peer that never marks a page final is cut off")
    func endlessPagesAreRefused() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID])
        )
        let initiator = try harness.initiator(
            for: pair.client, expecting: harness.serverIdentity.deviceID)

        let offer = Task { try await initiator.requestIndex(since: nil) }
        _ = try await pair.serverSide.receive()
        // Paced, so the asking side keeps up and its inbound queue never fills:
        // what ends the exchange has to be the page count and nothing else.
        for _ in 0..<SyncLimits.maximumIndexPages {
            try await pair.serverSide.send(.indexOffer(items: [], tombstones: [], isFinal: false))
            try await Task.sleep(for: .milliseconds(5))
        }

        await #expect(throws: SyncProtocolError.indexOfferTooLarge) { _ = try await offer.value }
        await pair.close()
    }

    /// One entry as a rich pasteboard item describes it.
    private static func richMeta(_ index: Int) -> SyncClipMeta {
        SyncFixtures.meta(
            String(format: "%064x", index),
            representations: ["text/plain;charset=utf-8", "text/html", "text/rtf", "image/png"].map {
                RepresentationDescriptor(key: RepresentationKey(canonical: $0), byteCount: 6)
            }
        )
    }
}
