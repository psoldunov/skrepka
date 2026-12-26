import Foundation
import SkrepkaTestSupport
import Testing

@testable import SkrepkaLinuxUI

@Suite("Remote Desktop paste requests", .temporaryFolders)
struct RemoteDesktopPasterTests {
    @Test("refusing keyboard control prevents another portal prompt until automatic paste is reset")
    func refusalIsRemembered() throws {
        let portal = FakeRemoteDesktopPortal()
        let paster = RemoteDesktopPaster(
            connection: { nil }, requester: portal.request, injector: portal.inject)
        var results: [Result<Void, any Error>] = []

        paster.paste { results.append($0) }
        portal.succeedCreation()
        portal.respond(code: 1)

        #expect(results.count == 1)
        let refusal = try #require(results[0].failure as? PasteFailure)
        #expect(refusal.shouldNotify)
        #expect(refusal.description.contains("Paste automatically"))
        paster.paste { results.append($0) }
        #expect(portal.methods == ["CreateSession", "SelectDevices"])
        #expect(results.count == 2)

        paster.setAutomaticPasteEnabled(false)
        paster.setAutomaticPasteEnabled(true)
        paster.paste { results.append($0) }
        #expect(portal.methods.last == "CreateSession")
    }

    @Test("a non-refusal response remains retryable")
    func endedResponseIsTransient() throws {
        let portal = FakeRemoteDesktopPortal()
        let paster = RemoteDesktopPaster(
            connection: { nil }, requester: portal.request, injector: portal.inject)
        var results: [Result<Void, any Error>] = []

        paster.paste { results.append($0) }
        portal.succeedCreation()
        portal.respond(code: 2)

        let failure = try #require(results.first?.failure as? PasteFailure)
        #expect(failure.description != PasteFailure.consentRefused.description)
        paster.paste { results.append($0) }
        #expect(portal.methods.last == "CreateSession")
    }

    @Test("a first grant waits for focus before injecting")
    func firstGrantWaitsBeforeInjecting() {
        let portal = FakeRemoteDesktopPortal()
        // An empty state directory rather than the default store: a first
        // grant is one with no token saved, and the default reads the real
        // `~/.local/state/skrepka`, which holds one on any machine where the
        // app has pasted before — the test then took the restored path.
        let stateDirectory = TemporaryFolders.path("state")
        let paster = RemoteDesktopPaster(
            connection: { nil },
            tokenStore: RestoreTokenStore(environment: ["XDG_STATE_HOME": stateDirectory.path]),
            requester: portal.request,
            injector: portal.inject)

        paster.paste { _ in }
        portal.succeedCreation()
        portal.respond(code: 0)
        portal.succeedStart()

        #expect(portal.injectedSessions.isEmpty)
        paster.injectPending(session: "/session/skrepka", closeAfter: false)
        #expect(portal.injectedSessions == ["/session/skrepka"])
    }

    @Test("a token-restored grant injects without waiting")
    func restoredGrantInjectsImmediately() throws {
        let stateDirectory = TemporaryFolders.path("state")
        let tokenStore = RestoreTokenStore(environment: ["XDG_STATE_HOME": stateDirectory.path])
        try tokenStore.save("saved-token")
        let portal = FakeRemoteDesktopPortal()
        let paster = RemoteDesktopPaster(
            connection: { nil }, tokenStore: tokenStore, requester: portal.request, injector: portal.inject)

        paster.paste { _ in }
        portal.succeedCreation()
        portal.respond(code: 0)
        portal.succeedStart()

        #expect(portal.injectedSessions == ["/session/skrepka"])
    }

    @Test("a state directory that is no absolute path is ignored", arguments: ["", "state"])
    func relativeStateDirectoryIsIgnored(stateHome: String) throws {
        let home = TemporaryFolders.path("home")
        try RestoreTokenStore(environment: ["HOME": home.path]).save("saved-token")
        let store = RestoreTokenStore(environment: ["HOME": home.path, "XDG_STATE_HOME": stateHome])
        #expect(store.load() == "saved-token")
    }

    @Test("a portal Closed signal invalidates the cached session")
    func closedSessionIsDropped() {
        let portal = FakeRemoteDesktopPortal()
        let paster = RemoteDesktopPaster(
            connection: { nil }, requester: portal.request, injector: portal.inject)

        paster.paste { _ in }
        portal.succeedCreation()
        portal.respond(code: 0)
        portal.succeedStart()
        paster.sessionDidClose("/session/skrepka")
        paster.paste { _ in }

        #expect(portal.methods.last == "CreateSession")
    }

    @Test("closing a temporary session leaves the cached session active")
    func temporaryCloseKeepsCachedSession() {
        var closed: [String] = []
        let paster = RemoteDesktopPaster(connection: { nil }, closer: { closed.append($0) })
        paster.session = "/session/cached"

        paster.close("/session/temporary")

        #expect(paster.session == "/session/cached")
        #expect(closed == ["/session/temporary"])
    }

    @Test("replacing a delayed close closes the previous temporary session")
    func delayedCloseReplacement() {
        var closed: [String] = []
        let portal = FakeRemoteDesktopPortal()
        let paster = RemoteDesktopPaster(
            connection: { nil }, injector: portal.inject, closer: { closed.append($0) })

        paster.inject(session: "/session/first", closeAfter: true) { _ in }
        paster.inject(session: "/session/second", closeAfter: true) { _ in }

        #expect(closed == ["/session/first"])
        #expect(paster.pendingCloseSession == "/session/second")
    }

    @Test("a newer paste supersedes the pending paste and injects only once")
    func pendingPasteIsCoalesced() throws {
        let portal = FakeRemoteDesktopPortal()
        let paster = RemoteDesktopPaster(
            connection: { nil }, requester: portal.request, injector: portal.inject)
        var first: Result<Void, any Error>?
        var second: Result<Void, any Error>?

        paster.paste { first = $0 }
        paster.paste { second = $0 }

        let firstFailure = try #require(first?.failure as? PasteFailure)
        #expect(!firstFailure.shouldNotify)
        portal.succeedCreation()
        portal.respond(code: 0)
        portal.succeedStart()
        paster.injectPending(session: "/session/skrepka", closeAfter: false)

        #expect(portal.injectedSessions == ["/session/skrepka"])
        #expect(second?.isSuccess == true)
    }
}

private final class FakeRemoteDesktopPortal {
    typealias Reply = PortalRequest.Completion

    private var replies: [Reply] = []
    private(set) var methods: [String] = []
    private(set) var injectedSessions: [String] = []

    func request(method: String, values _: [DBusValue], completion: @escaping Reply) {
        methods.append(method)
        replies.append(completion)
    }

    func inject(session: String, completion: @escaping RemoteDesktopPaster.Completion) {
        injectedSessions.append(session)
        completion(.success(()))
    }

    func succeedCreation() {
        respond(code: 0, results: ["session_handle": .string("/session/skrepka")])
    }

    func succeedStart() {
        respond(code: 0, results: ["devices": .uint32(RemoteDesktopPortalPayload.keyboard)])
    }

    func respond(code: UInt32, results: [String: DBusValue] = [:]) {
        replies.removeFirst()(.success(PortalResponse(code: code, results: results)))
    }
}

extension Result {
    fileprivate var failure: Failure? {
        guard case .failure(let error) = self else { return nil }
        return error
    }

    fileprivate var isSuccess: Bool {
        guard case .success = self else { return false }
        return true
    }
}
