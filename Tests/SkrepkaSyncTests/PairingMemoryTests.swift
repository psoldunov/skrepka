import Foundation
import Testing

@testable import SkrepkaSync

/// What an unapproved peer can make this device hold while pairing is open.
@Suite("Pairing memory bounds")
struct PairingMemoryTests {
    /// A `pairRequest` whose body is `null`: it frames, and it does not decode.
    private static let malformed: [UInt8] = [0, 0, 0, 2, SyncMessageType.pairRequest.rawValue, 0xF6]

    @Test("A pairing connection is closed on its first malformed body")
    func aMalformedBodyEndsAPairingConnection() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)

        try await pair.client.sendUnframed(Self.malformed + Array(FrameCodec.encode(Self.confirm(harness))))

        do {
            _ = try await pair.serverSide.receive()
            Issue.record("The pairing connection accepted a message after the malformed body.")
            await pair.close()
            return
        } catch {
            #expect(error is FrameError)
        }
        await #expect(throws: (any Error).self) { _ = try await pair.serverSide.receive() }
        await pair.close()
    }

    /// A late confirmation after a malformed pairing frame cannot create a pin.
    @Test("Approval after a pairing connection was refused does not pin the peer")
    func refusedConnectionDoesNotPinOnLateApproval() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)
        let (requests, requested) = AsyncStream<Void>.makeStream()
        let (answers, answer) = AsyncStream<Bool>.makeStream()
        let responder = harness.responder(
            for: pair.serverSide,
            confirmPairing: { _ in
                requested.yield(())
                return await answers.first { _ in true } ?? false
            }
        )
        let initiator = try harness.initiator(for: pair.client)
        let asking = Task { try await initiator.pair(at: harness.now) }
        let serving = Task { try await responder.serve() }
        var request = requests.makeAsyncIterator()
        _ = await request.next()

        try await pair.client.sendUnframed(Self.malformed)
        _ = await asking.result
        answer.yield(true)
        answer.finish()
        _ = await serving.result
        let pins = try await harness.serverTrust.pinnedDeviceIDs()

        #expect(pins.isEmpty)
        await pair.close()
    }

    @Test("A pairing connection refuses a frame far larger than any handshake message")
    func anOversizedPairingFrameIsRefused() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(policy: .pairing)
        let oversized = SyncMessage.pairConfirm(
            deviceID: harness.clientIdentity.deviceID,
            accepted: true,
            shortAuthenticationString: String(repeating: "A", count: 128 * 1024)
        )

        try? await pair.client.sendUnframed(Array(FrameCodec.encode(oversized)))

        await #expect(throws: (any Error).self) { _ = try await pair.serverSide.receive() }
        await pair.close()
    }

    @Test("The record of skipped frames stops growing")
    func diagnosticsAreCapped() async throws {
        let harness = try await LoopbackHarness()
        defer { harness.shutdown() }
        let pair = try await harness.connectedPair(
            serverPolicy: .pinned([harness.clientIdentity.deviceID]),
            clientPolicy: .pinned([harness.serverIdentity.deviceID])
        )
        let unknown: [UInt8] = [0, 0, 0, 2, 200, 0xA0]
        let skipped = SyncServer.refusalLogLimit + 8

        async let received = pair.serverSide.receive()
        for _ in 0..<skipped {
            try await pair.client.sendUnframed(unknown + Self.malformed)
            try await Task.sleep(for: .milliseconds(2))
        }
        try await pair.client.send(.ping(nonce: 7))

        let message = try await received
        #expect(message == .ping(nonce: 7))
        let snapshot = await pair.serverSide.diagnosticsSnapshot()
        #expect(snapshot.unknownFrameTypes.count == SyncServer.refusalLogLimit)
        #expect(snapshot.malformedBodies.count == SyncServer.refusalLogLimit)
        await pair.close()
    }

    private static func confirm(_ harness: LoopbackHarness) -> SyncMessage {
        .pairConfirm(
            deviceID: harness.clientIdentity.deviceID,
            accepted: true,
            shortAuthenticationString: "A3F2-91BC"
        )
    }
}
