import Foundation
import SkrepkaIPC
import SkrepkaSync
import Testing

@testable import SkrepkaLinuxPlatform

@Suite("Live Avahi pairing order")
struct AvahiLiveOrderTests {
    /// Reverses a real peer's TXT pairing window immediately, fifty times on a private bus.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKREPKA_AVAHI_LIVE"] == "1"))
    func closesEveryWindow() async throws {
        let publisher = AvahiDiscovery()
        let browser = AvahiDiscovery()
        let descriptor = ServiceDescriptor(
            displayName: "skr9-live-order",
            port: 7011,
            deviceID: try #require(SyncDeviceID(hex: String(repeating: "d", count: 64))),
            platform: .linux)
        let open = ServiceDescriptor(
            displayName: descriptor.displayName,
            port: descriptor.port,
            deviceID: descriptor.deviceID,
            platform: .linux,
            pairingPort: 50505)
        let events = try await browser.startBrowsing()
        let consume = Task { for await _ in events {} }
        defer { consume.cancel() }
        do {
            try await publisher.updateAdvertisement(descriptor)
            try await waitForRecord(browser)
            try await publisher.updateAdvertisement(open)
            try await waitForRecord(browser, closed: false)
            try await publisher.updateAdvertisement(descriptor)
            try await waitForRecord(browser)
            for _ in 0..<50 {
                try await publisher.updateAdvertisement(open)
                try await publisher.updateAdvertisement(descriptor)
                try await Task.sleep(for: .milliseconds(100))
                #expect(await browser.livePairingMatches(closed: true))
            }
        } catch {
            await publisher.stopEverything()
            await browser.stopEverything()
            throw error
        }
        await publisher.stopEverything()
        await browser.stopEverything()
    }

    /// Waits at most ten seconds for the live browser to decode the requested pairing state.
    private func waitForRecord(_ browser: AvahiDiscovery, closed: Bool = true) async throws {
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !(await browser.livePairingMatches(closed: closed)), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(await browser.livePairingMatches(closed: closed))
    }
}

extension AvahiDiscovery {
    /// Returns whether the live peer's TXT watch matches the requested pairing state.
    fileprivate func livePairingMatches(closed: Bool) -> Bool {
        recordWatches.values.contains {
            $0.peer.instanceName == "skr9-live-order" && $0.reported?.isAcceptingPairing == !closed
        }
    }
}
