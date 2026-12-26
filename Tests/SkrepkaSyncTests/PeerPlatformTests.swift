import Foundation
import Testing

@testable import SkrepkaSync

/// The one rule that makes design §3 enforceable rather than aspirational.
@Suite("Peer platform")
struct PeerPlatformTests {
    /// The default is symmetric, so two peers reach the same conclusion without
    /// negotiating it.
    @Test("The default does not depend on which peer asks")
    func livePushDefaultIsSymmetric() {
        for local in PeerPlatform.allCases {
            for remote in PeerPlatform.allCases {
                #expect(
                    LivePushSetting(local: local, remote: remote).isOn
                        == LivePushSetting(local: remote, remote: local).isOn
                )
            }
        }
    }

    /// A peer advertising a platform added after this build shipped is still a
    /// peer worth talking to; it just does not get live push by default.
    @Test("An unrecognised platform decodes as unknown rather than failing")
    func unrecognisedPlatformsDecodeAsUnknown() {
        #expect(PeerPlatform(wireValue: "macos") == .macos)
        #expect(PeerPlatform(wireValue: "linux") == .linux)
        #expect(PeerPlatform(wireValue: "visionos") == .unknown)
        #expect(PeerPlatform(wireValue: "") == .unknown)
        #expect(PeerPlatform(wireValue: "MACOS") == .unknown)
    }
}
