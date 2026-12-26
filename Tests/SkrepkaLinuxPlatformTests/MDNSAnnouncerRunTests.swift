import NIOCore
import SkrepkaSync
import Testing

@testable import SkrepkaLinuxPlatform

/// A stop or a restart that comes in while the announcer waits on a socket.
///
/// Each wait is held open on purpose, so the overtaking is certain. The sockets
/// are loopback ones, and what is sent through them is noted, not put on a network.
@Suite("mDNS announcer runs", .timeLimit(.minutes(1)))
struct MDNSAnnouncerRunTests {
    @Test("a poll still queued when a stop came in opens nothing")
    func queuedPollAfterStop() async throws {
        let links = try FakeLinks(count: 1)
        let announcer = links.announcer()
        let run = await announcer.generation
        await announcer.stop()
        await announcer.refreshInterfaces(for: run)
        #expect(links.opened.isEmpty)
    }

    @Test("a stop while a poll opens a socket closes that socket")
    func stopOvertakesPoll() async throws {
        let opening = Pause()
        let links = try FakeLinks(count: 1)
        let announcer = links.announcer { _ in await opening.pass() }
        let run = await announcer.generation
        let poll = Task { await announcer.refreshInterfaces(for: run) }
        await opening.reached()
        await announcer.stop()
        opening.release()
        await poll.value
        #expect(links.opened.map(\.channel.isActive) == [false])
        #expect(await announcer.sockets.isEmpty)
        #expect(await announcer.readers.isEmpty)
    }

    @Test("a stop while a start opens its last socket ends the start", arguments: [false, true])
    func stopOvertakesStart(lastOpenFails: Bool) async throws {
        let opening = Pause()
        let links = try FakeLinks(count: 2)
        let announcer = links.announcer { index in
            guard index == 2 else { return }
            await opening.pass()
            if lastOpenFails { throw MDNSSocketError.unsupported }
        }
        let descriptor = try MDNSAnnouncerTests.descriptor()
        let start = Task { try await announcer.start(descriptor) }
        await opening.reached()
        await announcer.stop()
        opening.release()
        await #expect(throws: CancellationError.self) { try await start.value }
        #expect(links.opened.map(\.channel.isActive) == [false, false])
        #expect(await announcer.sockets.isEmpty)
        #expect(await announcer.interfaceWatch == nil)
        #expect(await announcer.registration == nil)
    }

    @Test("a stop while a restart closes the old sockets ends the restart")
    func stopOvertakesRestart() async throws {
        let closing = Pause()
        let links = try FakeLinks(count: 1, closing: closing)
        let announcer = links.announcer()
        await announcer.refreshInterfaces(for: announcer.generation)
        let descriptor = try MDNSAnnouncerTests.descriptor()
        let start = Task { try await announcer.start(descriptor) }
        await closing.reached()
        await announcer.stop()
        closing.release()
        await #expect(throws: CancellationError.self) { try await start.value }
        #expect(links.opened.map(\.channel.isActive) == [false])
        #expect(await announcer.interfaceWatch == nil)
    }

    @Test("a poll overtaken between two closes leaves the next run's sockets open")
    func restartOvertakesPollBetweenCloses() async throws {
        let closing = Pause()
        let links = try FakeLinks(count: 2, closing: closing)
        let announcer = links.announcer()
        let run = await announcer.generation
        await announcer.refreshInterfaces(for: run)
        links.changeAddresses()
        let poll = Task { await announcer.refreshInterfaces(for: run) }
        await closing.reached()
        await announcer.stop()
        await announcer.refreshInterfaces(for: announcer.generation)
        closing.release()
        await poll.value
        #expect(await announcer.sockets.count == 2)
        #expect(links.opened.map(\.channel.isActive) == [false, false, true, true])
        await announcer.stop()
    }

    @Test("an answer still waiting out its delay when a stop comes in is not sent")
    func stopOvertakesDelayedAnswer() async throws {
        let goodbye = Pause()
        let links = try FakeLinks(count: 1, goodbye: goodbye)
        let announcer = links.announcer()
        await announcer.refreshInterfaces(for: announcer.generation)
        try await announcer.assume(MDNSAnnouncerTests.descriptor(), attempt: 1)
        let question = DNSQuestion(name: MDNSServiceRecords.serviceType, type: DNSType.ptr)
        let query = MDNSSocket.Packet(
            bytes: DNSWriter.encode(DNSMessage(flags: DNSMessage.queryFlags, questions: [question])),
            source: try SocketAddress(ipAddress: "192.0.2.9", port: MDNSAnswering.port))
        let (reader, stop) = await announcer.stopWhileAnswering(query, on: 1)
        await goodbye.reached()
        await reader.value
        #expect(links.sent.map { Set($0.answers.map(\.ttl)) } == [[0]])
        goodbye.release()
        await stop.value
    }
}

extension MDNSAnnouncer {
    /// Stops while a reader waits to answer a query.
    ///
    /// Both tasks run up to their first suspension before this returns, with
    /// nothing else on the actor in between, so the stop cannot miss the wait.
    ///
    /// - Parameters:
    ///   - query: A query whose answer is delayed.
    ///   - index: The interface it came in on.
    /// - Returns: The reader and the stop, both under way.
    fileprivate func stopWhileAnswering(
        _ query: MDNSSocket.Packet, on index: Int
    ) -> (reader: Task<Void, Never>, stop: Task<Void, Never>) {
        let reader = Task.immediate { await self.receive(query, on: index) }
        readers[index] = reader
        return (reader, Task.immediate { await self.stop() })
    }
}
