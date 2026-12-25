import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

@Suite(.temporaryFolders)
struct PeerLinkRetryTests {
    @Test("Evidence received while reporting an unreachable attempt survives until retry")
    /// Verifies that a reachability hint received before backoff is preserved.
    func evidenceDuringFailureReport() async throws {
        let (alpha, beta) = try await twoDevices()
        let runtime = try #require(await alpha.session.stack?.runtime)
        let reporting = Checkpoint()
        let (attempts, attempted) = AsyncStream<Void>.makeStream()
        let link = PeerLink(
            peerDeviceID: beta.deviceID,
            runtime: runtime,
            resolve: { throw DiscoveryError.resolutionTimedOut(peer: "beta") },
            onEvent: { event in
                if case .connecting = event { attempted.yield() }
                if case .failed = event { await reporting.pass() }
            },
            onPushFetched: { _, _ in }
        )
        await link.start()
        _ = try await attempts.next()
        await reporting.reached()
        await link.retryNow()
        await reporting.open()
        do {
            _ = try await attempts.next(within: .seconds(1))
        } catch {
            await link.stop()
            throw error
        }
        await link.stop()
    }
}
