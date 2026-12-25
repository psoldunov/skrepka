import Foundation
import SkrepkaCLI

#if canImport(Glibc)
    import Glibc
#endif

/// The CLI's entry point, and nothing else.
///
/// Everything it does is in `SkrepkaCLI`, because a test target cannot import
/// an executable one and the argument parsing and the report rendering are
/// exactly what is worth asserting on.
signal(SIGPIPE, SIG_IGN)
exit(await CLIRunner.run(Array(CommandLine.arguments.dropFirst())))
