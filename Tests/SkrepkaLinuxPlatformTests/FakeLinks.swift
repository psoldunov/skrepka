import NIOCore
import NIOPosix
import Synchronization
import Testing

@testable import SkrepkaLinuxPlatform

/// Interfaces that exist only here, each answered on by a loopback socket.
final class FakeLinks: Sendable {
    private let interfaces: Mutex<[MDNSInterface]>
    private let sockets = Mutex<[MDNSSocket]>([])
    private let messages = Mutex<[DNSMessage]>([])
    private let closing: Pause?
    private let goodbye: Pause?

    /// Interfaces numbered from 1.
    ///
    /// - Parameters:
    ///   - count: How many there are.
    ///   - closing: Holds the first socket that closes.
    ///   - goodbye: Holds the completion of the first goodbye sent.
    init(count: Int, closing: Pause? = nil, goodbye: Pause? = nil) throws {
        let device = try #require(try System.enumerateDevices().first)
        interfaces = Mutex(
            (1...count).map {
                MDNSInterface(
                    index: $0, name: "fake\($0)", addresses: [[192, 0, 2, UInt8($0)]], device: device)
            })
        self.closing = closing
        self.goodbye = goodbye
    }

    /// Every socket opened so far, oldest first.
    var opened: [MDNSSocket] { sockets.withLock { $0 } }

    /// Every message sent so far through any of them, oldest first.
    var sent: [DNSMessage] { messages.withLock { $0 } }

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
        let goodbye = goodbye
        let channel = try await DatagramBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelInitializer { channel in
                channel.eventLoop.makeCompletedFuture {
                    let writes = NotedWrites(goodbye: goodbye) { message in
                        self.messages.withLock { $0.append(message) }
                    }
                    try channel.pipeline.syncOperations.addHandler(writes)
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

/// Notes every message instead of sending it.
private final class NotedWrites: ChannelOutboundHandler {
    typealias OutboundIn = AddressedEnvelope<ByteBuffer>

    private let goodbye: Pause?
    private let note: (DNSMessage) -> Void

    /// - Parameters:
    ///   - goodbye: What the completion of a goodbye goes through.
    ///   - note: Takes each message as it is written.
    init(goodbye: Pause?, note: @escaping (DNSMessage) -> Void) {
        self.goodbye = goodbye
        self.note = note
    }

    /// Notes a message and reports it sent, a goodbye once the pause is over.
    ///
    /// - Parameters:
    ///   - context: The handler's place in the pipeline.
    ///   - data: The addressed message.
    ///   - promise: Told when it counts as sent.
    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        do {
            let message = try DNSReader.decode(Array(unwrapOutboundIn(data).data.readableBytesView))
            note(message)
            guard let goodbye, message.answers.contains(where: { $0.ttl == 0 }) else {
                promise?.succeed()
                return
            }
            context.eventLoop.makeFutureWithTask { await goodbye.pass() }.cascade(to: promise)
        } catch {
            promise?.fail(error)
        }
    }
}

/// Holds the first caller of ``pass()`` until ``release()``, so a test can act
/// at a moment it knows.
final class Pause: Sendable {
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
