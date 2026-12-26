// The portal session: create it, bind `show-picker` — every session, see
// `ShortcutStep.opening` — list what is bound when the bind's answer does not
// say, and listen for the shortcut firing. Every request answers
// through an `org.freedesktop.portal.Request` object — see ``PortalRequest``.
extension GlobalShortcuts {
    static let pickerShortcutID = "show-picker"

    /// Creates a portal session, then binds the shortcut in it.
    func beginSession() {
        let sessionToken = PortalRequest.makeToken("session")
        request(
            method: "CreateSession",
            values: [
                .dictionary([
                    "handle_token": .string(PortalRequest.makeToken("request")),
                    "session_handle_token": .string(sessionToken),
                ])
            ]
        ) { [weak self] result in
            guard let self else { return }
            guard case .success(let response) = result, response.code == 0,
                let handle = response.results["session_handle"]?.stringValue
            else {
                setState(.unavailable("the portal refused a session: \(Self.describe(result))"))
                return
            }
            session = handle
            subscribeToSession(handle)
            take(ShortcutStep.opening, handle: handle)
        }
    }

    private func subscribeToSession(_ handle: String) {
        guard let connection else { return }
        signals = [
            DBusSignalSubscription(
                connection: connection,
                sender: Self.portalName,
                interface: "org.freedesktop.portal.Session",
                member: "Closed",
                path: handle
            ) { [weak self] _, _ in self?.beginSession() },
            DBusSignalSubscription(
                connection: connection,
                sender: Self.portalName,
                interface: "org.freedesktop.portal.GlobalShortcuts",
                member: "Activated",
                path: Self.portalPath
            ) { [weak self] _, value in self?.receiveActivation(value) },
            DBusSignalSubscription(
                connection: connection,
                sender: Self.portalName,
                interface: "org.freedesktop.portal.GlobalShortcuts",
                member: "ShortcutsChanged",
                path: Self.portalPath
            ) { [weak self] _, value in self?.receiveShortcutsChanged(value) },
        ]
    }

    private func listShortcuts(_ handle: String) {
        let options = requestOptions()
        request(method: "ListShortcuts", values: [.objectPath(handle), options]) { [weak self] result in
            self?.take(ShortcutStep.afterListing(result), handle: handle)
        }
    }

    private func take(_ step: ShortcutStep, handle: String) {
        switch step {
        case .bound(let trigger): setState(.bound(trigger))
        case .bind: bindShortcut(handle)
        case .list: listShortcuts(handle)
        case .unbound(let reason): setState(.unbound(reason))
        }
    }

    private func bindShortcut(_ handle: String) {
        let shortcut = DBusValue.tuple([
            .string(Self.pickerShortcutID),
            .dictionary([
                "description": .string("Open the clipboard picker"),
                "preferred_trigger": .string(GlobalShortcutTrigger.showPicker),
            ]),
        ])
        request(
            method: "BindShortcuts",
            values: [
                .objectPath(handle),
                .array(elementSignature: "(sa{sv})", values: [shortcut]),
                .string(""),
                requestOptions(),
            ]
        ) { [weak self] result in
            self?.take(ShortcutStep.afterBinding(result), handle: handle)
        }
    }

    private func receiveActivation(_ value: DBusValue) {
        guard let activation = PortalActivation.parse(value), activation.session == session else { return }
        onActivated?(activation.shortcutID, activation.activationToken)
    }

    private func receiveShortcutsChanged(_ value: DBusValue) {
        guard let values = value.children, values.first?.stringValue == session else { return }
        apply(shortcuts: PortalShortcut.parseList(values.dropFirst().first))
    }

    /// Takes the shortcuts the portal says it now has.
    ///
    /// - Parameter shortcuts: The session's whole list.
    private func apply(shortcuts: [PortalShortcut]) {
        guard let trigger = ShortcutStep.trigger(in: shortcuts) else {
            setState(.unbound(ShortcutStep.noKey))
            return
        }
        setState(.bound(trigger))
    }

    /// A request's outcome in words, for the state and the journal.
    static func describe(_ result: Result<PortalResponse, DBusError>) -> String {
        switch result {
        case .failure(let error): error.description
        case .success(let response): PortalResponse.describe(code: response.code)
        }
    }

    /// - Returns: The options every request takes: a token of its own.
    private func requestOptions() -> DBusValue {
        .dictionary(["handle_token": .string(PortalRequest.makeToken("request"))])
    }

    /// Asks the shortcuts portal, keeping the request until it is answered.
    /// Does nothing without a connection.
    ///
    /// - Parameters:
    ///   - method: The method to call.
    ///   - values: Its arguments.
    ///   - completion: Called with the answer.
    private func request(
        method: String,
        values: [DBusValue],
        completion: @escaping PortalRequest.Completion
    ) {
        guard let connection else { return }
        let request = PortalRequest(
            connection: connection,
            interface: "org.freedesktop.portal.GlobalShortcuts",
            method: method,
            values: values,
            completion: completion,
            remove: { [weak self] token in self?.requests[token] = nil }
        )
        requests[request.token] = request
    }
}
