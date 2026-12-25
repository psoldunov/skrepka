import SkrepkaRules
import SkrepkaSync
import Testing

@testable import SkrepkaDaemon

/// The ports a firewall rule has to name.
@Suite("Listener ports")
struct ListenerPortsTests {
    /// A NixOS firewall dropped every dial to the random ports this used to
    /// bind, and no rule could name them.
    @Test("With no --port, the listeners ask for Skrepka's own pair and may fall back")
    func defaultsToSkrepkasPorts() {
        let ports = ListenerPorts(configured: nil)
        #expect(ports.sync == 27182)
        #expect(ports.pairing == 27183)
        #expect([ports.sync, ports.pairing] == SkrepkaPorts.all)
        #expect(ports.mayFallBack)
    }

    @Test("--port N puts pairing on N+1 and binds exactly")
    func namedPortBindsExactly() {
        let ports = ListenerPorts(configured: 7011)
        #expect(ports.sync == 7011)
        #expect(ports.pairing == 7012)
        #expect(!ports.mayFallBack)
    }

    @Test("--port 0 asks for free ports for both")
    func zeroMeansFreePorts() {
        let ports = ListenerPorts(configured: 0)
        #expect(ports.sync == 0)
        #expect(ports.pairing == 0)
        #expect(!ports.mayFallBack)
    }
}
