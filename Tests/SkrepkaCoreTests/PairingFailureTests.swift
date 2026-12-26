import SkrepkaSync
import Testing

@testable import SkrepkaCore

@Suite("Why pairing failed")
struct PairingFailureTests {
    private func text(_ error: any Error, on platform: PeerPlatform = .macos) -> String {
        PairingFailure(error, pairingWith: "Studio", on: platform).description
    }

    /// NixOS ships its firewall on and dropping, so a silent Linux machine gets
    /// what to open there.
    @Test("a Linux machine that does not answer gets the ports to open, and a Mac does not")
    func noAnswer() {
        let error = SyncSessionError.unreachable(.noAnswer, pairingPort: 27183, syncPort: 27182)
        #expect(text(error, on: .linux).contains("TCP ports 27182–27183 and UDP 5353"))
        #expect(text(error, on: .linux).contains("programs.skrepka.openFirewall = true"))
        #expect(!text(error).contains("TCP"))
    }

    @Test(
        "each failure says what to do next",
        arguments: [
            (SyncSessionError.notVisible, "same network"),
            (SyncSessionError.notAcceptingPairing, "Allow new devices to pair there first"),
            (SyncSessionError.busy, "Finish that one first"),
            (SyncSessionError.timedOut, "unpair it there"),
            (
                SyncSessionError.unreachable(.refused, pairingPort: 2, syncPort: 1),
                "allow pairing there again"
            ),
            (PairingError.rejectedByPeer, "turned down"),
            (SyncTLSError.handshakeTimedOut, "Could not pair with Studio. The secure connection"),
        ] as [(any Error, String)])
    func nextStep(error: any Error, says: String) {
        #expect(text(error).contains(says))
    }
}
