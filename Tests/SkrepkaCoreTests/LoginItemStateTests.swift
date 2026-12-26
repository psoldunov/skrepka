import Testing

@testable import SkrepkaCore

@Suite("Login item state")
struct LoginItemStateTests {

    @Test("Exactly the two registered states count")
    func onlyTwoStatesAreRegistered() {
        // Over `allCases` rather than a hand-written list, so a state added
        // later has to decide which side it falls on instead of being omitted
        // here and defaulting to false unnoticed.
        let registered = DiagnosticsSnapshot.LoginItemState.allCases.filter(\.isRegistered)
        #expect(Set(registered) == [.enabled, .requiresApproval])
    }
}
