import Foundation
import NIOCore
import NIOPosix
import Testing

@testable import SkrepkaSync

#if canImport(Glibc)
    import Glibc
#endif

@Suite("Binding listener ports")
struct ListenerPortsBindTests {
    /// Another program on Skrepka's port must not take capture down with sync.
    @Test("Skrepka's own port, when taken, is traded for a free one")
    func defaultPortFallsBackWhenTaken() async throws {
        let fixture = try await Fixture()
        let server = try await ListenerPorts.any.bind(fixture.heldPort, start: fixture.start)
        #expect(server.port != fixture.heldPort)
        #expect(server.port != 0)
        await server.stop()
        try await fixture.close()
    }

    /// A port somebody named is what their firewall rule says; a free one
    /// instead would be a listener nobody can reach and a daemon that says
    /// nothing about it.
    @Test("A port --port named, when taken, is an error rather than a fallback")
    func namedPortDoesNotFallBack() async throws {
        let fixture = try await Fixture()
        let ports = ListenerPorts(sync: fixture.heldPort, mayFallBack: false)
        await #expect {
            _ = try await ports.bind(fixture.heldPort, start: fixture.start)
        } throws: { error in
            (error as? IOError)?.errnoCode == EADDRINUSE
        }
        try await fixture.close()
    }

    /// A port held by a plain listener, and a way to start a sync listener.
    private struct Fixture {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let identity: DeviceCertificate
        let holder: any Channel

        var heldPort: Int { holder.localAddress?.port ?? 0 }

        init() async throws {
            identity = try DeviceCertificate.generate()
            // A session binds every interface, so the holder does too: a
            // holder on loopback alone would not collide with it everywhere.
            holder = try await ServerBootstrap(group: group)
                .bind(host: "0.0.0.0", port: 0)
                .get()
        }

        func start(_ port: Int) async throws -> SyncServer {
            try await SyncServer.start(
                identity: identity,
                policy: .pairing,
                host: "0.0.0.0",
                port: port,
                group: group
            )
        }

        func close() async throws {
            try await holder.close().get()
            try await group.shutdownGracefully()
        }
    }
}
