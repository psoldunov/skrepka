import DBUS
import SkrepkaSync
import Testing

@testable import SkrepkaLinuxPlatform

@Suite("Avahi owner loss")
struct AvahiOwnerLossTests {
    /// A loss affects records held by Avahi, while an obsolete loss is ignored.
    @Test("The bus owner going away withdraws only Avahi advertisements", arguments: [false, true])
    func withdrawsAdvertisement(selfPublishing: Bool) async throws {
        let discovery = AvahiDiscovery(session: AvahiDiscoveryTests.deadSession())
        let descriptor = ServiceDescriptor(
            displayName: "alpha",
            port: 1111,
            deviceID: try #require(SyncDeviceID(hex: String(repeating: "a", count: 64))),
            platform: .linux)
        await discovery.seedForOwnerLossTest(descriptor, selfPublishing: selfPublishing)
        let events = try await discovery.startBrowsing()
        await discovery.ownerVanished(":1.9")
        #expect(await discovery.published != nil)
        await discovery.ownerVanished(":1.10")
        #expect(await discovery.published == (selfPublishing ? descriptor : nil))
        await discovery.stopEverything()
        var stalls = 0
        for await event in events {
            if case .stalled = event { stalls += 1 }
        }
        #expect(stalls == 1)
    }
}

extension AvahiDiscovery {
    /// Places a confirmed advertisement under a known bus owner for this test.
    fileprivate func seedForOwnerLossTest(_ descriptor: ServiceDescriptor, selfPublishing: Bool) {
        if selfPublishing { announcer = MDNSAnnouncer() }
        published = descriptor
        avahiOwner = ":1.10"
        browserPath = "/Client0/ServiceBrowser0"
        isBrowseReady = true
    }
}
