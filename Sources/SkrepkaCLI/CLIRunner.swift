import Foundation
import SkrepkaIPC

/// `skrepka`, from arguments to exit code.
///
/// Everything the executable target does, so that the entry point is three
/// lines and the whole command can be reached from a test — an executable
/// target cannot be imported, and the parsing and the rendering are exactly
/// what is worth asserting on.
///
/// Exit codes, and they are a contract the Phase 8 packaging tests script
/// against: `0` it happened, `1` the daemon reported it did not, `2` the
/// command line was wrong.
public enum CLIRunner {
    /// Runs `arguments` and returns the CLI exit code.
    public static func run(_ arguments: [String]) async -> Int32 {
        let options: CLIOptions
        do {
            options = try CLIOptions.parse(arguments)
        } catch let error as CLIError {
            CLIConsole.fail(error.description)
            CLIConsole.advise(CLIOptions.usage)
            return 2
        } catch {
            CLIConsole.fail("the command line could not be read")
            CLIConsole.advise(CLIOptions.usage)
            return 2
        }

        if case .help = options.command {
            CLIConsole.say(CLIOptions.usage)
            return 0
        }
        if case .version = options.command {
            CLIConsole.say("skrepka \(DaemonVersion.current)")
            return 0
        }
        return await connect(options)
    }

    /// One command, one connection, exit — which is the shape
    /// ``SkrepkaBus/withDaemon(_:)`` offers and the right one for a CLI.
    private static func connect(_ options: CLIOptions) async -> Int32 {
        do {
            return try await SkrepkaBus.withDaemon { proxy in
                try await perform(options, with: proxy)
            }
        } catch let error as IPCError {
            CLIConsole.fail(daemonMessage(error))
            if let remedy = error.remedy { CLIConsole.advise(remedy) }
            return 1
        } catch let error as SkrepkaDocumentCoding.Failure {
            CLIConsole.fail(error.description)
            return 1
        } catch {
            CLIConsole.fail(String(describing: error))
            return 1
        }
    }

    /// Written for a person rather than dumped: "the daemon is not running" is
    /// the common case and reads nothing like the bus error it arrives as.
    private static func daemonMessage(_ error: IPCError) -> String {
        error.isDaemonNotRunning ? "the Skrepka daemon is not running" : error.description
    }

    /// Executes `options` against the daemon.
    ///
    /// - Parameters:
    ///   - options: The parsed command line. `help` and `version` are answered
    ///     by ``run`` before a connection is made.
    ///   - proxy: The daemon to ask.
    /// - Returns: The command's exit code.
    /// - Throws: What the daemon call throws.
    private static func perform(_ options: CLIOptions, with proxy: DaemonProxy) async throws -> Int32 {
        switch options.command {
        case .help, .version:
            return 0
        case .list(let limit):
            return try await list(limit: limit, isJSON: options.isJSON, proxy: proxy)
        case .peers:
            let document = try await proxy.peers()
            CLIConsole.say(try render(document, isJSON: options.isJSON, text: { PeersReport.text($0) }))
            return 0
        case .doctor:
            return try await doctor(isJSON: options.isJSON, proxy: proxy)
        case .copy, .pin, .unpin, .delete, .clear:
            return try await historyAction(options.command, proxy: proxy)
        case .sync, .unpair:
            return try await peerAction(options.command, proxy: proxy)
        case .pair(let peer, let seconds):
            return try await PairingSession(proxy: proxy).run(peer: peer, seconds: seconds)
        case .config, .configure:
            return try await config(options, proxy: proxy)
        }
    }

    private static func peerAction(_ command: CLIOptions.Command, proxy: DaemonProxy) async throws -> Int32 {
        if case .unpair(let fingerprint) = command {
            let result = try await proxy.unpair(fingerprint: fingerprint)
            return CLIOutcome.report(result, whenSilent: "Forgotten.")
        }
        return CLIOutcome.report(try await proxy.syncNow(), whenSilent: "Synced.")
    }

    /// `config` prints the settings; `config set` changes one.
    private static func config(_ options: CLIOptions, proxy: DaemonProxy) async throws -> Int32 {
        if case .configure(let patch) = options.command {
            return CLIOutcome.report(try await proxy.setSettings(patch), whenSilent: "Saved.")
        }
        let document = try await proxy.settings()
        CLIConsole.say(try render(document, isJSON: options.isJSON, text: { SettingsReport.text($0) }))
        return 0
    }

    /// Applies a history `command` through `proxy` and returns its exit code.
    private static func historyAction(
        _ command: CLIOptions.Command,
        proxy: DaemonProxy
    ) async throws -> Int32 {
        switch command {
        case .copy(let selector, let plain):
            let result =
                plain
                ? try await proxy.copy(selector, style: .plain)
                : try await proxy.copy(selector)
            return CLIOutcome.report(result, whenSilent: "Copied.")
        case .pin(let selector):
            return CLIOutcome.report(try await proxy.setPinned(selector, true), whenSilent: "Pinned.")
        case .unpin(let selector):
            return CLIOutcome.report(try await proxy.setPinned(selector, false), whenSilent: "Unpinned.")
        case .delete(let selector):
            return CLIOutcome.report(try await proxy.delete(selector), whenSilent: "Deleted.")
        case .clear(let keepingPinned):
            return CLIOutcome.report(
                try await proxy.clear(keepingPinned: keepingPinned), whenSilent: "Cleared.")
        case .list, .pair, .peers, .doctor, .sync, .unpair, .config, .configure, .help, .version:
            return 2
        }
    }

    private static func list(limit: UInt32, isJSON: Bool, proxy: DaemonProxy) async throws -> Int32 {
        let document = try await proxy.history(limit: limit)
        CLIConsole.say(try render(document, isJSON: isJSON, text: { HistoryReport.text($0) }))
        return 0
    }

    /// A machine with something wrong with it exits nonzero.
    ///
    /// `doctor` is the one read-only command whose answer is a verdict rather
    /// than data, and a check that always succeeds is one nothing can be
    /// scripted against — the Phase 8 packaging tests want to run it and branch.
    /// The daemon decides what counts as a problem; this only reports its list.
    private static func doctor(isJSON: Bool, proxy: DaemonProxy) async throws -> Int32 {
        let document = try await proxy.diagnostics()
        CLIConsole.say(try render(document, isJSON: isJSON, text: { DoctorReport.text($0) }))
        return document.problems.isEmpty ? 0 : 1
    }

    /// `--json` prints the daemon's document unchanged, so a script reads the
    /// same bytes the bus carried rather than a second rendering of them.
    private static func render<Document: SkrepkaDocument>(
        _ document: Document,
        isJSON: Bool,
        text: (Document) -> String
    ) throws -> String {
        isJSON ? try SkrepkaDocumentCoding.encode(document) : text(document)
    }
}
