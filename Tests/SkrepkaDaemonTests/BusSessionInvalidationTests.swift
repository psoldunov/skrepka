import Foundation
import Glibc
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

/// What ``BusSession/invalidate()`` does with nothing cached, and what it and
/// ``BusSession/stop()`` do to a call whose handshake is still in flight.
///
/// No session here asks for the machine's own buses, for the reason
/// `BusSessionTests` gives. The first half points at an address nothing can be
/// listening on; the second starts a ``PrivateBus`` and suspends its process,
/// which holds a handshake open for as long as the test needs: the kernel
/// accepts the socket, and nobody answers on it.
@Suite("Bus session invalidation", .temporaryFolders, .timeLimit(.minutes(1)))
struct BusSessionInvalidationTests {
    /// A session pointed at a socket that cannot exist, on every machine.
    static func deadSession() -> BusSession {
        BusSession(bus: .session, address: BusSessionTests.deadAddress)
    }

    @Test("invalidate is idempotent")
    func invalidateIsIdempotent() async {
        let session = Self.deadSession()
        for _ in 0..<3 { await session.invalidate() }
        #expect(await session.generation == 0)
        await session.stop()
    }

    @Test("invalidating after a failed connect stays a no-op")
    func invalidateAfterFailedConnect() async {
        let session = Self.deadSession()
        await #expect(throws: BusSession.SessionError.self) {
            _ = try await session.connection()
        }
        // A connect that never reached a bus built nothing on it, so there is
        // nothing to invalidate and the counter must not move. `connection()`
        // has already unwound its own failed attempt through `stop()`, so this
        // is also the "nothing cached" path a second time.
        await session.invalidate()
        await session.invalidate()
        #expect(await session.generation == 0)
    }

    @Test("a call whose handshake is invalidated opens the replacement")
    func invalidateDuringHandshake() async throws {
        let bus = try PrivateBus.start(in: TemporaryFolders.path("bus"))
        defer { bus.stop() }
        let session = BusSession(bus: .session, address: bus.address)
        #expect(kill(bus.process.processIdentifier, SIGSTOP) == 0)

        let call = Task { try await session.connection() }
        // Moves the generation only once the call above has a handshake to drop.
        let invalidation = Task {
            while await session.generation == 0 { await session.invalidate() }
        }
        while await session.generation == 0 { await Task.yield() }
        #expect(kill(bus.process.processIdentifier, SIGCONT) == 0)

        await #expect(throws: Never.self) { try await call.value }
        await invalidation.value
        #expect(await session.generation == 2)
        await session.stop()
    }

    @Test("a call whose handshake is stopped ends instead of reopening")
    func stopDuringHandshake() async throws {
        let bus = try PrivateBus.start(in: TemporaryFolders.path("bus"))
        defer { bus.stop() }
        let session = BusSession(bus: .session, address: bus.address)
        #expect(kill(bus.process.processIdentifier, SIGSTOP) == 0)

        let call = Task { try await session.connection() }
        let stopping = Task {
            while !Task.isCancelled {
                await session.stop()
                await Task.yield()
            }
        }
        let ended = await #expect(throws: BusSession.SessionError.self) { try await call.value }
        guard case .cancelled? = ended else {
            Issue.record("a stopped session must report cancelled, got \(String(describing: ended))")
            return
        }
        stopping.cancel()
        #expect(kill(bus.process.processIdentifier, SIGCONT) == 0)
        await stopping.value
        #expect(await session.generation == 0)
    }
}
