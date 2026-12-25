import Foundation
import SkrepkaIPC

/// How `skrepka` was invoked.
///
/// Hand-parsed rather than through `ArgumentParser`, for the reason
/// `ProbeOptions` is: the CLI has to build on Linux out of what `SkrepkaIPC`
/// already pulls in, and a package dependency resolved on every build of the
/// macOS app so that a Linux binary can have `--help` is a poor trade.
///
/// A flag is accepted only by the commands it means something to — `--limit`
/// belongs to `list` and nowhere else — because a flag quietly ignored is a
/// command that looks obeyed and was not.
public struct CLIOptions: Sendable, Hashable {
    public enum Command: Sendable, Hashable {
        /// `limit` of 0 is every entry, matching the bus member.
        case list(limit: UInt32)
        case copy(ClipSelector, plain: Bool)
        case pin(ClipSelector)
        case unpin(ClipSelector)
        case delete(ClipSelector)
        case clear(keepingPinned: Bool)
        case pair(peer: String?, seconds: UInt32)
        case peers
        case doctor
        case sync
        case unpair(fingerprint: String)
        /// `config`: print the settings. `configure`: `config set`.
        case config
        case configure(SettingsPatch)
        case help
        case version
    }

    public let command: Command

    /// Whether to print the daemon's document verbatim rather than a rendering
    /// of it. Only ever true for a command that offers it.
    public let isJSON: Bool

    public init(command: Command, isJSON: Bool = false) {
        self.command = command
        self.isJSON = isJSON
    }

    /// How long `skrepka pair` leaves this device accepting dials when no peer
    /// was named. Long enough to walk to the other machine, short enough that a
    /// window nobody closed is not open all afternoon.
    public static let defaultPairingSeconds: UInt32 = 120

    public static let usage = """
        skrepka — the clipboard history and its peers, from the command line.

        USAGE
          skrepka list   [--limit N] [--json]   history, newest first, pinned first
          skrepka copy   [--plain] <n|hash>     put one entry back on the clipboard
          skrepka pin    <n|hash>               pin one history entry
          skrepka unpin  <n|hash>               unpin one history entry
          skrepka delete <n|hash>               remove one history entry
          skrepka clear  [--all]                remove unpinned entries, or every entry
          skrepka pair   [--peer FINGERPRINT] [--timeout SECONDS]
                                                pair with another device
          skrepka peers  [--json]               paired and sighted devices
          skrepka doctor [--json]               what is working on this machine
          skrepka sync                          exchange indexes with every peer now
          skrepka unpair <fingerprint>          forget a paired device
          skrepka config [--json]               retention, sync, paste and what history holds
          skrepka config set <key> <value>      change one setting:
                                                  retention.items  N | unlimited
                                                  retention.days   N | unlimited
                                                  sync.enabled     on | off
                                                  sync.file-limit  N (MB, up to 32) | off
                                                  paste.automatic  on | off
          skrepka version | --version           the installed version
          skrepka help                          this text

        NOTES
          `copy 3` names the third line of the last `list`; `copy a1b2c3` names an
          entry by content hash, or by any prefix long enough to be unambiguous.

          `pair` without --peer opens this device to pairing for --timeout seconds
          (default \(defaultPairingSeconds)) and waits for another device to dial in. Either way both
          screens must show the same words before you answer yes.

          --json prints the daemon's own document, unchanged, for scripts.

        EXIT
          0 done   1 the daemon reported a failure   2 the command line was wrong
        """

    /// Parses `CommandLine.arguments`, minus the executable name.
    public static func parse(_ arguments: [String]) throws -> CLIOptions {
        guard let name = arguments.first else { throw CLIError.missingCommand }
        if ["help", "--help", "-h"].contains(name) {
            return CLIOptions(command: .help)
        }
        if ["version", "--version"].contains(name) {
            if arguments.count > 1 {
                throw CLIError.unexpectedArgument(arguments[1], command: name)
            }
            return CLIOptions(command: .version)
        }
        let verb = try Verb(name)
        let flags = try Flags(parsing: Array(arguments.dropFirst()), for: verb)
        return CLIOptions(command: try flags.command(for: verb), isJSON: flags.isJSON)
    }
}

// MARK: - The verb

extension CLIOptions {
    /// The first word, before any flag has been looked at.
    ///
    /// Separate from ``CLIOptions/Command`` because the flags are parsed
    /// against it: which options are legal depends on the verb, and the verb is
    /// known before its arguments are.
    enum Verb: String, Sendable, Hashable {
        case list, copy, pin, unpin, delete, clear, pair, peers, doctor, sync, unpair, config

        init(_ name: String) throws {
            guard let verb = Verb(rawValue: name) else { throw CLIError.unknownCommand(name) }
            self = verb
        }

        var acceptsJSON: Bool {
            switch self {
            case .list, .peers, .doctor, .config: true
            case .copy, .pin, .unpin, .delete, .clear, .pair, .sync, .unpair: false
            }
        }
    }
}
