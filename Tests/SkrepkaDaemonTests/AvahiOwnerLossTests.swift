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

    /// Presence only retries a browse that fails, and a publish it is told it lost.
    @Test("A spent budget with no live browser fails the browse and reports the lost record")
    func spentBudgetAfterOwnerLoss() async throws {
        let discovery = AvahiDiscovery(session: AvahiDiscoveryTests.deadSession())
        let descriptor = ServiceDescriptor(
            displayName: "alpha",
            port: 1111,
            deviceID: try #require(SyncDeviceID(hex: String(repeating: "a", count: 64))),
            platform: .linux)
        await discovery.seedForOwnerLossTest(descriptor, selfPublishing: false)
        await discovery.exhaustRecoveryBudgetsForTest()
        var losses = await discovery.advertisementFailures().makeAsyncIterator()
        let events = try await discovery.startBrowsing()

        await discovery.ownerVanished(":1.10")
        await discovery.recover()
        await discovery.stopEverything()

        #expect(await losses.next() != nil)
        var failures = 0
        for await event in events {
            if case .failed = event { failures += 1 }
        }
        #expect(failures == 1)
    }

    /// A rebuild that is out of attempts must leave a working browse alone.
    @Test("A spent budget with a live browser keeps the browse")
    func spentBudgetWithLiveBrowser() async throws {
        let discovery = AvahiDiscovery(session: AvahiDiscoveryTests.deadSession())
        await discovery.exhaustRecoveryBudgetsForTest()
        await discovery.seedLiveBrowserForTest()
        let events = try await discovery.startBrowsing()

        await discovery.recover()
        await discovery.stopEverything()

        var failures = 0
        for await event in events {
            if case .failed = event { failures += 1 }
        }
        #expect(failures == 0)
    }
}

extension AvahiDiscovery {
    /// Places a confirmed advertisement under a known bus owner for this test.
    fileprivate func seedForOwnerLossTest(_ descriptor: ServiceDescriptor, selfPublishing: Bool) {
        if selfPublishing { announcer = MDNSAnnouncer() }
        published = descriptor
        avahiOwner = ":1.10"
        seedLiveBrowserForTest()
    }

    /// Places a browser that has answered, as far as this side knows.
    fileprivate func seedLiveBrowserForTest() {
        browserPath = "/Client0/ServiceBrowser0"
        isBrowseReady = true
    }

    /// Spends every rebuild attempt of both halves.
    fileprivate func exhaustRecoveryBudgetsForTest() {
        while browseRecovery.spend() {}
        while publishRecovery.spend() {}
    }
}
