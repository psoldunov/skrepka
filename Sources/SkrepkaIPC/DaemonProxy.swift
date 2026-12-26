import DBUS
import Foundation
import Logging

#if canImport(Glibc)
    import Glibc
#endif

/// Calls the daemon, one typed method per bus member.
///
/// Holds a connection rather than opening one per call, because `DBusClient`'s
/// connection API is scoped — see ``SkrepkaBus/withDaemon(_:)``, which is
/// how a caller gets one of these.
public struct DaemonProxy: Sendable {
    let connection: DBusClient.Connection
    private let session: BusSession?
    private let timeout: Duration

    /// - Parameters:
    ///   - session: The session `connection` came out of, where there is one.
    ///     A call that fails in a way only a dead transport explains
    ///     ``BusSession/invalidate()``s it, so the next caller opens a fresh
    ///     connection rather than reusing a corpse. Nil — the default — is the
    ///     CLI path: ``SkrepkaBus/withDaemon(_:)`` scopes the connection
    ///     to one command and tears it down on the way out, so there is nothing
    ///     for a later call to inherit.
    ///   - timeout: How long one member call waits for its reply.
    ///     `DBusClient` imposes no deadline of its own, so without this a CLI
    ///     run against a wedged daemon hangs rather than reporting.
    public init(
        connection: DBusClient.Connection,
        session: BusSession? = nil,
        timeout: Duration = SkrepkaBus.callTimeout
    ) {
        self.connection = connection
        self.session = session
        self.timeout = timeout
    }

    // MARK: - Reading

    /// The interface version the daemon exports.
    ///
    /// Worth calling first from anything long-lived: an "unknown method" error
    /// reads exactly like a daemon that is not running, and this distinguishes
    /// them in one round trip.
    public func interfaceVersion() async throws -> UInt32 {
        try await invoke(SkrepkaInterface.Member.interfaceVersion, ())
    }

    /// History, newest first with pinned entries hoisted. `limit` of 0 is every
    /// entry.
    public func history(limit: UInt32 = 0) async throws -> HistoryDocument {
        try await invoke(SkrepkaInterface.Member.history, limit)
    }

    /// Reads known peers and devices currently visible on the network.
    public func peers() async throws -> PeersDocument {
        try await invoke(SkrepkaInterface.Member.peers, ())
    }

    /// Reads the daemon’s session and sync diagnostics.
    public func diagnostics() async throws -> DiagnosticsDocument {
        try await invoke(SkrepkaInterface.Member.diagnostics, ())
    }

    // MARK: - Acting

