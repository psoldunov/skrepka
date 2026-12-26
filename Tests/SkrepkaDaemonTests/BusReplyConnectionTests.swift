import DBUS
import Testing

@testable import SkrepkaDaemon

/// The seam the one-call hang lived at; ``BusReplyConnection`` explains it.
///
/// This is the deterministic half of the coverage; the end-to-end proof is the
/// `busctl … InterfaceVersion` / `skrepka list` repro, which cannot be a unit
/// test because it needs a live bus and a `DBusMessage` the library gives no
/// way to fabricate.
@Suite("Server replies are written, not awaited")
struct BusReplyConnectionTests {
    /// Records what it was asked to write, and never blocks.
    private actor RecordingWriter: BusReplyWriter {
        private(set) var writes = 0
        /// Counts one reply.
        ///
        /// - Parameter request: The reply, which only its arrival matters of.
        func writeReply(_ request: DBusRequest) async throws { writes += 1 }
        /// Ignores the handler: nothing arrives here.
        ///
        /// - Parameter handler: What would receive incoming messages.
        func installMessageHandler(_ handler: @escaping @Sendable (DBusMessage) async -> Void) async {}
    }

    private static func anyRequest() -> DBusRequest {
        DBusRequest.createMethodCall(
            destination: "dev.soldunov.Skrepka",
            path: "/dev/soldunov/Skrepka",
            interface: "dev.soldunov.Skrepka1",
            method: "InterfaceVersion"
        )
    }

    @Test("send writes the reply and returns without waiting for a reply to it")
    func sendIsFireAndForget() async throws {
        let writer = RecordingWriter()
        let connection = BusReplyConnection(writer: writer)
        let reply = try await connection.send(Self.anyRequest())
        #expect(reply == nil)
        #expect(await writer.writes == 1)
    }
}
