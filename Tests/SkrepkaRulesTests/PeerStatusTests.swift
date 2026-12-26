import Foundation
import SkrepkaRules
import Testing

@Suite("Peer status")
struct PeerStatusTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(
        _ link: LinkStatus,
        isSighted: Bool = true,
        syncedSecondsAgo seconds: TimeInterval? = 90
    ) -> PeerStatus {
        PeerStatus(
            fingerprint: "ABABABAB",
            link: link,
            isSighted: isSighted,
            lastSyncedAt: seconds.map { Self.now - $0 },
            now: Self.now
        )
    }

    @Test(
        "a failure, then connecting, then out of reach, then the last exchange",
        arguments: [
            (.failed(.refused), "Turned the connection away. Check that Skrepka is running there.", .warning),
            (.failed(.notFound), LinkFailure.notFound.sentence, .warning),
            (.connecting, "Connecting…", .neutral),
            (.up, "Synced 1 minute ago", .good),
            (.idle, "Synced 1 minute ago", .neutral),
        ] as [(LinkStatus, String, PeerStatus.Level)])
    func inSight(link: LinkStatus, sentence: String, level: PeerStatus.Level) {
        #expect(status(link).sentence == sentence)
        #expect(status(link).level == level)
    }

    @Test(
        "a device off the network is away, unless the link says more than that",
        arguments: [
            (.failed(.noAnswer), LinkFailure.noAnswer.sentence),
            (.failed(.notFound), "Not on this network right now"),
            (.connecting, "Connecting…"),
            (.up, "Not on this network right now"),
        ] as [(LinkStatus, String)])
    func outOfSight(link: LinkStatus, sentence: String) {
        #expect(status(link, isSighted: false).sentence == sentence)
    }

    @Test(
        "how long ago, to the minute",
        arguments: [
            (-30, "Synced just now"), (59, "Synced just now"), (60, "Synced 1 minute ago"),
            (125, "Synced 2 minutes ago"), (3600, "Synced 1 hour ago"), (7300, "Synced 2 hours ago"),
            (90_000, "Synced more than a day ago"), (nil, "Paired — ABABABAB"),
        ] as [(TimeInterval?, String)])
    func lastExchange(secondsAgo: TimeInterval?, sentence: String) {
        #expect(status(.up, syncedSecondsAgo: secondsAgo).sentence == sentence)
    }

    @Test("a stranger shows its fingerprint, and whether it can be paired with")
    func strangers() {
        #expect(
            PeerStatus(strangerWithFingerprint: "CD", isAcceptingPairing: true).sentence
                == "On this network — CD")
        #expect(
            PeerStatus(strangerWithFingerprint: "CD", isAcceptingPairing: false).sentence
                == "Not accepting new pairings — CD")
    }

    @Test("the live-clipboard switch says why it is where it is")
    func livePush() {
        let pushes = "What you copy here goes straight to this device's clipboard."
        #expect(LivePushDefault.on.explanation(isOn: true, isChosen: false) == pushes)
        #expect(LivePushDefault.offBetweenAppleDevices.explanation(isOn: true, isChosen: true) == pushes)
        #expect(
            LivePushDefault.on.explanation(isOn: false, isChosen: true)
                == "Only history is shared with this device.")
        #expect(
            LivePushDefault.offBetweenAppleDevices.explanation(isOn: false, isChosen: false)
                .contains("Universal Clipboard already does this"))
        #expect(
            LivePushDefault.offForUnrecognisedPlatform.explanation(isOn: false, isChosen: false)
                .hasPrefix("Off until Skrepka knows what system this device runs."))
    }

    @Test("a link crosses the bus unchanged, and a word from a newer daemon still reads")
    func linkCoding() throws {
        for link in [.idle, .connecting, .up] + LinkFailure.allCases.map(LinkStatus.failed) {
            let data = try JSONEncoder().encode(link)
            #expect(try JSONDecoder().decode(LinkStatus.self, from: data) == link)
        }
        let newer = [
            (#"{"state":"failed","failure":"tooOld"}"#, LinkStatus.failed(.other)),
            (#"{"state":"paused"}"#, .idle),
        ]
        for (json, link) in newer {
            #expect(try JSONDecoder().decode(LinkStatus.self, from: Data(json.utf8)) == link)
        }
    }
}
