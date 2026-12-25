import DBUS
import Foundation
import Glibc
import SkrepkaIPC
import SkrepkaSync
import Testing

@testable import SkrepkaLinuxPlatform

@Suite("Avahi signal order")
struct AvahiSignalOrderTests {
    /// Sends adjacent record additions and removals through the real bus consumer.
    @Test("back-to-back pairing openings and removals finish closed")
    func closesInBusOrder() async throws {
        let bus = Process()
        let output = Pipe()
        bus.executableURL = URL(filePath: "/usr/bin/env")
        bus.arguments = ["dbus-daemon", "--session", "--nofork", "--print-address"]
        bus.standardOutput = output
        try bus.run()
        defer {
            if bus.isRunning { _ = kill(bus.processIdentifier, SIGKILL) }
            bus.waitUntilExit()
        }
        let address = try #require(String(data: output.fileHandleForReading.availableData, encoding: .utf8))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let session = BusSession(bus: .session, address: address)
        let discovery = AvahiDiscovery(session: session)
        let connection = try await session.connection()
        try await claimName(connection)
        let tasks = try await discovery.subscribeToRecordSignals()
        let closed = try AvahiRecordWatchTests.rdata(pairingPort: nil)
        let open = try AvahiRecordWatchTests.rdata(pairingPort: 50505)
        await discovery.seedOrderWatch(closed)
        for index in 0..<50 {
            for member in [AvahiNames.RecordBrowser.itemNew, AvahiNames.RecordBrowser.itemRemove] {
                try await sendRecord(connection, member: member, index: index, data: open)
            }
        }
        try await sendRecord(connection, member: AvahiNames.RecordBrowser.itemNew, index: 50, data: open)
        let deadline = ContinuousClock.now.advanced(by: .seconds(10))
        while !(await discovery.orderSentinelIsOpen()), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(await discovery.orderSentinelIsOpen())
        #expect(await discovery.orderWatchIsClosed())
        for task in tasks { task.cancel() }
        await discovery.stopEverything()
        await session.stop()
    }

    /// Claims the receiver name over the supplied private connection; throws on bus failure.
    private func claimName(_ connection: DBusClient.Connection) async throws {
        _ = try await connection.send(
            .createMethodCall(
                destination: "org.freedesktop.DBus",
                path: "/org/freedesktop/DBus",
                interface: "org.freedesktop.DBus",
                method: "RequestName",
                body: [.string("org.skrepka.OrderTest"), .uint32(0)]))
    }

    /// Sends one TXT record signal using the connection, member, browser index and wire data.
    private func sendRecord(
        _ connection: DBusClient.Connection, member: String, index: Int, data: [UInt8]
    ) async throws {
        _ = try await connection.send.send(
            .createSignal(
                path: "/Client0/RecordBrowser\(index)",
                interface: AvahiNames.RecordBrowser.interface,
                name: member,
                destination: "org.skrepka.OrderTest",
                body: AvahiRecordWatchTests.itemBody(data)))
    }

}

extension AvahiDiscovery {
    /// Seeds one closed TXT record; input is its wire data, with no output.
    fileprivate func seedOrderWatch(_ closed: [UInt8]) {
        let peer = AvahiRecordWatchTests.peer
        for index in 0...50 {
            let name = "peer-\(index)"
            recordWatches[name] =
                PeerRecordWatch(peer: peer).arriving(
                    closed, on: 3, protocol: 0
                ).watch
            recordWatchPaths["/Client0/RecordBrowser\(index)"] = name
        }
    }

    /// Returns whether the final signal has reached the real record consumer.
    fileprivate func orderSentinelIsOpen() -> Bool {
        recordWatches["peer-50"]?.reported?.isAcceptingPairing == true
    }

    /// Returns whether the consumer left the seeded pairing window closed.
    fileprivate func orderWatchIsClosed() -> Bool {
        recordWatches.count == 51
            && recordWatches.filter { $0.key != "peer-50" }.values.allSatisfy {
                $0.reported?.isAcceptingPairing == false
            }
    }
}
