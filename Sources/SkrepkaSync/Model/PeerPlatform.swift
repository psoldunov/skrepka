import Foundation

/// The operating system on the far end of a pairing.
///
/// Carried in the discovery record's `plat=` key and in `hello`, where it is
/// load-bearing rather than decorative: it is what decides the live-push
/// default.
public enum PeerPlatform: String, Sendable, Hashable, Codable, CaseIterable {
    case macos
    case linux
    /// A platform this build has never heard of. Reached by decoding a `plat=`
    /// value a newer peer invented, which is a thing to tolerate rather than a
    /// thing to reject.
    case unknown

    /// Maps a wire value, tolerating one this build does not recognise.
    ///
    /// Forward compatibility is the point: a peer advertising a platform added
    /// after this build shipped is still a peer worth talking to, it just does
    /// not get live push by default.
    public init(wireValue: String) {
        self = PeerPlatform(rawValue: wireValue) ?? .unknown
    }

}
