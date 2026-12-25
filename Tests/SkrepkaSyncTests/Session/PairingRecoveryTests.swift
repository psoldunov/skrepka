import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaSync

@Suite(.temporaryFolders)
struct PairingRecoveryTests {
    @Test("Pairing again replaces the surviving outbound link")
    func pairingReplacesLink() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        let previous = await alpha.session.stack?.links[beta.deviceID]
        try await beta.session.unpair(alpha.deviceID)
        try await beta.pair(with: alpha)
        let current = await alpha.session.stack?.links[beta.deviceID]
        #expect(previous !== current)
    }
    @Test("Repeated refusal is reported and pairing again clears it")
    func refusedPairingIsReported() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        try await beta.session.unpair(alpha.deviceID)
        await alpha.session.resync()
        let refuses: @Sendable (SyncState) -> Bool = { state in
            state.problems.contains {
                if case .pairingRefused(let peer, _) = $0 { return peer == beta.deviceID }
                return false
            }
        }
        try await Deadline.run(.seconds(40), expiry: HarnessTimeout()) {
            for await state in await alpha.session.states() where refuses(state) { return }
            throw HarnessTimeout()
        }
        try await beta.pair(with: alpha)
        try await alpha.whenSynced(with: beta)
        #expect(await alpha.session.state.problems.isEmpty)
    }
    @Test("A returning peer wakes the retry delay before it expires")
    func restartWakesRetry() async throws {
        let (alpha, beta) = try await twoDevices()
        try await alpha.pair(with: beta)
        try await alpha.whenSynced(with: beta)
        let before = await alpha.session.state.peer(beta.deviceID)?.activity.lastSyncedAt
        let link = try #require(await alpha.session.stack?.links[beta.deviceID])
        try await beta.session.setEnabled(false)
        await alpha.session.resync()
        try await Deadline.run(.seconds(20), expiry: HarnessTimeout()) {
            while await link.retryDelay() < .seconds(15) {
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        try await beta.session.setEnabled(true)
        try await Deadline.run(.seconds(4), expiry: HarnessTimeout()) {
            try await alpha.when { $0.peer(beta.deviceID)?.activity.lastSyncedAt != before }
        }
    }
}
