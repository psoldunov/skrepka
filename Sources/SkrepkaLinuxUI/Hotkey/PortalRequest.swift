import Foundation

/// One portal call and the answer that arrives later, as a `Response` signal on
/// an object whose path the caller works out from the token it sent.
final class PortalRequest {
    typealias Completion = (Result<PortalResponse, DBusError>) -> Void

    let token: String
    private var subscription: DBusSignalSubscription?
    private var finished = false
    private let completion: Completion
    private let remove: (String) -> Void

    /// Listens for the answer, then makes the call.
    ///
    /// - Parameters:
    ///   - connection: The connection the portal knows the app by.
    ///   - interface: The portal interface.
    ///   - method: The method to call.
    ///   - values: Its arguments, the last dictionary with a `handle_token`
    ///     from ``makeToken(_:)``.
    ///   - completion: Called once, with the answer or why there is none.
    ///   - remove: Called after `completion` with ``token``, for the caller to
    ///     drop the request it keeps under it.
    init(
        connection: DBusConnection,
        interface: String,
        method: String,
        values: [DBusValue],
        completion: @escaping Completion,
        remove: @escaping (String) -> Void
    ) {
        token = Self.handleToken(in: values) ?? Self.makeToken("request")
        self.completion = completion
        self.remove = remove
        subscription = DBusSignalSubscription(
            connection: connection,
            sender: "org.freedesktop.portal.Desktop",
            interface: "org.freedesktop.portal.Request",
            member: "Response",
            path: PortalRequestPath.make(uniqueName: connection.uniqueName, token: token)
        ) { [weak self] _, value in
            self?.receive(value)
        }
        connection.call(
            destination: "org.freedesktop.portal.Desktop",
            path: "/org/freedesktop/portal/desktop",
            interface: interface,
            method: method,
            parameters: .tuple(values)
        ) { [weak self] result in
            guard case .failure(let error) = result else { return }
            self?.finish(.failure(error))
        }
    }

    /// A token no other request or session of this app has.
    ///
    /// - Parameter prefix: What it is for, `request` or `session`.
    /// - Returns: The prefix and a UUID, in the characters an object path takes.
    static func makeToken(_ prefix: String) -> String {
        "\(prefix)_\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
    }

    /// The token a call carries.
    ///
    /// - Parameter values: The call's arguments.
    /// - Returns: The `handle_token` of the last dictionary, if it has one.
    static func handleToken(in values: [DBusValue]) -> String? {
        values.reversed().compactMap(\.dictionaryValue).first?["handle_token"]?.stringValue
    }

    private func receive(_ value: DBusValue) {
        guard let response = PortalResponse.parse(value) else {
            finish(.failure(DBusError(name: nil, message: "invalid portal Response payload")))
            return
        }
        finish(.success(response))
    }

    private func finish(_ result: Result<PortalResponse, DBusError>) {
        guard !finished else { return }
        finished = true
        subscription?.cancel()
        subscription = nil
        completion(result)
        remove(token)
    }
}
