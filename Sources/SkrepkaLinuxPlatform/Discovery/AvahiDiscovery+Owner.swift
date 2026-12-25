import DBUS
import Logging
import SkrepkaSync

extension AvahiDiscovery {
    /// Watches the bus-owned name so a stopped responder is reported immediately.
    func watchOwner() async -> Task<Void, Never>? {
        do {
            let changes = try await signals(
                interface: AvahiNames.BusDaemon.interface, member: "NameOwnerChanged")
            _ = try await call(
                destination: AvahiNames.BusDaemon.name,
                path: AvahiNames.BusDaemon.path,
                interface: AvahiNames.BusDaemon.interface,
                method: AvahiNames.BusDaemon.addMatch,
                [
                    .string(
                        "type='signal',sender='org.freedesktop.DBus',"
                            + "interface='org.freedesktop.DBus',member='NameOwnerChanged',"
                            + "arg0='org.freedesktop.Avahi'")
                ])
            avahiOwner = await avahiNameOwner()
            return Task { [weak self] in
                for await message in changes {
                    guard !Task.isCancelled else { return }
                    await self?.receiveOwnerChange(message)
                }
            }
        } catch {
            logger.warning("cannot watch avahi's bus owner", metadata: ["reason": "\(describe(error))"])
            return nil
        }
    }

    /// Accepts only the bus daemon's loss notification for Avahi's well-known name.
    func receiveOwnerChange(_ message: DBusMessage) {
        guard message.sender == AvahiNames.BusDaemon.name,
            message.path == AvahiNames.BusDaemon.path,
            message.body.count == 3,
            case .string(AvahiNames.busName) = message.body[0],
            case .string(let old) = message.body[1],
            case .string("") = message.body[2]
        else { return }
        ownerVanished(old)
    }

    /// Invalidates only the departed owner's objects; a newer recovery wins.
    func ownerVanished(_ owner: String) {
        guard avahiOwner == nil || avahiOwner == owner else { return }
        avahiOwner = nil
        if announcer == nil, published != nil {
            entryGroupPath = nil
            reportLoss(.advertisingLost(reason: "avahi-daemon stopped"))
        }
        guard browserPath != nil || !browseTasks.isEmpty else { return }
        for task in browseTasks { task.cancel() }
        browseTasks = []
        browserPath = nil
        isBrowseReady = false
        forgetRecordWatches()
        emit(.stalled(.browsingStalled(reason: "avahi-daemon stopped")))
    }
}
