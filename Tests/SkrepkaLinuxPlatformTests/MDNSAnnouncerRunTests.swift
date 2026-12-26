import NIOCore
import NIOPosix
import SkrepkaSync
import Synchronization
import Testing

@testable import SkrepkaLinuxPlatform

/// A stop or a restart that comes in while the announcer waits on a socket.
///
/// Each wait is held open on purpose, so the overtaking is certain. The sockets
/// are loopback ones, and no test gets as far as sending a packet.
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
}

/// Interfaces that exist only here, each answered on by a loopback socket.
private final class FakeLinks: Sendable {
    private let interfaces: Mutex<[MDNSInterface]>
    private let sockets = Mutex<[MDNSSocket]>([])
    private let closing: Pause?

    /// Interfaces numbered from 1.
    ///
    /// - Parameters:
    ///   - count: How many there are.
    ///   - closing: Holds the first socket that closes.
    init(count: Int, closing: Pause? = nil) throws {
        let device = try #require(try System.enumerateDevices().first)
        interfaces = Mutex(
            (1...count).map {
                MDNSInterface(
                    index: $0, name: "fake\($0)", addresses: [[192, 0, 2, UInt8($0)]], device: device)
            })
        self.closing = closing
    }

    /// Every socket opened so far, oldest first.
    var opened: [MDNSSocket] { sockets.withLock { $0 } }

    /// Gives every interface an address it did not have.
    func changeAddresses() {
        interfaces.withLock { current in
            current = current.map {
                MDNSInterface(
                    index: $0.index, name: $0.name, addresses: [[198, 51, 100, 1]], device: $0.device)
            }
        }
    }

    /// An announcer that answers on these interfaces.
    ///
    /// - Parameter whileOpening: Runs on the given interface once its socket is
    ///   open and before the announcer has it. The socket is closed when it throws.
    /// - Returns: The idle announcer.
    func announcer(
        whileOpening: @escaping @Sendable (Int) async throws -> Void = { _ in }
    ) -> MDNSAnnouncer {
        MDNSAnnouncer(
            currentInterfaces: { self.interfaces.withLock { $0 } },
            openSocket: { interface in
                let socket = try await self.open(on: interface)
                do {
                    try await whileOpening(interface.index)
                } catch {
                    await socket.close()
                    throw error
                }
                return socket
            })
    }

    /// Opens a loopback socket and notes it in ``opened``.
    ///
    /// - Parameter interface: The interface it stands for.
    /// - Returns: A socket that hears nothing.
    private func open(on interface: MDNSInterface) async throws -> MDNSSocket {
        let closing = closing
        let channel = try await DatagramBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    guard let closing else { return }
                    try channel.pipeline.syncOperations.addHandler(HeldClose(pause: closing))
                }
            }
            .bind(host: "127.0.0.1", port: 0)
            .get()
        let socket = MDNSSocket(interface: interface, channel: channel, packets: AsyncStream { $0.finish() })
        sockets.withLock { $0.append(socket) }
        return socket
    }
}

/// Keeps a channel open until a ``Pause`` lets its close through.
private final class HeldClose: ChannelOutboundHandler {
    typealias OutboundIn = AddressedEnvelope<ByteBuffer>

    private let pause: Pause

    /// - Parameter pause: What the close goes through.
    init(pause: Pause) {
        self.pause = pause
    }

    /// Passes the close on once the pause is over.
    ///
    /// - Parameters:
    ///   - context: The handler's place in the pipeline.
    ///   - mode: Which side to close.
    ///   - promise: Told when it has closed.
    func close(context: ChannelHandlerContext, mode: CloseMode, promise: EventLoopPromise<Void>?) {
        let pause = pause
        context.eventLoop.makeFutureWithTask { await pause.pass() }
            .assumeIsolated()
            .whenComplete { _ in context.close(mode: mode, promise: promise) }
    }
}

/// Holds the first caller of ``pass()`` until ``release()``, so a test can act
/// at a moment it knows.
private final class Pause: Sendable {
    private let isTaken = Atomic(false)
    private let arrival = AsyncStream<Void>.makeStream()
    private let departure = AsyncStream<Void>.makeStream()

    /// Waits for ``release()`` the first time, and returns at once after that.
    func pass() async {
        guard !isTaken.exchange(true, ordering: .relaxed) else { return }
        arrival.continuation.finish()
        for await _ in departure.stream {}
    }

    /// Returns once a caller is held in ``pass()``.
    func reached() async {
        for await _ in arrival.stream {}
    }

    /// Lets the held caller go.
    func release() {
        departure.continuation.finish()
    }
}
