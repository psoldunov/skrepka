import Foundation

/// What a responder actually published, which is not always what was asked for.
///
/// DNS-SD renames an instance whose name is already taken — two Macs both
/// called "MacBook Pro" become "MacBook Pro" and "MacBook Pro (2)". Skrepka
/// lets that happen rather than passing `kDNSServiceFlagsNoAutoRename`, because
/// the instance name is a label and the identity is `id=` in the TXT record: a
/// collision that renames costs a cosmetic difference, and a collision that
/// fails registration costs the whole device. The consequence is that the
/// granted name has to be read back rather than assumed, which is what this
/// type is for.
public struct ServiceRegistration: Sendable, Hashable {
    /// The instance name the responder granted.
    public let name: String

    /// A registration under the granted name.
    ///
    /// - Parameter name: The instance name the responder granted.
    public init(name: String) {
        self.name = name
    }
}
