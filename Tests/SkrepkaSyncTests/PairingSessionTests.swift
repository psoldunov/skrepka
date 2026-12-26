import Foundation
import Testing

@testable import SkrepkaSync

/// Design §9's anti-downgrade rules, and the checks a `pairRequest` gets before
/// a human is shown anything.
@Suite("Pairing session")
struct PairingSessionTests {
    private static let local = try? DeviceCertificate.generate()
    private static let remote = try? DeviceCertificate.generate()

    /// The session of this suite's local device.
    ///
    /// - Returns: A session holding the local certificate.
    /// - Throws: When the certificate could not be generated.
    private func session() throws -> PairingSession {
        TunnelBindingTests.session(try #require(Self.local))
    }

    // MARK: - The high-water mark

    @Test("A peer offering less than the highest version it has spoken is refused")
    func refusesProtocolDowngrade() {
        #expect(
            throws: PairingError.protocolDowngrade(offered: .v1, remembered: .init(rawValue: 3))
        ) {
            try PairingSession.verifyNoDowngrade(offered: .v1, remembered: ProtocolVersion(rawValue: 3))
        }
    }

    @Test("The same version, a higher one, and first contact all pass")
    func acceptsSameOrHigherOrUnknown() throws {
        try PairingSession.verifyNoDowngrade(offered: .v1, remembered: .v1)
        try PairingSession.verifyNoDowngrade(offered: ProtocolVersion(rawValue: 4), remembered: .v1)
        try PairingSession.verifyNoDowngrade(offered: .v1, remembered: nil)
    }

    @Test("The in-memory trust store keeps no version for a device that is not paired")
    func inMemoryStoreIgnoresAnUnpairedVersion() async throws {
        let trust = InMemoryTrustStore()
        let stranger = try #require(Self.remote).deviceID

        await trust.recordProtocolVersion(.v1, for: stranger)

        #expect(await trust.highestProtocolVersion(for: stranger) == nil)
    }

    // MARK: - The pair request

    @Test("A well-formed request produces a proposal and a string")
    func acceptsAWellFormedRequest() throws {
        let remote = try #require(Self.remote)
        let now = Date()
        let request = SyncMessage.pairRequest(
            PairRequest(
                deviceID: remote.deviceID,
                deviceName: "peer",
                platform: .linux,
                certificateDER: remote.certificateDER,
                pairedAt: now
            )
        )
        let proposal = try session().proposal(
            for: request,
            presentedCertificateDER: remote.certificateDER,
            now: now
        )
        #expect(proposal.peer.deviceID == remote.deviceID)
        #expect(proposal.peer.platform == .linux)
        #expect(proposal.shortAuthenticationString.count == 19)
    }

    @Test("A request whose certificate does not hash to the claimed identity is refused")
    func rejectsACertificateThatDoesNotMatchTheClaim() throws {
        let remote = try #require(Self.remote)
        let claimed = try #require(Self.local).deviceID
        let now = Date()
        let request = SyncMessage.pairRequest(
            PairRequest(
                deviceID: claimed,
                deviceName: "peer",
                platform: .linux,
                certificateDER: remote.certificateDER,
                pairedAt: now
            )
        )
        #expect(
            throws: PairingError.certificateDoesNotMatchClaim(claimed: claimed, derived: remote.deviceID)
        ) {
            // Presented and carried agree, so the tunnel binding passes and the
            // claim is what this test is left pinning.
            _ = try session().proposal(
                for: request,
                presentedCertificateDER: remote.certificateDER,
                now: now
            )
        }
    }

    @Test("A request older than the freshness window is refused")
    func rejectsAStaleRequest() throws {
        let remote = try #require(Self.remote)
        let now = Date()
        let pairedAt = now.addingTimeInterval(-SyncLimits.pairingFreshnessWindow - 1)
        let request = SyncMessage.pairRequest(
            PairRequest(
                deviceID: remote.deviceID,
                deviceName: "peer",
                platform: .linux,
                certificateDER: remote.certificateDER,
                pairedAt: pairedAt
            )
        )
        // Named rather than `(any Error).self`: four guards run before this one,
        // so "it threw something" would still pass with the freshness check
        // deleted, which is the one thing this test exists to notice.
        #expect(throws: PairingError.stalePairingTimestamp(pairedAt: pairedAt, now: now)) {
            _ = try session().proposal(
                for: request,
                presentedCertificateDER: remote.certificateDER,
                now: now
            )
        }
    }

    @Test("A device is refused a pairing with itself")
    func rejectsSelfPairing() throws {
        let local = try #require(Self.local)
        let now = Date()
        let request = SyncMessage.pairRequest(
            PairRequest(
                deviceID: local.deviceID,
                deviceName: "me",
                platform: .macos,
                certificateDER: local.certificateDER,
                pairedAt: now
            )
        )
        #expect(throws: PairingError.selfPairing(deviceID: local.deviceID)) {
            _ = try session().proposal(
                for: request,
                presentedCertificateDER: local.certificateDER,
                now: now
            )
        }
    }

    @Test("Anything that is not a pairRequest is refused")
    func rejectsTheWrongMessage() throws {
        let remote = try #require(Self.remote)
        #expect(
            throws: SyncProtocolError.unexpectedMessage(expected: .pairRequest, got: .ping)
        ) {
            _ = try session().proposal(
                for: .ping(nonce: 1),
                presentedCertificateDER: remote.certificateDER,
                now: Date()
            )
        }
    }
}
