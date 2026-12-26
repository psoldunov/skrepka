import Foundation
import SkrepkaIPC
import SkrepkaRules
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// For a moment during an upgrade the daemon and its clients are of different
/// ages. Interface version 7 is what 0.5.1 shipped.
@Suite("Documents across an upgrade")
struct DocumentUpgradeTests {
    /// What a 0.5.1 client decodes, member for member.
    private struct Version7Peer: Decodable {
        let deviceID, fingerprint, platform, linkState: String
        let name, livePushChoice, livePushDefault: String?
        let isPaired, isSighted, isAcceptingPairing, livePush: Bool
        let lastSyncedAt: Date?
    }

    private struct Version7Diagnostics: Decodable {
        let daemonVersion, deviceFingerprint: String
        let session: DiagnosticsDocument.Session
        let network: DiagnosticsDocument.Network
        let storage: DiagnosticsDocument.Storage
        let problems: [String]
    }

    /// The history figures as 0.3.0 to 0.5.1 decode them.
    private struct Version7Counts: Decodable {
        let entries, pinned, images: Int
    }

    @Test("history figures read in both directions, and only a failure adds a key")
    func historyCounts() throws {
        typealias Counts = SettingsDocument.HistoryCounts
        let encoder = SkrepkaDocumentCoding.encoder()
        let decoder = SkrepkaDocumentCoding.decoder()
        let old = #"{"entries":4,"images":1,"pinned":2}"#
        let counted = Counts(entries: 4, pinned: 2, images: 1)
        #expect(try decoder.decode(Counts.self, from: Data(old.utf8)) == counted)
        let json = try #require(String(data: try encoder.encode(counted), encoding: .utf8))
        #expect(!json.contains("problem"))

        let failed = try encoder.encode(Counts(entries: 0, pinned: 0, images: 0, problem: "locked"))
        let read = try decoder.decode(Version7Counts.self, from: failed)
        #expect(read.entries + read.pinned + read.images == 0)
        #expect(try decoder.decode(Counts.self, from: failed).problem == "locked")
    }

    @Test("a 0.5.1 client reads a new daemon's peer, its failure included")
    func oldClientReadsNewPeer() throws {
        var activity = PeerActivity()
        activity.note(.synced(learned: 1), at: SyncFixtures.now)
        activity.note(.failed(DiscoveryError.resolutionTimedOut(peer: "mac")), at: SyncFixtures.now)
        let mac = SyncFixtures.paired("a paired Mac", named: "BigMac")
        let json = try SkrepkaDocumentCoding.encoder()
            .encode(Daemon.document(SyncFixtures.peer(mac, activity: activity)))
        let read = try SkrepkaDocumentCoding.decoder().decode(Version7Peer.self, from: json)
        #expect(read.linkState == "failed: \(LinkFailure.notFound.sentence)")
        #expect(read.livePush)
        #expect(read.livePushDefault == "on")
        #expect(read.lastSyncedAt == SyncFixtures.now)
    }

    @Test(
        "a new client reads a 0.5.1 daemon's peer from its link string",
        arguments: [
            ("idle", "Synced 1 minute ago"),
            ("connecting", "Connecting…"),
            ("synced, learned 3", "Synced 1 minute ago"),
            ("failed: no answer — it may be asleep", "no answer — it may be asleep"),
        ])
    func newClientReadsOldPeer(linkState: String, sentence: String) throws {
        let json = """
            {"deviceID":"ab","fingerprint":"AB","isAcceptingPairing":false,"isPaired":true,\
            "isSighted":true,"lastSyncedAt":"2026-01-02T03:04:05Z","linkState":"\(linkState)",\
            "livePush":true,"livePushChoice":"on","livePushDefault":"on","name":"mac","platform":"macos"}
            """
        let peer = try SkrepkaDocumentCoding.decoder().decode(PeerDocument.self, from: Data(json.utf8))
        #expect(peer.link == nil)
        let synced = try #require(peer.lastSyncedAt)
        #expect(peer.status(now: synced + 90).sentence == sentence)
    }

    private static let facts = """
        "daemonVersion":"0.5.1","deviceFingerprint":"AB",\
        "network":{"isPublished":true,"pairedCount":0,"responder":"avahi","sightedCount":0},\
        "session":{"backendName":"none","isBlocking":true,"isXWaylandFallback":false,"restarts":0,\
        "waylandGlobals":[]},"storage":{"itemCount":7,"mode":"0600","path":"/h.sqlite"}
        """

    @Test("a diagnostics document reads in both directions, and `problems` stays a list of sentences")
    func diagnostics() throws {
        let old = try SkrepkaDocumentCoding.decode(
            DiagnosticsDocument.self, from: #"{\#(Self.facts),"problems":["No protocol."],"version":7}"#)
        #expect(old.findings == nil)
        #expect(old.problems == ["No protocol."])

        let new = DiagnosticsDocument(
            daemonVersion: "0.6.0",
            deviceFingerprint: "AB",
            session: old.session,
            network: old.network,
            storage: old.storage,
            findings: [.init(headline: "Blind", detail: "No protocol.", isBlocking: true)])
        let read = try SkrepkaDocumentCoding.decoder().decode(
            Version7Diagnostics.self, from: Data(try SkrepkaDocumentCoding.encode(new).utf8))
        #expect(read.problems == ["No protocol."])
        #expect(read.deviceFingerprint == new.deviceFingerprint)
        #expect(read.session == new.session)
        #expect(read.network == new.network)
        #expect(read.storage == new.storage)
    }
}
