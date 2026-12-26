import DBUS
import Foundation
import Glibc
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaIPC

@Suite("Private daemon bus", .temporaryFolders)
struct DaemonBusTests {
    /// Exercises the legacy wire contract without a desktop session.
    @Test("proxy operations and foreign calls round trip through the exported object")
    func roundTrip() async throws {
        let directory = TemporaryFolders.path("bus")
        let (bus, address) = try startBus(in: directory)
        defer { stopBus(bus) }

        let server = BusSession(bus: .session, address: address)
        let client = BusSession(bus: .session, address: address)
        let calls = CallGate<DBusMessage>()
        var options = DaemonOptions()
        options.syncEnabled = false
        options.dataDirectory = directory
        let daemon = try Daemon(options: options, environment: [:])
        TemporaryFolders.atEnd { await daemon.stop() }
        let service = DaemonService(daemon: daemon, session: server, calls: calls)
        do {
            try await BusNameClaim.claim(SkrepkaInterface.busName, over: server, holding: calls)
            try await service.start()
            try await exercise(try await client.connection())
        } catch {
            await stop(client, service, server)
            throw error
        }
        await stop(client, service, server)
    }

    /// Creates the folder and starts a private bus in it.
    ///
    /// A bus that prints no usable address is stopped here, because the caller's
    /// `defer` is not yet in place.
    ///
    /// - Parameter directory: The folder to create, readable by this user alone.
    /// - Returns: The running bus, for ``stopBus(_:)``, and its address.
    /// - Throws: When the folder or the process cannot be set up, or the bus
    ///   prints no unix address.
    func startBus(in directory: URL) throws -> (bus: Process, address: String) {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        let bus = try makeBus(in: directory)
        try bus.run()
        do {
            let pipe = try #require(bus.standardOutput as? Pipe)
            let address = try #require(String(data: pipe.fileHandleForReading.availableData, encoding: .utf8))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            try #require(address.hasPrefix("unix:"))
            return (bus, address)
        } catch {
            stopBus(bus)
            throw error
        }
    }

    /// Configures a bus with its own socket and no service activation.
    func makeBus(in directory: URL) throws -> Process {
        let config = directory.appending(path: "bus.conf")
        try """
        <busconfig>
          <listen>unix:path=\(directory.path)/bus</listen>
          <auth>EXTERNAL</auth>
          <policy context="default">
            <allow own="*"/>
            <allow send_destination="*" eavesdrop="false"/>
            <allow receive_sender="*"/>
          </policy>
        </busconfig>
        """.write(to: config, atomically: true, encoding: .utf8)
        let bus = Process()
        let output = Pipe()
        bus.executableURL = URL(filePath: "/usr/bin/env")
        bus.arguments = ["dbus-daemon", "--config-file=\(config.path)", "--nofork", "--print-address"]
        bus.standardOutput = output
        return bus
    }

    /// Reaps the test subprocess even when the runner passes down a blocked SIGTERM.
    func stopBus(_ bus: Process) {
        if bus.isRunning { _ = kill(bus.processIdentifier, SIGKILL) }
        bus.waitUntilExit()
    }

    /// Closes both explicit bus connections before their subprocess exits.
    func stop(_ client: BusSession, _ service: DaemonService, _ server: BusSession) async {
        await client.stop()
        await service.stop()
        await server.stop()
    }

    /// Checks typed replies and raw errors on the client connection.
    ///
    /// - Parameter connection: The client connection to call over.
    /// - Throws: When a call fails.
    private func exercise(_ connection: DBusClient.Connection) async throws {
        let proxy = DaemonProxy(connection: connection)
        let submitted = try await proxy.invoke(
            SkrepkaInterface.Member.submit,
            SubmitRequest(representations: ["text/plain;charset=utf-8": "cHJpdmF0ZSBidXM="]))
        #expect(submitted.ok)
        #expect(try await proxy.history().total == 1)

        let copy = try await proxy.copy(.position(1))
        #expect(!copy.ok)
        #expect(copy.detail.contains("no clipboard"))

        let changed = try await proxy.setSettings(SettingsPatch(maximumItems: 25))
        #expect(changed.ok)
        #expect(try await proxy.settings().retention.maximumItems == 25)

        try await expectMalformedCall(connection, member: "SetSettings", body: [.string("{")])
        try await expectMalformedCall(connection, member: "Copy", body: [.uint32(1)])
        try await expectMalformedCall(
            connection, member: "SetLivePush", body: [.string("ABCD"), .string("off"), .string("on")])
        try await expectMalformedCall(
            connection, member: "SetLivePush", body: [.string("ABCD"), .string("sometimes")])
        try await expectMalformedCall(
            connection, member: "Search", body: [.string("private"), .int32(-1)])

        try await expectMalformedCall(connection, member: "History", body: [.uint16(1)])
        try await expectMalformedCall(connection, member: "History", body: [])
        try await expectMalformedCall(connection, member: "Copy", body: [.string("1"), .string("2")])
        try await expectMalformedCall(connection, member: "Peers", body: [.string("extra")])
        try await expectMalformedCall(connection, member: "Submit", body: [.string("{")])

        let xml = try await foreignCall(
            connection, member: "Introspect", interface: "org.freedesktop.DBus.Introspectable")
        #expect(xml.body == [.string(legacyIntrospection)])
    }

