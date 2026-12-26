import DBUS
import Foundation
import SkrepkaIPC
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon

extension DaemonBusTests {
    /// A client that stayed subscribed hears each daemon arrive, so it reloads
    /// without anything being copied.
    @Test("a subscription kept across a daemon restart hears the new daemon arrive")
    func restartAnnouncesHistory() async throws {
        let directory = TemporaryFolders.path("restart")
        let bus = try PrivateBus.start(in: directory)
        defer { bus.stop() }

        let client = BusSession(bus: .session, address: bus.address)
        let changes = try await DaemonProxy(connection: try await client.connection()).historyChanges()
        for _ in 1...2 {
            try await serveOneDaemon(at: bus.address, in: directory) {
                #expect(await Self.arrives(on: changes))
            }
        }
        await client.stop()
    }

    /// Runs one daemon on the bus for the length of a check.
    ///
    /// - Parameters:
    ///   - address: The private bus.
    ///   - directory: The daemon's data directory.
    ///   - check: What to verify while the daemon is exported.
    private func serveOneDaemon(
        at address: String, in directory: URL, check: () async -> Void
    ) async throws {
        let server = BusSession(bus: .session, address: address)
        let calls = CallGate<DBusMessage>()
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = directory
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let service = DaemonService(daemon: daemon, session: server, calls: calls)
        try await BusNameClaim.claim(SkrepkaInterface.busName, over: server, holding: calls)
        try await service.start()
        await check()
        await service.stop()
        await daemon.stop()
        await server.stop()
    }

    /// Waits a bounded time for the next signal.
    ///
    /// - Parameter changes: The subscription to read.
    /// - Returns: Whether a signal arrived within five seconds.
    private static func arrives(on changes: AsyncStream<Void>) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in changes { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(5))
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }
}
