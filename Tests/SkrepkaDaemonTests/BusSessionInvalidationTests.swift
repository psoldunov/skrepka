import SkrepkaIPC
import Testing

/// What ``BusSession/invalidate()`` does, and — said plainly — what this suite
/// cannot reach.
///
/// Every session here points at an address nothing can be listening on, for the
/// reason `BusSessionTests` gives: the build container has no bus, and the
/// developer machine and the Steam Deck both have real ones, so a suite that
/// asked for `.system` or `.session` would connect for real on exactly the
/// machines that matter.
///
/// **The reconnect itself is not tested here, and no test below pretends
/// otherwise.** Proving that an `invalidate()` moves ``BusSession/generation``
/// and that the next call opens a *replacement* needs a live bus to connect to
/// and then kill under the session, which this suite has no way to obtain. What
/// is pinned is the half that is reachable without one: idempotence and the
/// no-connection no-op.
/// The generation move is asserted in its zero-side form — an invalidation with
/// nothing to drop must *not* move it — and its increment is left honestly
/// unclaimed rather than dressed up in a test that would pass either way.
@Suite("Bus session invalidation")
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
}
