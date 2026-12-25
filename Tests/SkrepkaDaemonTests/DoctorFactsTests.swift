import Foundation
import SkrepkaCore
import SkrepkaRules
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaLinuxPlatform
@testable import SkrepkaSync

@Suite("What doctor makes of the facts")
struct DoctorFactsTests {
    private static let mac = SyncFixtures.paired("a paired Mac", named: "BigMac")

    private static func session(
        problem: LinuxCaptureProblem? = nil,
        isXWaylandFallback: Bool = false
    ) -> SessionProbe.Report {
        SessionProbe.Report(
            backend: problem?.isBlocking == true ? nil : isXWaylandFallback ? .xFixes : .extDataControl,
            waylandGlobals: [],
            waylandDisplay: "wayland-0",
            x11Display: ":0",
            desktop: nil,
            problem: problem
        )
    }

    private static func problems(
        session: SessionProbe.Report? = session(),
        isBackendRunning: Bool = true,
        isShellExtensionLive: Bool = false,
        storageError: (any Error)? = nil,
        sync: SyncState? = SyncFixtures.state(),
        port: Int? = nil,
        clock: ClockCheck.Finding = .synchronised
    ) -> [DiagnosticsProblem] {
        DoctorFacts(
            session: session,
            isBackendRunning: isBackendRunning,
            isShellExtensionLive: isShellExtensionLive,
            storageError: storageError,
            sync: sync,
            wantedPorts: ListenerPorts(configured: port),
            firewall: FirewallAdvice(family: .nixos),
            clock: clock,
            now: SyncFixtures.now
        ).problems
    }

    @Test("a peer refusing the pairing is a problem with an actionable remedy")
    func refusedPairing() {
        let state = SyncFixtures.state(problems: [.pairingRefused(Self.mac.deviceID, name: "BigMac")])
        let found = Self.problems(sync: state)
        #expect(found == [.pairingRefused(name: "BigMac")])
        #expect(found.first?.remedy.contains("Pair the devices again") == true)
    }

    @Test("a machine where everything works has none, and sync that is off is not a problem")
    func healthy() {
        #expect(Self.problems().isEmpty)
        #expect(Self.problems(session: Self.session(problem: .deprecatedProtocolOnly)).isEmpty)
        #expect(Self.problems(sync: nil, clock: .unknown(reason: "no systemd")).isEmpty)
    }

    @Test("a session that cannot be watched leads, whatever else is wrong")
    func blockedSession() {
        let found = Self.problems(
            session: Self.session(problem: .gnomeWithoutShellExtension),
            storageError: CancellationError(),
            clock: .notSynchronised)
        #expect(
            found == [
                .clipboardNeedsShellExtension, .storageUnreadable(reason: "CancellationError()"),
                .clockNotSet,
            ])
        #expect(Self.problems(session: nil, isBackendRunning: false) == [.clipboardNotWatched])
    }

    @Test("a backend that would not start is a problem, unless the Shell extension captures")
    func backendDown() {
        #expect(Self.problems(isBackendRunning: false) == [.clipboardNotWatched])
        #expect(Self.problems(isBackendRunning: false, isShellExtensionLive: true).isEmpty)
    }

    @Test("reading through XWayland is a problem until the Shell extension covers for it")
    func xwayland() {
        let session = Self.session(isXWaylandFallback: true)
        #expect(Self.problems(session: session) == [.waylandCopiesUnseen])
        #expect(Self.problems(session: session, isShellExtensionLive: true).isEmpty)
    }

    @Test("a live Shell extension settles a session that offers nothing else to watch")
    func extensionAlone() {
        let session = Self.session(problem: .gnomeWithoutShellExtension)
        #expect(Self.problems(session: session, isShellExtensionLive: true).isEmpty)
    }

    @Test("an absent peer, a pairing left one-sided, and a port that was taken")
    func peers() {
        let deck = SyncFixtures.paired("a Deck", named: "steamdeck")
        let state = SyncFixtures.state(
            syncPort: 40123,
            peers: [SyncFixtures.peer(Self.mac, isSighted: false)],
            problems: [.oneSidedPairing(deck.deviceID, name: "steamdeck")])
        let found = Self.problems(sync: state, port: 7011)
        let command = "skrepka unpair \(deck.deviceID.fingerprint)"
        #expect(
            found == [
                .oneSidedPairing(name: "steamdeck", clearedBy: command),
                .portTaken(use: "sync", wanted: 7011, bound: 40123),
                .peersAbsent(["BigMac"]),
            ])
        #expect(found.first?.detail.contains("`\(command)`") == true)
    }

    @Test("a peer that never connects back comes with how to open this machine's firewall")
    func silentPeer() {
        var activity = PeerActivity()
        activity.firstSyncedAt = SyncFixtures.now - 600
        let found = Self.problems(
            sync: SyncFixtures.state(peers: [SyncFixtures.peer(Self.mac, activity: activity)]))
        #expect(found.count == 1)
        #expect(found.first?.detail.contains("BigMac") == true)
        #expect(found.first?.detail.contains("programs.skrepka.openFirewall") == true)
    }

    @Test("a responder that refuses is one problem, and an unpublished device without one is another")
    func responder() {
        let refused = DiscoveryError.resolutionTimedOut(peer: "avahi")
        let state = SyncFixtures.state(
            isPublished: false,
            problems: [.discovery(refused), .publishing(refused, willRetry: true)])
        #expect(Self.problems(sync: state) == [.networkUnseen(reason: String(describing: refused))])
        #expect(Self.problems(sync: SyncFixtures.state(isPublished: false)) == [.notVisible])
    }

    @Test("a port that could not be opened is the reason nobody finds this device, not a firewall")
    func listenerFailure() {
        let state = SyncFixtures.state(
            syncPort: nil, isPublished: false, problems: [.listener(CancellationError())])
        #expect(Self.problems(sync: state) == [.listenerFailed(reason: "CancellationError()")])
    }
}
