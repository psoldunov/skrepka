import Testing

@testable import SkrepkaLinuxPlatform

/// The rule a server watch applies when it notices the bus underneath it being
/// replaced, rather than avahi.
///
/// Every test here calls ``AvahiDiscovery/ending(builtOn:now:avahi:)`` directly.
/// That is deliberate and it is the limit of what is claimed: the function is
/// pure, and these cases pin down the decision it makes. They say nothing about
/// what reaches it.
///
/// **What now reaches it, and what still does not.** A dead bus is noticed at
/// the call site — ``AvahiDiscovery/noteTransportLoss(on:)`` invalidates the
/// session and rebuilds through ``AvahiDiscovery/recover()`` — so the rule
/// below is no longer the trigger. It is the guard against that rebuild being
/// paid for twice, and it is what puts the server watch back on the connection
/// the rebuild landed on. Exercising either needs a bus a test can kill; see
/// the note at the foot of this file. Read a green run here as "the rule is
/// right", never as "a bus restart recovers".
@Suite("The avahi bus-reconnect decision")
struct AvahiReconnectTests {
    /// A watch that ended on the connection its state was built on did not lose
    /// anything, and must not spend a rebuild finding that out.
    @Test("a stream that ended without the connection changing rebuilds nothing")
    func sameConnectionResubscribes() {
        #expect(AvahiDiscovery.ending(builtOn: 3, now: 3, avahi: .running) == .resubscribe)
        // And the same answer whatever avahi says, because avahi's state is not
        // what is being asked about.
        #expect(AvahiDiscovery.ending(builtOn: 3, now: 3, avahi: nil) == .resubscribe)
        #expect(AvahiDiscovery.ending(builtOn: 3, now: 3, avahi: .registering) == .resubscribe)
    }

    /// The convergence rule: avahi already `RUNNING` at the moment a new
    /// subscription went in would mean its `StateChanged` was emitted before
    /// there was anyone to hear it, leaving the reconnect side the only one that
    /// could act. This is the arithmetic of that, not a run of it.
    @Test("a replaced connection with avahi already up rebuilds here")
    func replacedConnectionWithAvahiUpRebuilds() {
        #expect(AvahiDiscovery.ending(builtOn: 1, now: 2, avahi: .running) == .rebuild)
    }

    /// The other half of the same rule. avahi still coming up means the
    /// `RUNNING` it has yet to emit would land on the subscription now in place
    /// and drive the rebuild from there. Answering `.rebuild` as well is the
    /// double spend; answering it *instead* would build onto a daemon that is
    /// not ready.
    @Test("a replaced connection with avahi not up yet waits for its RUNNING")
    func replacedConnectionWithoutAvahiWaits() {
        // Cannot answer at all — the ordinary case, because avahi restarts with
        // the bus and is not back when the reconnect happens.
        #expect(AvahiDiscovery.ending(builtOn: 1, now: 2, avahi: nil) == .waitForAvahi)
        // Answering, and not ready. Every non-running state waits.
        for state in [
            AvahiNames.ServerState.invalid, .registering, .collision, .failure,
        ] {
            #expect(AvahiDiscovery.ending(builtOn: 1, now: 2, avahi: state) == .waitForAvahi)
        }
    }
}

// MARK: - What is not covered here, and why
//
// The failure mode being guarded against is already on record in this repo: a
// test helper whose docstring claimed a dead address while it used the real
// system bus, and published a real `_skrepka._tcp` record from a test run. So
// these are stated plainly rather than left to be inferred from a green suite.
//
// - **The invalidate-then-recover path is not exercised, and cannot be here.**
//   `noteTransportLoss(on:)` is reached only from a call that *connected* and
//   then died — a `send` that threw, a reply that missed `probeTimeout`, an
//   empty answer. Against `AvahiDiscoveryTests.deadAddress` the connect itself
//   throws first, so no test in this suite gets past `session.connection()` and
//   into the classification at all. Reaching it needs a live `dbus-daemon` that
//   a test may kill mid-call, which the Linux build image does not have. A test
//   that asserted `busRebuild == nil` after a probe against a dead address
//   would pass without entering the path it names, which is the kind of
//   coverage this file exists to refuse.
//
// - **`discardEntryGroup(at:)` is not exercised.** It is reached when
//   `EntryGroupNew` succeeds and `AddService` or `Commit` then fails, so it
//   needs an avahi that hands out a group and refuses what is added to it. On a
//   dead session `EntryGroupNew` never succeeds, so a test written against one
//   would assert on a path it never entered and could not fail.
//   `advertisingFailsCleanly` in `AvahiDiscoveryTests.swift` covers as much as a
//   machine with no responder can: a publish that failed leaves no registration
//   behind.
