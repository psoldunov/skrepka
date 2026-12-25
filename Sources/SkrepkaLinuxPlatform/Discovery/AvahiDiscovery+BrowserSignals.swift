import DBUS
import Foundation
import SkrepkaIPC

extension AvahiDiscovery {
    /// Subscribes to an entire browser interface and returns its ordered signal stream.
    ///
    /// The pinned library matches subscription members exactly. Its unmatched-message
    /// handler is awaited in the receive loop, so yielding here preserves bus order.
    /// Avahi directs browser signals to this connection; no broadcast match is needed.
    /// Signals received before browser creation replies are buffered for path claiming.
    func browserSignals(interface: String) async throws -> AsyncStream<DBusMessage> {
        let connection = try await session.connection()
        try Task.checkCancellation()
        let (stream, sink) = AsyncStream<DBusMessage>.makeStream()
        browserSignalSinks[interface]?.finish()
        browserSignalSinks[interface] = sink
        await connection.setMessageHandler { [weak self] message in
            await self?.enqueueBrowserSignal(message)
        }
        return stream
    }

    /// Enqueues one inbound signal under its interface, returning no value.
    private func enqueueBrowserSignal(_ message: DBusMessage) {
        guard message.messageType == .signal, let interface = message.interface else { return }
        browserSignalSinks[interface]?.yield(message)
    }

    /// Consumes one interface stream sequentially and returns its cancellable task.
    func consumeBrowserSignals(_ stream: AsyncStream<DBusMessage>) -> Task<Void, Never> {
        Task { [weak self] in
            for await message in stream {
                guard !Task.isCancelled else { return }
                await self?.receiveBrowserSignal(message)
            }
        }
    }

    /// Routes one ordered signal to the browser identified by its interface.
    private func receiveBrowserSignal(_ message: DBusMessage) {
        switch message.interface {
        case AvahiNames.Interface.serviceBrowser: receiveServiceSignal(message)
        case AvahiNames.RecordBrowser.interface: receiveRecordSignal(message)
        default: return
        }
    }

    /// Finishes and forgets the browser streams when their browse ends or restarts.
    func finishBrowserSignals() {
        for sink in browserSignalSinks.values { sink.finish() }
        browserSignalSinks = [:]
    }
}
