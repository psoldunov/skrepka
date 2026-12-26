import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

/// Original push arrival carried through the fetched-payload handover boundary.
@Suite("SyncSession push arrival", .temporaryFolders)
struct SyncSessionPushArrivalTests {
    /// Compares fetched-handover arrival against a later foreign-copy time.
    @Test("A fetched handover reports arrival before a later foreign copy")
    func fetchedHandoverRetainsArrival() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        try await beta.whenSynced(with: alpha)
        let hash = String(repeating: "a", count: 64)
        let arrivedAt = SyncFixtures.epoch
        await beta.session.awaitPush(hash, arrivedAt: arrivedAt)
        let foreignCopyAt = arrivedAt.addingTimeInterval(1)
        let meta = SyncFixtures.meta(
            hash,
            origin: alpha.deviceID,
            representations: [
                RepresentationDescriptor(
                    key: RepresentationKey(canonical: "text/plain;charset=utf-8"), byteCount: 1)
            ]
        )
        try await beta.session.deliverFetched(meta, from: alpha.deviceID)
        try await beta.clipboard.received(hash)
        let deliveredArrival = try #require(await beta.clipboard.arrivals[hash])
        #expect(deliveredArrival == arrivedAt)
        #expect(deliveredArrival < foreignCopyAt)
    }

}

/// Drives the agreed fetched-handover seam without network timing dependencies.
extension SyncSession {
    /// Records a push before the simulated payload fetch pauses.
    /// - Parameters:
    ///   - hash: The pushed content hash.
    ///   - arrivedAt: The push's original local arrival time.
    fileprivate func awaitPush(_ hash: String, arrivedAt: Date) {
        gate.noteAwaitingBytes(hash, at: arrivedAt)
    }

    /// Delivers the fetched bytes through the active session's handover path.
    /// - Parameters:
    ///   - meta: The pushed row whose payload is now ready.
    ///   - sender: The paired sender.
    /// - Throws: A test requirement failure if sync is no longer active.
    fileprivate func deliverFetched(_ meta: SyncClipMeta, from sender: SyncDeviceID) async throws {
        let id = try #require(stack?.id)
        await handOver(
            meta,
            [RepresentationKey(canonical: "text/plain;charset=utf-8"): Data([1])],
            from: sender,
            stack: id
        )
    }
}
