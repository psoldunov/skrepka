import Foundation
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// What the daemon makes of a pairing for its clients. The pairing itself is
/// `SyncSession`'s, and tested there.
@Suite("Pairing over the bus", .temporaryFolders)
struct PairingMemberTests {
    // MARK: - Naming a proposal by its device

    @Test("an answer goes to the proposal of the device it names")
    func answerFindsTheDevicesProposal() {
        let mine = SyncFixtures.proposal(from: "a Mac")
        let state = SyncFixtures.state(proposals: [SyncFixtures.proposal(from: "a Deck"), mine])
        #expect(Daemon.proposal(with: mine.deviceID, in: state) == mine)
    }

    @Test("answering a device with nothing waiting is refused")
    func answeringNothingIsRefused() async throws {
        let daemon = try DaemonLifecycleTests.daemon()
        let answer = await daemon.answerPairing(
            deviceID: SyncFixtures.proposal(from: "a Mac").deviceID, accept: true)
        #expect(answer.ok == false)
        #expect(answer.detail == "no pairing is waiting for that device")
    }

    // MARK: - The words

    private static let oneSided = "may list this device as paired"

    @Test("turning an outgoing proposal down warns that the other device may list this one")
    func outgoingRefusalWarns() {
        let detail = Daemon.refusal(of: SyncFixtures.proposal(from: "a Mac", .outgoing))
        #expect(detail.hasPrefix(ActionDocument.refusedDetail))
        #expect(detail.contains(Self.oneSided))
    }

    /// The Settings window tells a plain refusal from a warning by comparing
    /// against the constant.
    @Test("turning an incoming proposal down says exactly that")
    func incomingRefusalIsPlain() {
        #expect(Daemon.refusal(of: SyncFixtures.proposal(from: "a Mac")) == ActionDocument.refusedDetail)
    }

    @Test("a pairing that could not be saved warns only where the other device may have saved it")
    func unsavedPairingWarnsOnce() {
        let error = SyncSessionError.notRecorded(CancellationError())
        let outgoing = Daemon.failure(error, of: SyncFixtures.proposal(from: "a Mac", .outgoing))
        let incoming = Daemon.failure(error, of: SyncFixtures.proposal(from: "a Mac"))
        #expect(outgoing.contains(Self.oneSided))
        #expect(incoming.hasPrefix("this device could not be recorded as paired"))
        #expect(!incoming.contains(Self.oneSided))
    }

    @Test("pairing with sync off says how to turn it on")
    func syncOffIsExplained() async throws {
        let daemon = try DaemonLifecycleTests.daemon()
        await #expect {
            _ = try await daemon.openPairing(for: .seconds(60))
        } throws: { error in
            String(describing: error).contains("skrepka config set sync.enabled on")
        }
    }

    // MARK: - The signal

    @Test("each request to pair is announced once, and this device's own not at all")
    func requestsAreAnnouncedOnce() async {
        let first = SyncFixtures.proposal(from: "a Mac")
        let second = SyncFixtures.proposal(from: "a Deck")
        let own = SyncFixtures.proposal(from: "a laptop", .outgoing)
        let (states, sink) = AsyncStream<SyncState>.makeStream()
        for proposals in [[first], [first, own], [first, second], [second]] {
            sink.yield(SyncFixtures.state(proposals: proposals))
        }
        sink.finish()

        var announced: [String] = []
        for await request in Daemon.requests(in: states) { announced.append(request.deviceID) }
        #expect(announced == [first.deviceID.hex, second.deviceID.hex])
    }

    // MARK: - The document

    @Test("a proposal is described with its code, and a name safe to print")
    func proposalDocument() {
        let proposal = SyncFixtures.proposal(from: "a rude Mac", named: "Evil\u{1B}[2J\nMac")
        let document = Daemon.document(proposal)
        #expect(document.deviceID == proposal.deviceID.hex)
        #expect(document.shortAuthString == "A3F2-91BC")
        #expect(document.direction == "incoming")
        #expect(document.expiresAt == SyncFixtures.now)
        #expect(document.name == "Evil[2J Mac")
    }

    @Test("the peer list carries the requests that wait here, and not this device's own")
    func waitingRequests() {
        let asked = SyncFixtures.proposal(from: "a Mac")
        let own = SyncFixtures.proposal(from: "a laptop", .outgoing)
        #expect(Daemon.waitingRequests(in: SyncFixtures.state(proposals: [own, asked])) == [asked])
    }

    @Test("a device known only by its fingerprint has no name")
    func fingerprintIsNoName() {
        #expect(Daemon.document(SyncFixtures.proposal(from: "a Mac", .outgoing)).name == nil)
    }
}
