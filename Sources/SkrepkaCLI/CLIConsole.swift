import Foundation

#if canImport(Glibc)
    import Glibc
#endif

/// Everything the CLI says and everything it reads back.
///
/// Written through `FileHandle` rather than `print`, and that is a portability
/// requirement rather than a preference: flushing `print`'s buffer means
/// touching `stdout`, which on Glibc is a mutable global and is therefore not
/// concurrency-safe under Swift 6. `FileHandle` writes straight through, so a
/// line appears the moment it is produced — which matters most for the pairing
/// prompt, where the question has to be on screen before the answer is typed.
public enum CLIConsole {
    /// Prints `message` as one line on standard output.
    public static func say(_ message: String) {
        write(message + "\n", to: .standardOutput)
    }

    /// Prints `prompt` without a newline so input follows the question.
    public static func ask(_ prompt: String) {
        write(prompt, to: .standardOutput)
    }

    /// Prints `message` as an error on standard error.
    public static func fail(_ message: String) {
        write("error: \(message)\n", to: .standardError)
    }

    /// Prints `message` as advice on standard error.
    public static func advise(_ message: String) {
        write(message + "\n", to: .standardError)
    }

    /// Writes `message` to `handle`, ending quietly when a pipe reader closes.
    private static func write(_ message: String, to handle: FileHandle) {
        do {
            try handle.write(contentsOf: Data(message.utf8))
        } catch {
            let failure = error as NSError
            let cause = failure.userInfo[NSUnderlyingErrorKey] as? NSError ?? failure
            if cause.domain == NSPOSIXErrorDomain && cause.code == Int(EPIPE) {
                if handle == .standardOutput { exit(0) }
                return
            }
            exit(1)
        }
    }

    /// Reads `yes` or `no` from stdin, asking again on anything else.
    ///
    /// Blocking, on purpose. A pairing confirmation is the one moment the CLI
    /// genuinely waits for the person in front of it, and there is nothing else
    /// in flight to keep running while it does.
    ///
    /// End of input — a piped stdin that ran out, a `^D` — is a refusal rather
    /// than a hang. Pairing defaults to no everywhere else for the same reason.
    public static func confirm(_ question: String) -> Bool {
        while true {
            ask("\(question) [yes/no]: ")
            guard
                let answer = readLine(strippingNewline: true)?
                    .trimmingCharacters(in: .whitespaces).lowercased()
            else {
                say("")
                return false
            }
            switch answer {
            case "y", "yes": return true
            case "n", "no": return false
            default: say("Answer yes or no.")
            }
        }
    }
}