    /// Checks the legacy error name and message for malformed foreign calls.
    private func expectMalformedCall(
        _ connection: DBusClient.Connection, member: String, body: [DBusValue]
    ) async throws {
        let reply = try await foreignCall(connection, member: member, body: body)
        #expect(reply.messageType == .error)
        #expect(
            reply.headerFields.first { $0.code == .errorName }?.variant.value
                == .string("org.freedesktop.DBus.Error.Failed"))
        #expect(reply.body.first == .string("\(member) was called with arguments this build cannot read"))
    }

    /// Sends a raw request with legacy names, independently of the proxy declarations.
    private func foreignCall(
        _ connection: DBusClient.Connection,
        member: String,
        interface: String = "dev.soldunov.Skrepka1",
        body: [DBusValue] = []
    ) async throws -> DBusMessage {
        let reply = try await connection.send(
            DBusRequest.createMethodCall(
                destination: "dev.soldunov.Skrepka",
                path: "/dev/soldunov/Skrepka",
                interface: interface,
                method: member,
                body: body
            ),
            timeoutNanoseconds: 5_000_000_000
        )
        return try #require(reply)
    }
}

/// The complete Introspect reply captured before the wire declarations were consolidated.
private let legacyIntrospection = """
    <!DOCTYPE node PUBLIC "-//freedesktop//DTD D-BUS Object Introspection 1.0//EN" "http://www.freedesktop.org/standards/dbus/1.0/introspect.dtd">
    <node>
      <interface name="org.freedesktop.DBus.Introspectable">
        <method name="Introspect">
          <arg name="data" type="s" direction="out"/>
        </method>
      </interface>
      <interface name="dev.soldunov.Skrepka1">
        <method name="InterfaceVersion">
          <arg name="version" type="u" direction="out"/>
        </method>
        <method name="History">
          <arg name="limit" type="u" direction="in"/>
          <arg name="history" type="s" direction="out"/>
        </method>
        <method name="Peers">
          <arg name="peers" type="s" direction="out"/>
        </method>
        <method name="Diagnostics">
          <arg name="diagnostics" type="s" direction="out"/>
        </method>
        <method name="Copy">
          <arg name="selector" type="s" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Submit">
          <arg name="clip" type="s" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="SetShellExtensionActive">
          <arg name="active" type="b" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Search">
          <arg name="query" type="s" direction="in"/>
          <arg name="limit" type="u" direction="in"/>
          <arg name="history" type="s" direction="out"/>
        </method>
        <method name="CopyAs">
          <arg name="selector" type="s" direction="in"/>
          <arg name="style" type="s" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="SetPinned">
          <arg name="selector" type="s" direction="in"/>
          <arg name="pinned" type="b" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Delete">
          <arg name="selector" type="s" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Clear">
          <arg name="keepPinned" type="b" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Preview">
          <arg name="selector" type="s" direction="in"/>
          <arg name="maxBytes" type="u" direction="in"/>
          <arg name="preview" type="s" direction="out"/>
        </method>
        <method name="PreviewLayer">
          <arg name="selector" type="s" direction="in"/>
          <arg name="index" type="u" direction="in"/>
          <arg name="maxBytes" type="u" direction="in"/>
          <arg name="preview" type="s" direction="out"/>
        </method>
        <method name="SyncNow">
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Unpair">
          <arg name="fingerprint" type="s" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="SetLivePush">
          <arg name="device" type="s" direction="in"/>
          <arg name="choice" type="s" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="OpenPairing">
          <arg name="seconds" type="u" direction="in"/>
          <arg name="window" type="s" direction="out"/>
        </method>
        <method name="ClosePairing">
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="PairWith">
          <arg name="fingerprint" type="s" direction="in"/>
          <arg name="proposal" type="s" direction="out"/>
        </method>
        <method name="ConfirmPairing">
          <arg name="deviceId" type="s" direction="in"/>
          <arg name="accept" type="b" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Settings">
          <arg name="settings" type="s" direction="out"/>
        </method>
        <method name="SetSettings">
          <arg name="patch" type="s" direction="in"/>
          <arg name="result" type="s" direction="out"/>
        </method>
        <method name="Transfers">
          <arg name="transfers" type="s" direction="out"/>
        </method>
        <signal name="HistoryChanged">
        </signal>
        <signal name="PairingRequested">
          <arg name="proposal" type="s"/>
        </signal>
        <signal name="TransfersChanged">
          <arg name="transfers" type="s"/>
        </signal>
      </interface>
    </node>
    """
