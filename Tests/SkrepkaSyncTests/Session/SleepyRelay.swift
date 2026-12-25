import NIOConcurrencyHelpers
import NIOCore
import NIOPosix

@testable import SkrepkaSync

/// A hop in front of a listener that can fall asleep as a machine does: its
/// connections stay open, and nothing more is read from either end.
final class SleepyRelay: Sendable {
    private struct State {
        var hops: [any Channel] = []
        var isAwake = true
        /// Bytes still to pass towards the listener before it dozes off.
        var allowance: Int
    }

    let port: Int
    /// Yields when the allowance is used up.
    let dozed: AsyncStream<Void>
    private let group: MultiThreadedEventLoopGroup
    private let state: NIOLockedValueBox<State>

    var isAwake: Bool { state.withLockedValue { $0.isAwake } }

    /// Starts relaying to `target` on loopback.
    ///
    /// - Parameters:
    ///   - target: the listener's port.
    ///   - allowance: bytes to pass towards it before falling asleep unasked.
    init(to target: Int, dozingAfter allowance: Int = .max) async throws {
        let group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        let state = NIOLockedValueBox(State(allowance: allowance))
        let (dozed, doze) = AsyncStream<Void>.makeStream()
        let listener = try await ServerBootstrap(group: group)
            .childChannelOption(.socketOption(.so_rcvbuf), value: 64 * 1024)
            .childChannelInitializer { near in
                ClientBootstrap(group: near.eventLoop)
                    .connect(host: LoopbackHarness.host, port: target)
                    .flatMapThrowing { far in
                        try near.pipeline.syncOperations.addHandler(
                            Hop(to: far) { bytes in
                                guard Self.spend(bytes, from: state) else { return }
                                Self.setReading(false, in: state)
                                doze.yield()
                            })
                        try far.pipeline.syncOperations.addHandler(Hop(to: near) { _ in })
                        state.withLockedValue { $0.hops += [near, far] }
                    }
            }
            .bind(host: LoopbackHarness.host, port: 0)
            .get()
        port = listener.localAddress?.port ?? 0
        (self.group, self.state, self.dozed) = (group, state, dozed)
    }

    deinit { group.shutdownGracefully { _ in } }

    /// Stops reading, once every connection has.
    func sleep() async throws {
        for hop in Self.setReading(false, in: state) { try await hop.get() }
    }

    /// Reads again, for good.
    func wake() { Self.setReading(true, in: state) }

    /// Takes `bytes` off the allowance.
    ///
    /// - Returns: whether that used it up.
    private static func spend(_ bytes: Int, from state: NIOLockedValueBox<State>) -> Bool {
        state.withLockedValue {
            guard $0.allowance > 0 else { return false }
            $0.allowance -= bytes
            return $0.allowance <= 0
        }
    }

    /// Turns reading on or off everywhere.
    ///
    /// - Returns: when each connection has done so.
    @discardableResult
    private static func setReading(
        _ isOn: Bool,
        in state: NIOLockedValueBox<State>
    ) -> [EventLoopFuture<Void>] {
        let hops = state.withLockedValue {
            $0.isAwake = isOn
            return $0.hops
        }
        return hops.map { hop in hop.setOption(.autoRead, value: isOn) }
    }
}

/// One direction of a relayed connection.
private final class Hop: ChannelInboundHandler {
    typealias InboundIn = ByteBuffer

    private let next: any Channel
    private let passed: (Int) -> Void

    init(to next: any Channel, passed: @escaping (Int) -> Void) {
        (self.next, self.passed) = (next, passed)
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let bytes = unwrapInboundIn(data)
        next.writeAndFlush(bytes, promise: nil)
        passed(bytes.readableBytes)
    }

    func channelInactive(context: ChannelHandlerContext) {
        next.close(promise: nil)
    }
}

extension SessionDevice {
    /// Reconnects this device's own link to `peer` through a relay.
    ///
    /// - Parameters:
    ///   - peer: a paired device that is on.
    ///   - allowance: bytes to pass towards it before the relay falls asleep.
    /// - Returns: the relay, once the link has synced through it.
    func relayedLink(to peer: SessionDevice, dozingAfter allowance: Int = .max) async throws -> SleepyRelay {
        let port = try await peer.when { $0.syncPort }
        let relay = try await SleepyRelay(to: port, dozingAfter: allowance)
        await discovery.misdirect(peer.deviceID, to: relay.port)
        try await session.setEnabled(false)
        try await session.setEnabled(true)
        try await whenSynced(with: peer)
        return relay
    }
}
