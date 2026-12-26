import SkrepkaIPC
import Testing

/// What ``BusSession`` reports about connections it has and has not opened.
///
/// Everything here runs against an address nothing can be listening on, which
/// is the only bus this suite can rely on: the build container has none, and a
/// developer machine or the Steam Deck this project tests on has a real one, so
/// a suite that reached for `.system` or `.session` would connect for real on
/// the machines that matter and prove nothing about the path it claims.
///
/// What that leaves untested, deliberately rather than by omission: the
/// reconnect itself. `BusSession` drops a connection when the parked task
/// unwinds, and making that happen needs a live bus to connect to and then
/// kill under the session — neither of which exists here. The counter's
/// zero-side is pinned below; its increment is not.
@Suite("Bus session lifetime")
struct BusSessionTests {
    /// A socket path that cannot exist, under a directory that cannot exist.
    static let deadAddress = "/nonexistent/skrepka-tests/there-is-no-bus-here"

    @Test("a connect that fails is not counted as an opened connection")
    func failedConnectDoesNotCount() async {
        let session = BusSessionInvalidationTests.deadSession()
        await #expect(throws: BusSession.SessionError.self) {
            _ = try await session.connection()
        }
        // The whole point of the counter is that a caller can compare it to
        // decide whether the state it built on the bus is gone. An attempt that
        // never reached a bus built nothing, so moving it would tell every
        // caller to throw away state that is still fine.
        #expect(await session.generation == 0)
        await session.stop()
    }

    @Test("stop is idempotent")
    func stopIsIdempotent() async {
        let session = BusSessionInvalidationTests.deadSession()
        await session.stop()
        await session.stop()
        #expect(await session.generation == 0)
    }

    @Test("a session stays usable after being stopped")
    func connectingAgainAfterStopStillReportsFailure() async throws {
        let session = BusSessionInvalidationTests.deadSession()
        await session.stop()
        // A `stop()` must leave the session able to open a fresh connection
        // rather than wedged: the address is still dead, so the observable
        // proof is that the call reaches a connect attempt and reports its
        // failure instead of hanging or reporting `cancelled`.
        let reported = await #expect(throws: BusSession.SessionError.self) {
            _ = try await session.connection()
        }
        guard case .cannotConnect? = reported else {
            Issue.record("a dead address must report cannotConnect, got \(String(describing: reported))")
            return
        }
        await session.stop()
    }
}
