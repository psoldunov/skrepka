import SkrepkaSync
import Testing

@testable import SkrepkaLinuxPlatform

/// What a caller hears of a peer avahi reports several times over.
@Suite("Peers across avahi's interfaces and restarts")
struct BrowsedPeersTests {
    private static let ethernet: Int32 = 2
    private static let wifi: Int32 = 3

    private static func item(
        _ name: String = "laptop",
        on interface: Int32,
        ipv6: Bool = false
    ) -> AvahiSignals.BrowseItem {
        AvahiSignals.BrowseItem(
            interfaceIndex: interface,
            networkProtocol: ipv6 ? 1 : 0,
            name: name,
            serviceType: ServiceDescriptor.serviceType,
            domain: "local")
    }

    /// Resolving is pinned to an interface, so what is left has to be said
    /// again: the caller may be holding the one that went.
    @Test("a peer that loses one network is still there on the other")
    func losesOneNetwork() {
        let (cable, wireless) = (Self.item(on: Self.ethernet), Self.item(on: Self.wifi))
        var browsed = BrowsedPeers()
        for item in [cable, wireless] { _ = browsed.arrived(item) }

        #expect(browsed.left(cable) == [.appeared(wireless.peer)])
        #expect(browsed.peer(named: "laptop") == wireless.peer)
        #expect(browsed.left(wireless) == [.disappeared(wireless.peer)])
        #expect(browsed.peer(named: "laptop") == nil)
    }

    /// The caller's own look at what is left may have timed out, so it asks for the one that went.
    @Test("a peer is resolved where it is still reported, whichever report the caller holds")
    func resolvesWhereItStands() {
        let (cable, wireless) = (Self.item(on: Self.ethernet), Self.item(on: Self.wifi))
        var browsed = BrowsedPeers()
        for item in [cable, wireless] { _ = browsed.arrived(item) }
        #expect(browsed.standing(wireless.peer) == wireless.peer)

        _ = browsed.left(cable)
        #expect(browsed.standing(cable.peer) == wireless.peer)
        _ = browsed.left(wireless)
        let departed: DiscoveredPeer? = browsed.standing(cable.peer)
        #expect(departed == nil)
    }

    @Test("a peer reported twice in one place leaves it once, and IPv4 and IPv6 are two places")
    func countsPlaces() {
        let (four, six) = (Self.item(on: Self.wifi), Self.item(on: Self.wifi, ipv6: true))
        var browsed = BrowsedPeers()
        for item in [four, four, six] { _ = browsed.arrived(item) }
        #expect(browsed.left(four) == [.appeared(six.peer)])
        #expect(browsed.left(six) == [.disappeared(six.peer)])
    }

    @Test("a peer that left while avahi was down is taken back once the new browse has looked")
    func takesBackGhosts() {
        let (stayed, gone) = (Self.item("Deck", on: Self.wifi), Self.item(on: Self.wifi))
        var browsed = BrowsedPeers()
        for item in [stayed, gone] { _ = browsed.arrived(item) }

        browsed.startAgain()
        #expect(browsed.arrived(stayed) == [.appeared(stayed.peer)])
        #expect(browsed.enumerated() == [.disappeared(gone.peer)])
        #expect(browsed.enumerated().isEmpty)
        #expect(browsed.peer(named: "Deck") == stayed.peer)
    }

    @Test("a second restart before the first browse was done forgets no ghost")
    func survivesTwoRestarts() {
        let gone = Self.item(on: Self.wifi)
        var browsed = BrowsedPeers()
        _ = browsed.arrived(gone)
        browsed.startAgain()
        browsed.startAgain()
        #expect(browsed.enumerated() == [.disappeared(gone.peer)])
    }
}
