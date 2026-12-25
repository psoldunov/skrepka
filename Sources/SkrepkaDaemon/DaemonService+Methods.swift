import DBUS
import SkrepkaIPC
import SkrepkaSync

extension DaemonService {
    /// The bound wire object and the waiting-call names derived from its declarations.
    struct ExportPlan {
        let object: DBusObjectServer.ExportedObject
        let waiting: Set<String>
    }

    private struct BoundMethod {
        let method: DBusObjectServer.Method
        let mayWait: Bool
    }

    /// Builds the object and dispatch policy from the bound IPC declarations.
    func exportPlan() -> ExportPlan {
        let bound = methods
        let object = DBusObjectServer.ExportedObject(
            path: SkrepkaInterface.objectPath,
            interfaces: [
                DBusObjectServer.Interface(
                    name: SkrepkaInterface.name,
                    methods: bound.map(\.method),
                    signals: [
                        SkrepkaInterface.Signal.historyChanged.exported,
                        SkrepkaInterface.Signal.pairingRequested.exported,
                        SkrepkaInterface.Signal.transfersChanged.exported,
                    ]
                )
            ]
        )
        return ExportPlan(object: object, waiting: Set(bound.filter(\.mayWait).map { $0.method.name }))
    }

    /// Binds each wire declaration to the daemon method that implements it.
    private var methods: [BoundMethod] {
        let daemon = daemonReference
        return [
            bind(SkrepkaInterface.Member.interfaceVersion) { _ in SkrepkaInterface.version },
            bind(SkrepkaInterface.Member.history) { await daemon.historyDocument(limit: $0) },
            bind(SkrepkaInterface.Member.peers) { _ in await daemon.peersDocument() },
            bind(SkrepkaInterface.Member.diagnostics) { _ in await daemon.diagnosticsDocument() },
            bind(SkrepkaInterface.Member.copy) { await daemon.copy($0) },
            bind(SkrepkaInterface.Member.submit) { await daemon.submit($0) },
            bind(SkrepkaInterface.Member.setShellExtensionActive) {
                await daemon.setShellExtensionActive($0)
            },
            bind(SkrepkaInterface.Member.search) { await daemon.searchDocument(query: $0.0, limit: $0.1) },
            bind(SkrepkaInterface.Member.copyAs) { await daemon.copyAs($0.0, style: $0.1) },
            bind(SkrepkaInterface.Member.setPinned) { await daemon.setPinned($0.0, pinned: $0.1) },
            bind(SkrepkaInterface.Member.delete) { await daemon.delete($0) },
            bind(SkrepkaInterface.Member.clear) { await daemon.clear(keepingPinned: $0) },
            bind(SkrepkaInterface.Member.preview) { await daemon.preview($0.0, maxBytes: $0.1) },
            bind(SkrepkaInterface.Member.previewLayer) {
                await daemon.previewLayer($0.0, index: $0.1.0, maxBytes: $0.1.1)
            },
            bind(SkrepkaInterface.Member.syncNow) { _ in await daemon.syncNow() },
            bind(SkrepkaInterface.Member.unpair) { await daemon.unpair(fingerprint: $0) },
            bind(SkrepkaInterface.Member.setLivePush) { arguments in
                guard let choice = LivePushChoice(rawValue: arguments.1) else {
                    throw ServiceError.badArguments(SkrepkaInterface.Member.setLivePush.name)
                }
                return await daemon.setLivePush(device: arguments.0, choice: choice)
            },
            bind(SkrepkaInterface.Member.openPairing) { seconds in
                let duration = seconds == 0 ? Daemon.defaultPairingWindow : .seconds(Int64(seconds))
                return try await daemon.openPairing(for: duration)
            },
            bind(SkrepkaInterface.Member.closePairing) { _ in
                await daemon.closePairing()
                return .succeeded()
            },
            bind(SkrepkaInterface.Member.pairWith) { try await daemon.pair(withFingerprint: $0) },
            bind(SkrepkaInterface.Member.confirmPairing) { arguments in
                guard let deviceID = SyncDeviceID(hex: arguments.0) else {
                    throw ServiceError.badArguments(SkrepkaInterface.Member.confirmPairing.name)
                }
                return await daemon.answerPairing(deviceID: deviceID, accept: arguments.1)
            },
            bind(SkrepkaInterface.Member.settings) { _ in await daemon.settingsDocument() },
            bind(SkrepkaInterface.Member.setSettings) { await daemon.applySettings($0) },
            bind(SkrepkaInterface.Member.transfers) { _ in await daemon.transfersDocument() },
        ]
    }

    /// Dispatches a matching request to its implementation. Invalid counts,
    /// types and unreadable payloads share the same service error.
    private func bind<Input, Reply>(
        _ operation: BusOperation<Input, Reply>,
        _ run: @escaping @Sendable (Input) async throws -> Reply
    ) -> BoundMethod {
        let method = DBusObjectServer.Method(
            name: operation.name,
            inputArgs: operation.input.fields,
            outputArgs: operation.reply.fields
        ) { context in
            guard context.arguments.count == operation.input.fields.count,
                let input = try? operation.input.decode(context.arguments[...])
            else { throw ServiceError.badArguments(operation.name) }
            let reply = try await run(input)
            return try operation.reply.encode(reply)
        }
        return BoundMethod(method: method, mayWait: operation.mayWait)
    }
}
