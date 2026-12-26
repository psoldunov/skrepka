import Testing

@testable import SkrepkaLinuxUI

@Suite("Global Shortcuts portal payloads")
struct PortalPayloadTests {
    @Test("Response extracts the result code and vardict")
    func response() {
        let value = DBusValue.tuple([
            .uint32(0),
            .dictionary(["session_handle": .string("/session/skrepka")]),
        ])
        #expect(
            PortalResponse.parse(value)
                == PortalResponse(
                    code: 0,
                    results: ["session_handle": .string("/session/skrepka")]
                ))
    }

    @Test("Activated carries the optional compositor activation token")
    func activation() {
        let value = DBusValue.tuple([
            .objectPath("/session/skrepka"),
            .string("show-picker"),
            .uint64(42),
            .dictionary(["activation_token": .string("wayland-token")]),
        ])
        #expect(
            PortalActivation.parse(value)
                == PortalActivation(
                    session: "/session/skrepka",
                    shortcutID: "show-picker",
                    activationToken: "wayland-token"
                ))
    }

    @Test("Bound shortcut uses portal's display-ready description")
    func shortcuts() {
        let value = DBusValue.array(
            elementSignature: "(sa{sv})",
            values: [
                .tuple([
                    .string("show-picker"),
                    .dictionary(["trigger_description": .string("Super+Shift+V")]),
                ])
            ]
        )
        #expect(
            PortalShortcut.parseList(value)
                == [PortalShortcut(identifier: "show-picker", triggerDescription: "Super+Shift+V")]
        )
    }

    @Test("Request path is predictable before the portal method call")
    func requestPath() {
        #expect(
            PortalRequestPath.make(uniqueName: ":1.42", token: "skrepka_123")
                == "/org/freedesktop/portal/desktop/request/1_42/skrepka_123")
    }

    /// The answer arrives at a path made from the token the call carries, so a
    /// token read wrongly is an answer never heard.
    @Test("a call's own token is the one its answer is awaited under")
    func handleToken() {
        let options = RemoteDesktopPortalPayload.createOptions(request: "request_1", session: "session_1")
        #expect(PortalRequest.handleToken(in: [options]) == "request_1")
        let shortcut = DBusValue.tuple([
            .string("show-picker"), .dictionary(["handle_token": .string("other")]),
        ])
        #expect(
            PortalRequest.handleToken(in: [
                .objectPath("/session"),
                .array(elementSignature: "(sa{sv})", values: [shortcut]),
                .string(""),
                .dictionary(["handle_token": .string("request_2")]),
            ]) == "request_2")
        #expect(PortalRequest.handleToken(in: [.objectPath("/session")]) == nil)
    }

    @Test("tokens are unique and fit in an object path")
    func tokens() {
        let token = PortalRequest.makeToken("request")
        #expect(token.wholeMatch(of: /request_[0-9A-F]{32}/) != nil)
        #expect(token != PortalRequest.makeToken("request"))
    }
}
