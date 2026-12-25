import Foundation
import NIOCore
import Testing

@testable import SkrepkaSync

struct PairingRefusalTests {
    @Test("Repeated failed secure handshakes become a pairing problem, cleared by a connection")
    func persistentRefusal() {
        var activity = PeerActivity()
        for attempt in 1...3 {
            activity.note(.connecting, at: Date())
            activity.note(.failed(SyncTLSError.handshakeIncomplete), at: Date())
            #expect(activity.pairingRefused == (attempt == 3))
        }
        activity.note(.synced(learned: 0), at: Date())
        #expect(!activity.pairingRefused)
    }
    @Test("A closed first write counts as a refused handshake, not a failed live connection")
    func alertRacesFirstWrite() {
        var activity = PeerActivity()
        for _ in 0..<3 {
            activity.note(.connecting, at: Date())
            activity.note(.failed(ChannelError.ioOnClosedChannel), at: Date())
        }
        #expect(activity.pairingRefused)
        activity.note(.synced(learned: 0), at: Date())
        activity.note(.failed(ChannelError.ioOnClosedChannel), at: Date())
        #expect(!activity.pairingRefused)
    }
}
