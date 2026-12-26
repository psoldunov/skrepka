import DBUS

/// The body shared by signal publishers, subscribers and introspection.
package struct BusSignal<Value: Sendable>: Sendable {
    package let name: String
    package let body: BusBody<Value>

    /// Declares a signal and its payload in wire order.
    init(_ name: String, _ body: BusBody<Value>) {
        self.name = name
        self.body = body
    }

    /// The signal metadata exported alongside the daemon's methods.
    package var exported: DBusObjectServer.Signal {
        .init(name: name, args: body.fields)
    }
}
