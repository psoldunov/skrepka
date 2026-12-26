import Foundation

/// A device's identity as a ``TrustStore`` writes it, encoded as JSON.
///
/// One value rather than two so the certificate and the key that signs for it
/// can never be half-written: a certificate whose key is missing is an identity
/// that cannot complete a handshake and cannot be told from one that was never
/// created.
///
/// **The property names are the stored format.** Every installation holds a
/// device key under them, and a build that read other names would refuse that
/// key and leave the device unpaired from every peer.
public struct StoredIdentity: Codable, Sendable {
    let certificateDER: Data
    let privateKeyPEM: String

    /// - Parameter certificate: The identity to store.
    public init(_ certificate: DeviceCertificate) {
        certificateDER = certificate.certificateDER
        privateKeyPEM = certificate.privateKeyPEM
    }

    /// The identity these bytes hold.
    ///
    /// - Returns: The certificate and its key.
    /// - Throws: ``DeviceCertificateError`` when either cannot be read, or the
    ///   key does not match the certificate.
    public func certificate() throws -> DeviceCertificate {
        try DeviceCertificate(certificateDER: certificateDER, privateKeyPEM: privateKeyPEM)
    }
}
