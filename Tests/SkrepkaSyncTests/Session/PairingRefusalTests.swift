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
    /// A failed payload clears the successful-connection interval without reviving handshake refusals.
    @Test("a committed merge followed by payload failure leaves sensible peer activity")
    func syncedThenFailed() {
        var activity = PeerActivity()
        let now = Date()
        for _ in 0..<3 {
            activity.note(.connecting, at: now)
            activity.note(.failed(SyncTLSError.handshakeIncomplete), at: now)
        }
        #expect(activity.pairingRefused)
        activity.note(.connecting, at: now)
        activity.note(.synced(learned: 2, changes: 3), at: now)
        #expect(!activity.pairingRefused)
        #expect(activity.firstSyncedAt == now)
        activity.note(.failed(ChannelError.ioOnClosedChannel), at: now)
        #expect(activity.firstSyncedAt == nil)
        #expect(activity.lastSyncedAt == now)
        #expect(activity.received == 3)
        #expect(!activity.pairingRefused)
        if case .failed = activity.link {} else { Issue.record("Expected the payload failure") }
        for _ in 0..<2 {
            activity.note(.connecting, at: now)
            activity.note(.failed(SyncTLSError.handshakeIncomplete), at: now)
        }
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