    /// Copies the selected entry using its stored representations.
    public func copy(_ selector: ClipSelector) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.copy, selector)
    }

    /// Requests an immediate index exchange and reports the outcome.
    public func syncNow() async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.syncNow, ())
    }

    /// Forgets the device identified by the given fingerprint.
    public func unpair(fingerprint: String) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.unpair, fingerprint)
    }

    /// `choice` is one of ``PeerDocument/LivePushChoiceName``. Needs interface
    /// version 2 — see ``interfaceVersion()``.
    public func setLivePush(device: String, choice: String) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.setLivePush, (device, choice))
    }

    /// This proxy, waiting `timeout` for each reply instead.
    ///
    /// For the one member whose honest answer can outlast
    /// ``SkrepkaBus/callTimeout``: ``pair(with:)`` — see
    /// ``SkrepkaBus/pairingCallTimeout``.
    public func withTimeout(_ timeout: Duration) -> DaemonProxy {
        DaemonProxy(connection: connection, session: session, timeout: timeout)
    }

    // MARK: - Pairing

    /// Opens the pairing listener for the requested duration, or its default when zero.
    public func openPairing(seconds: UInt32) async throws -> PairingWindowDocument {
        try await invoke(SkrepkaInterface.Member.openPairing, seconds)
    }

    /// Closes the pairing listener and reports success even if it was already closed.
    public func closePairing() async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.closePairing, ())
    }

    /// Dials the peer identified by its fingerprint and returns its pairing proposal.
    public func pair(with fingerprint: String) async throws -> PairingProposalDocument {
        try await invoke(SkrepkaInterface.Member.pairWith, fingerprint)
    }

    /// Accepts or refuses the waiting proposal for the given device ID.
    public func confirmPairing(deviceID: String, accept: Bool) async throws -> ActionDocument {
        try await invoke(SkrepkaInterface.Member.confirmPairing, (deviceID, accept))
    }

    /// Every pairing a peer starts against this device, until the caller stops
    /// reading.
    ///
    /// The bus does not deliver a signal to a connection that has not asked for
    /// it, so this adds the match rule as well as subscribing. `AddMatch` is
    /// sent once per call; a caller that wants two streams of the same signal
    /// gets two rules, which the bus deduplicates by reference count.
    ///
    /// The subscription is taken *before* `AddMatch`, for the reason
    /// `AvahiDiscovery` subscribes before the object that will emit exists: the
    /// rule is what makes the bus start routing the signal here, so a
    /// `pairingRequested` emitted in the gap between the two would arrive at a
    /// connection with nobody reading and be dropped — and `skrepka pair` would
    /// then wait out its whole window for a prompt that already happened.
    /// Subscribing first cannot lose one: a subscriber with no rule yet simply
    /// has nothing delivered to it.
    public func pairingRequests() async throws -> AsyncStream<PairingProposalDocument> {
        try await subscribe(SkrepkaInterface.Signal.pairingRequested)
    }

    // MARK: - Plumbing

    /// Subscribes locally before asking the bus to route the signal, then
    /// skips any unreadable broadcast without closing the stream.
    func subscribe<Value>(_ signal: BusSignal<Value>) async throws -> AsyncStream<Value> {
        let messages = await connection.subscribeToSignal(
            interface: SkrepkaInterface.name,
            member: signal.name
        )
        let rule = """
            type='signal',sender='\(SkrepkaInterface.busName)',\
            interface='\(SkrepkaInterface.name)',\
            member='\(signal.name)'
            """
        try await addMatch(rule)
        return AsyncStream { continuation in
            let task = Task {
                for await message in messages {
                    guard let value = try? signal.body.decode(message.body[...]) else { continue }
                    continuation.yield(value)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Asks the bus to route matching signals to this connection.
    private func addMatch(_ rule: String) async throws {
        _ = try await send(
            DBusRequest.createMethodCall(
                destination: "org.freedesktop.DBus",
                path: "/org/freedesktop/DBus",
                interface: "org.freedesktop.DBus",
                method: "AddMatch",
                body: [.string(rule)]
            ),
            member: "AddMatch"
        )
    }

    /// Sends the operation's typed input and decodes its first reply field.
    func invoke<Input, Reply>(_ operation: BusOperation<Input, Reply>, _ input: Input) async throws -> Reply {
        let body = try await call(operation.name, operation.input.encode(input))
        guard let reply = try operation.reply.decode(body[...]) else {
            throw IPCError.unexpectedReply(member: operation.name)
        }
        return reply
    }

    /// Sends a method call and translates bus and transport failures to IPC errors.
    private func call(_ member: String, _ arguments: [DBusValue]) async throws -> [DBusValue] {
        let request = DBusRequest.createMethodCall(
            destination: SkrepkaInterface.busName,
            path: SkrepkaInterface.objectPath,
            interface: SkrepkaInterface.name,
            method: member,
            body: arguments
        )
        let answer: DBusMessage?
        do {
            answer = try await send(request, member: member)
        } catch {
            await dropTransport()
            throw error
        }
        guard let reply = answer else {
            await dropTransport()
            throw IPCError.noReply(member: member)
        }
        // Deliberately no ``dropTransport()`` here. An error reply is the bus
        // alive and answering — `UnknownMethod` from a daemon on an older
        // interface, `AccessDenied` from a policy that refuses the member — and
        // tearing the connection down over one would turn a well-formed refusal
        // into a reconnect the next call has to pay for.
        guard reply.messageType != .error else {
            throw IPCError.busError(member: member, name: reply.errorName ?? "", detail: reply.errorDetail)
        }
        return reply.body
    }

    /// Tells the session the connection this proxy holds is not worth reusing.
    ///
    /// Called for the transport-class failures only: a throw out of `send`, the
    /// timeout it turns into ``IPCError/timedOut(member:after:)``, and a reply
    /// that never arrived. There is no probe that separates those from a daemon
    /// that is merely slow, so the accepted trade is that a live daemon which
    /// exceeds ``SkrepkaBus/callTimeout`` also causes a reconnect. That costs
    /// one handshake and heals a genuinely dead channel, which nothing else
    /// here notices — the DBUS in `Package.resolved` reports a channel that
    /// dies under a live connection to nobody.
    private func dropTransport() async {
        guard let session else { return }
        await session.invalidate()
    }

    /// Every request goes out with ``timeout`` on it, and the library's
    /// deadline error becomes one the CLI can give advice about — `DBusError`
    /// reaching the user as `String(describing:)` says nothing they can act on.
    ///
    /// - Parameters:
    ///   - request: The method call.
    ///   - member: The member called, for the error.
    /// - Returns: The reply, or nil when the bus gave none.
    /// - Throws: ``IPCError/timedOut(member:after:)``, or what the connection throws.
    private func send(_ request: DBusRequest, member: String) async throws -> DBusMessage? {
        do {
            return try await connection.send(
                request, timeoutNanoseconds: timeout.wholeNanoseconds)
        } catch DBusError.timeout {
            throw IPCError.timedOut(member: member, after: timeout)
        }
    }
}

extension DBusMessage {
    /// The `errorName` header, which the library carries but exposes no
    /// accessor for; nil when the message has none.
    public var errorName: String? {
        Self.errorName(in: headerFields.map { (code: $0.code, value: $0.variant.value) })
    }

    /// Reads the error name from header values, so that captured headers can
    /// be checked without a live bus.
    ///
    /// - Parameter fields: Each header's code and value.
    /// - Returns: The name, or nil when there is no string-valued one.
    public static func errorName(
        in fields: [(code: HeaderField.Code, value: DBusValue)]
    ) -> String? {
        guard case .string(let name) = fields.first(where: { $0.code == .errorName })?.value
        else { return nil }
        return name
    }

    /// The human half of an error reply. D-Bus convention puts it first in the
    /// body as a string; a service that omits it is within its rights.
    public var errorDetail: String {
        guard case .string(let detail) = body.first else { return "" }
        return detail
    }
}
