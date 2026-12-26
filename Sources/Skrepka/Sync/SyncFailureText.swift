import SkrepkaSync

/// What the Mac says when something the user asked of sync did not happen.
/// What still stands is a `DiagnosticsProblem`, and a pairing that failed a
/// ``PairingFailure``.
enum SyncFailureText {
    static func couldNotStart(_ error: any Error) -> String {
        guard error is KeychainTrustStoreError else { return couldNotListen(error) }
        return """
            Skrepka could not read this Mac's identity from your keychain, so \
            sharing is not running. Turn it off and on again to retry.
            """
    }

    /// The same words as the problem the session reports for it, so that
    /// ``SyncModel/notices`` says it once.
    static func couldNotListen(_ error: any Error) -> String {
        SyncNotice(.listener(error)).message
    }

    static func couldNotForget(_: any Error) -> String { "Skrepka could not forget that device." }

    static func couldNotSave(_: any Error) -> String { "Skrepka could not save that setting." }

    static func couldNotAccept(_ error: any Error, from name: String) -> String {
        if case SyncSessionError.proposalGone = error { return withdrawn(by: name) }
        return "Skrepka could not save the pairing with \(name). Pair again."
    }

    static func withdrawn(by name: String) -> String {
        "The pairing with \(name) ended before you answered. Start it again."
    }
}
