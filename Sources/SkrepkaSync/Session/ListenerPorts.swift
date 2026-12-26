import Foundation
import NIOCore

#if canImport(Glibc)
    import Glibc
#endif

/// The two TCP ports a session listens on, and what happens when one is taken.
///
/// The pairing listener takes the port after the sync one unless told otherwise,
/// so one firewall rule covers both.
public struct ListenerPorts: Sendable, Hashable {
    /// Whatever the kernel hands out, for a device no firewall rule has to name.
    public static let any = ListenerPorts(sync: 0, mayFallBack: true)

    /// The pinned listener's port. `0` asks for any free one.
    public let sync: Int

    /// Whether a port another program already holds may be traded for a free
    /// one. A port the user named may not: it is what their firewall rule says.
    public let mayFallBack: Bool

    /// The pairing listener's port. `0` asks for any free one.
    public var pairing: Int

    public init(sync: Int, mayFallBack: Bool) {
        self.sync = sync
        self.mayFallBack = mayFallBack
        pairing = sync == 0 ? 0 : sync + 1
    }

    /// Binds `port` through `start`, or a free port when that one is taken and
    /// ``mayFallBack`` allows it.
    ///
    /// Only `EADDRINUSE` falls back. Anything else — a permission error, an
    /// address this machine does not have — is not "somebody else got there
    /// first", and a free port would not fix it.
    func bind(
        _ port: Int,
        start: (Int) async throws -> SyncServer
    ) async throws -> SyncServer {
        do {
            return try await start(port)
        } catch let error as IOError where error.errnoCode == EADDRINUSE && mayFallBack && port != 0 {
            return try await start(0)
        }
    }
}
