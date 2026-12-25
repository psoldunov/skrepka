import Foundation
import SkrepkaIPC

// MARK: - The flags

extension CLIOptions {
    /// Everything after the verb, in the shape the verb will read it.
    struct Flags {
        var isJSON = false
        var limit: UInt32 = 0
        var peer: String?
        var seconds = CLIOptions.defaultPairingSeconds
        var plain = false
        var keepPinned = true
        var positionals: [String] = []

        /// Parses `arguments` using the flags permitted by `verb`.
        init(parsing arguments: [String], for verb: Verb) throws {
            var rest = arguments[...]
            while let token = rest.first {
                rest = rest.dropFirst()
                if token.hasPrefix("-"), !(verb == .config && Int(token) != nil) {
                    try apply(token, for: verb, from: &rest)
                } else {
                    positionals.append(token)
                }
            }
        }

        /// Applies `flag` for `verb`, consuming its value from `rest` when needed.
        private mutating func apply(
            _ flag: String,
            for verb: Verb,
            from rest: inout ArraySlice<String>
        ) throws {
            switch flag {
            case "--json" where verb.acceptsJSON: isJSON = true
            case "--limit" where verb == .list: limit = try Self.number(&rest, for: flag)
            case "--peer" where verb == .pair: peer = try Self.value(&rest, for: flag)
            case "--timeout" where verb == .pair: seconds = try Self.number(&rest, for: flag)
            case "--plain" where verb == .copy: plain = true
            case "--all" where verb == .clear: keepPinned = false
            default: throw CLIError.unknownFlag(flag, command: verb.rawValue)
            }
        }

        /// Consumes the value in `rest` for `flag`, throwing when absent.
        private static func value(
            _ rest: inout ArraySlice<String>,
            for flag: String
        ) throws -> String {
            guard let value = rest.first, !value.hasPrefix("-") else {
                throw CLIError.missingValue(flag: flag)
            }
            rest = rest.dropFirst()
            return value
        }

        /// Consumes an unsigned number from `rest` for `flag`, throwing when invalid.
        private static func number(
            _ rest: inout ArraySlice<String>,
            for flag: String
        ) throws -> UInt32 {
            let text = try value(&rest, for: flag)
            guard let number = UInt32(text) else {
                throw CLIError.invalidValue(text, flag: flag)
            }
            return number
        }

        /// Returns the parsed command for `verb`, throwing on invalid arguments.
        func command(for verb: Verb) throws -> Command {
            switch verb {
            case .list:
                try none(verb)
                return .list(limit: limit)
            case .peers:
                try none(verb)
                return .peers
            case .doctor:
                try none(verb)
                return .doctor
            case .sync:
                try none(verb)
                return .sync
            case .copy, .pin, .unpin, .delete, .clear: return try historyAction(verb)
            case .unpair: return .unpair(fingerprint: try fingerprint(verb))
            case .config: return try ConfigArguments.command(positionals: positionals, isJSON: isJSON)
            case .pair:
                try none(verb)
                return .pair(peer: try namedPeer(), seconds: seconds)
            }
        }

        /// Builds the five verbs that mutate history, after the parser has
        /// already restricted their flags to the ones their action understands.
        private func historyAction(_ verb: Verb) throws -> Command {
            switch verb {
            case .copy: return .copy(try selector(verb), plain: plain)
            case .pin: return .pin(try selector(verb))
            case .unpin: return .unpin(try selector(verb))
            case .delete: return .delete(try selector(verb))
            case .clear:
                try none(verb)
                return .clear(keepingPinned: keepPinned)
            case .list, .pair, .peers, .doctor, .sync, .unpair, .config:
                throw CLIError.unknownCommand(verb.rawValue)
            }
        }

        /// The fingerprint `unpair` was given, refused when it is blank.
        ///
        /// Blank is not the same as absent: `skrepka unpair ""` supplies an
        /// argument, and a fingerprint is matched by prefix — so an empty one
        /// selects whichever peer comes first rather than none, and forgets a
        /// device nobody named. The daemon refuses it too, and is the authority
        /// on it; this layer exists so the message names the argument and the
        /// exit code says "you typed it wrong" rather than "the daemon reported
        /// a failure".
        private func fingerprint(_ verb: Verb) throws -> String {
            let text = try one(verb, named: "a fingerprint")
            guard !Self.isBlank(text) else {
                throw CLIError.invalidArgument(
                    text,
                    command: verb.rawValue,
                    reason: "a fingerprint has to name one device, and an empty one names any"
                )
            }
            return text
        }

        /// `--peer`, refused when it is blank, for the reason
        /// ``fingerprint(_:)`` is: `--peer ""` would dial whichever peer this
        /// device happens to have sighted.
        private func namedPeer() throws -> String? {
            guard let peer else { return nil }
            guard !Self.isBlank(peer) else { throw CLIError.invalidValue(peer, flag: "--peer") }
            return peer
        }

        /// Empty, or nothing but whitespace. Checked rather than trimmed: a
        /// selector quietly rewritten is one the user cannot see was changed.
        private static func isBlank(_ text: String) -> Bool {
            text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        /// `copy 0` and `copy ""` are usage errors rather than hash prefixes:
        /// the list this names is one-based, and a zero read as a prefix
        /// matches every hash that starts with one.
        private func selector(_ verb: Verb) throws -> ClipSelector {
            let text = try one(verb, named: "an entry, as `3` or a hash")
            guard let selector = ClipSelector(validating: text) else {
                throw CLIError.invalidArgument(
                    text,
                    command: verb.rawValue,
                    reason: "entries are numbered from 1, and a hash needs at least one character"
                )
            }
            return selector
        }

        /// Rejects any positional argument to `verb`.
        private func none(_ verb: Verb) throws {
            if let extra = positionals.first {
                throw CLIError.unexpectedArgument(extra, command: verb.rawValue)
            }
        }

        /// Returns the one positional argument `expected` by `verb`, or throws.
        private func one(_ verb: Verb, named expected: String) throws -> String {
            guard let value = positionals.first else {
                throw CLIError.missingArgument(command: verb.rawValue, expected: expected)
            }
            if positionals.count > 1 {
                throw CLIError.unexpectedArgument(positionals[1], command: verb.rawValue)
            }
            return value
        }
    }
}
