import Foundation
import SkrepkaLinuxPlatform

/// What this machine calls itself on the network.
///
/// The Linux answer to macOS's `Host.current().localizedName`, which has no
/// counterpart here — swift-corelibs-foundation ships `Host`, but its
/// `localizedName` is a Darwin-only nicety and `ProcessInfo.hostName` goes
/// through the same `gethostname(2)` this does with less control over the
/// failure.
///
/// Falls back rather than failing. The name is a human label and the identity
/// is the certificate hash in the TXT record, so a machine with no readable
/// hostname should still appear on the network — under a dull name.
public enum DeviceName {
    /// What a machine with no readable hostname is called.
    ///
    /// Matches the shape of the macOS fallback, which is `"Mac"`.
    public static let fallback = "Linux"

    /// This machine's hostname, with any domain part dropped.
    ///
    /// The domain is dropped because a DNS-SD service instance name is one
    /// label of at most 63 octets, and `desktop.example.internal` is both
    /// longer than the label a user recognises and misleading beside a peer
    /// called `MacBook Pro`. `ServiceDescriptor` clamps the length either way.
    ///
    /// `HOSTNAME` is exported by some shells and is not authoritative —
    /// consulted only because a container often has no other answer, and checked
    /// after the syscall rather than before it. A hostname whose bytes are not
    /// UTF-8 counts as none: ``fallback`` is a better answer than a name full of
    /// replacement characters that no peer can type back.
    ///
    /// - Parameter environment: Where `HOSTNAME` is read from.
    /// - Returns: The name, never empty.
    public static func current(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        if let name = XAuthority.hostname() { return shortened(name) }
        if let name = environment["HOSTNAME"], !name.isEmpty { return shortened(name) }
        return fallback
    }

    static func shortened(_ name: String) -> String {
        String(name.split(separator: ".").first ?? Substring(name))
    }
}
