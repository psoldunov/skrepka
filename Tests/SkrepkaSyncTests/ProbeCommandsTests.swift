import Foundation
import SkrepkaSync
import SkrepkaTestSupport
import Testing

@testable import SkrepkaProbe

/// What the probe reads from its command line and from standard input.
@Suite("Probe commands", .temporaryFolders)
struct ProbeCommandsTests {
    /// The commands of a peer that is not listening, over a store in the test's
    /// folder.
    ///
    /// - Returns: The commands, and the store they act on.
    /// - Throws: What `ProbePeer.init` throws.
    private static func commands() async throws -> (commands: ProbeCommands, store: ProbeStore) {
        var options = ProbeOptions()
        options.directory = TemporaryFolders.path("probe")
        let peer = try ProbePeer(options: options)
        let store = await peer.store
        return (ProbeCommands(peer: peer, store: store), store)
    }

    @Test("Text to add starts after the verb, wherever the verb starts")
    func addKeepsItsText() async throws {
        let commands = try await Self.commands().commands

        #expect(commands.text(after: "add", in: "add hi  there ") == "hi  there")
        #expect(commands.text(after: "add", in: "  add hi") == "hi")
    }

    @Test("A port that is not a port is refused", arguments: ["4800x", "", "-1", "65536"])
    func refusesABadPort(value: String) {
        #expect(throws: ProbeError.self) {
            _ = try ProbeOptions.parse(["run", "--port", value])
        }
    }

    @Test("A port is taken as given, zero included", arguments: [0, 4800, 65535])
    func takesAPort(value: Int) throws {
        #expect(try ProbeOptions.parse(["run", "--port", "\(value)"]).port == value)
    }

    @Test(
        "A command without its argument says what it needs",
        arguments: [
            ("pin", "'pin' needs a content hash"),
            ("unpin", "'unpin' needs a content hash"),
            ("delete", "'delete' needs a content hash"),
            ("pair", "'pair' needs a device code"),
            ("unpair", "'unpair' needs a device code"),
        ])
    func namesTheMissingArgument(verb: String, message: String) async throws {
        let commands = try await Self.commands().commands

        let error = await #expect(throws: ProbeError.self) {
            _ = try await commands.handle(verb, arguments: [], rest: verb)
        }

        #expect(error?.description == message)
    }

    @Test("Only a dump shows concealed rows, and it marks them")
    func dumpMarksConcealedRows() async throws {
        typealias Contract = HistoryStoringContractTests
        let (commands, store) = try await Self.commands()
        #expect(try await commands.handle("list", arguments: [], rest: "list") == "syncable: nothing held")
        try await store.add(Contract.meta("hunter2", bytes: Data(), isConcealed: true), payloads: [:])

        #expect(try await commands.handle("list", arguments: [], rest: "list") == "syncable: nothing held")
        let dump = try await commands.handle("dump", arguments: [], rest: "dump")

        #expect(dump.hasPrefix("everything: 1 item(s)\n  "))
        #expect(dump.contains("CONCEALED"))
    }
}
