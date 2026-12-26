import DBUS
import Foundation
import Logging
import SkrepkaIPC
import SkrepkaSync

/// Exports ``SkrepkaIPC/SkrepkaInterface`` on the session bus and routes it to
/// the daemon.
///
/// **This is not optional and it is not deferrable**, whatever it looks like
/// while the CLI is the only client. It is how the Phase 8 GNOME Shell
/// extension talks to the daemon, and designing it now is what stops an
/// interface being retrofitted around a JavaScript client written later — one
/// that ships through a review queue and cannot be changed in step with the
/// daemon.
///
/// Binds the wire declarations to ``Daemon`` and broadcasts its change streams.
public actor DaemonService {
    private let daemon: Daemon
    private let session: BusSession
    private let calls: CallGate<DBusMessage>
    private let dispatch = CallDispatch<DBusMessage>()
    private let logger: Logger
    private var server: DBusObjectServer?
    private var historyTask: Task<Void, Never>?
    private var pairingTask: Task<Void, Never>?
    private var transfersTask: Task<Void, Never>?

    /// The daemon, for the method table in `DaemonService+Methods.swift`.
    ///
    /// `nonisolated` because it is an immutable `let` to an actor: the handlers
    /// capture it and hop onto the daemon themselves, which is what keeps a
    /// long-running call — `OpenPairing`, which waits for a listener to bind —
    /// from holding this actor while it runs.
    nonisolated var daemonReference: Daemon { daemon }

    /// - Parameter session: the session bus this exports on, **already owning**
    ///   ``SkrepkaIPC/SkrepkaInterface/busName``. ``DaemonRunner`` opens it and
    ///   claims the name with ``BusNameClaim`` before the daemon is built, so
    ///   that a second `skrepkad` loses the race before it opens the store.
    ///   Whoever opened the session closes it; ``stop()`` deliberately does not.
    /// - Parameter calls: the gate ``BusNameClaim`` made the session's message
    ///   handler, holding every call that arrived since the name was won.
    ///   ``start()`` opens it onto the exported object.
    public init(
        daemon: Daemon,
        session: BusSession,
        calls: CallGate<DBusMessage>,
        logger: Logger = Logger(label: "skrepka.service")
    ) {
        self.daemon = daemon
        self.session = session
        self.calls = calls
        self.logger = logger
    }

    /// Exports the object on the session that already holds the name.
    ///
    /// The export comes last on purpose: a name on the bus is a promise that
    /// something behind it can answer, so the object is published only once the
    /// daemon is up. The *name* is claimed much earlier — see ``BusNameClaim`` —
    /// and the calls that reach it in between wait in the ``CallGate`` until
    /// this opens it.
    public func start() async throws {
        let connection = try await session.connection()

        let server = DBusObjectServer(
            connection: BusReplyConnection(writer: connection),
            logger: logger
        )
        let plan = exportPlan()
        await server.export(plan.object)
        self.server = server
        startSignalPumps(on: connection)
        await calls.open { [weak server, dispatch, waiting = plan.waiting] message in
            let server = server
            let key = waiting.contains(message.member ?? "") ? nil : message.sender
            await dispatch.receive(message, orderedAs: key) { message in
                await server?.handle(message: message)
            }
        }
        logger.notice("exported \(SkrepkaInterface.name) on the session bus")
    }

    /// Unexports the object and stops the signal pumps.
    ///
    /// The session is left open: it is the runner's, opened before this existed
    /// so the name could be claimed first, and closing it from here would drop
    /// the connection out from under a caller that has not finished with it.
    /// The runner closes it last, after the daemon has stopped.
    public func stop() async {
        await dispatch.stop()
        historyTask?.cancel()
        historyTask = nil
        pairingTask?.cancel()
        pairingTask = nil
        transfersTask?.cancel()
        transfersTask = nil
        await server?.unexport(path: SkrepkaInterface.objectPath)
        server = nil
    }

    /// Turns the daemon's change streams into bus signals.
    ///
    /// One pump per signal rather than one for all, because the signals mean
    /// different things to a subscriber and a client may want only one — a
    /// GNOME menu redraws on history and does not care about pairing.
    ///
    /// The history pump announces once as it starts, after subscribing so no
    /// change falls between the two: a client that stayed subscribed across a
    /// daemon restart would otherwise keep the old daemon's history until the
    /// next copy.
    ///
    /// - Parameter connection: The bus connection the signals go out on.
    private func startSignalPumps(on connection: DBusClient.Connection) {
        historyTask = Task { [weak self] in
            guard let self else { return }
            let changes = await self.daemon.historyChanges()
            await self.emit(SkrepkaInterface.Signal.historyChanged, (), on: connection)
            for await _ in changes {
                await self.emit(SkrepkaInterface.Signal.historyChanged, (), on: connection)
            }
        }
        pairingTask = Task { [weak self] in
            guard let self else { return }
            for await proposal in await self.daemon.pairingProposals() {
                await self.emit(SkrepkaInterface.Signal.pairingRequested, proposal, on: connection)
            }
        }
        transfersTask = Task { [weak self] in
            guard let self else { return }
            for await transfers in await self.daemon.transferUpdates() {
                await self.emit(
                    SkrepkaInterface.Signal.transfersChanged, Daemon.document(transfers), on: connection)
            }
        }
    }

    /// Broadcasts an encodable change. A later snapshot supersedes one that
    /// cannot encode, and the current state remains readable through a call.
    private func emit<Value>(
        _ declaration: BusSignal<Value>,
        _ value: Value,
        on connection: DBusClient.Connection
    ) async {
        guard let body = try? declaration.body.encode(value) else { return }
        let signal = DBusRequest.createSignal(
            path: SkrepkaInterface.objectPath,
            interface: SkrepkaInterface.name,
            name: declaration.name,
            body: body
        )
        do {
            _ = try await connection.send.send(signal)
        } catch {
            // Logged and dropped. A signal nobody is subscribed to is the
            // ordinary case, and a broadcast that failed must not take the
            // daemon down — the state it was announcing is still readable by
            // calling the matching method.
            logger.debug(
                "could not emit \(declaration.name)",
                metadata: ["error": .string(String(describing: error))]
            )
        }
    }
}
