import Foundation
import SkrepkaCore
import SkrepkaTestSupport
import Testing

@testable import SkrepkaDaemon
@testable import SkrepkaSync

/// The device identity file.
///
/// Two properties, and both are the kind that pass by accident and fail
/// silently: the file has to be created `0600` rather than tightened into it
/// afterwards, and the identity has to be the same one on every later read.
@Suite("File-backed trust store", .temporaryFolders)
struct FileTrustStoreTests {
    /// An empty directory inside the running test's folder.
    ///
    /// - Returns: The directory.
    /// - Throws: The error that kept it from being created.
    static func temporaryDirectory() throws -> URL {
        let url = TemporaryFolders.path("trust")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The file's permission bits, through Foundation rather than `stat`.
    ///
    /// `stat()` is the obvious spelling and does not survive Swift 6's
    /// MemberImportVisibility on Linux: the `stat` *struct* is re-exported by
    /// several modules, the compiler names whichever one it wants today, and
    /// naming that module gets a different demand tomorrow — it asked for
    /// `CoreFoundation`, then for `CDispatch`, on the same file. Foundation
    /// declares `.posixPermissions` itself, so there is no re-export to chase.
    static func mode(of url: URL) -> Int? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard let bits = (attributes?[.posixPermissions] as? NSNumber)?.intValue else { return nil }
        return bits & 0o777
    }

    /// **At creation, not after.**
    ///
    /// The window between creating a world-readable file and `chmod`-ing it is
    /// small and real, and a private key is exactly the thing not to leave in
    /// it — which is why the write goes through `open(2)` with a mode rather
    /// than `Data.write(to:)`. This asserts the outcome; nothing here can prove
    /// the absence of the window, but a mode of 0600 on a file written any
    /// other way would need the umask to be doing it, which is not something to
    /// rely on.
    @Test("the key file is created 0600")
    func keyFileIsCreated0600() async throws {
        let directory = try Self.temporaryDirectory()
        let url = directory.appending(path: "nested/device.key", directoryHint: .notDirectory)

        let store = try SQLiteHistoryStore(location: nil)
        let trust = FileTrustStore(url: url, peers: store)
        _ = try await trust.localIdentity()

        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(Self.mode(of: url) == 0o600)
        // The directory it made on the way is owner-only too. Debian's default
        // DIR_MODE=0755 on /home would otherwise leave it listable by every
        // other account on the machine.
        #expect(Self.mode(of: url.deletingLastPathComponent()) == 0o700)
    }

    @Test("the identity is stable across reads and across instances")
    func identityIsStable() async throws {
        let directory = try Self.temporaryDirectory()
        let url = directory.appending(path: "device.key", directoryHint: .notDirectory)
        let store = try SQLiteHistoryStore(location: nil)

        let first = try await FileTrustStore(url: url, peers: store).localIdentity()
        let second = try await FileTrustStore(url: url, peers: store).localIdentity()
        // Regenerating changes `SyncDeviceID`, which is the hash of the
        // certificate's DER — so a new identity un-pairs the device from every
        // peer that pinned the old one.
        #expect(first.deviceID == second.deviceID)
        #expect(first.certificateDER == second.certificateDER)
    }

    /// The names in this file are the ones every release has written. A build
    /// that read other names would refuse the key a machine already has.
    @Test("a key file from an earlier release is read, and a new one has the same shape")
    func keepsTheStoredShape() async throws {
        let directory = try Self.temporaryDirectory()
        let store = try SQLiteHistoryStore(location: nil)
        let identity = try DeviceCertificate.generate()
        let held = directory.appending(path: "held.key", directoryHint: .notDirectory)
        let pem = identity.privateKeyPEM.replacingOccurrences(of: "\n", with: "\\n")
        try Data(
            """
            {"certificateDER":"\(identity.certificateDER.base64EncodedString())","privateKeyPEM":"\(pem)"}
            """.utf8
        ).write(to: held)

        #expect(try await FileTrustStore(url: held, peers: store).localIdentity() == identity)

        let written = directory.appending(path: "written.key", directoryHint: .notDirectory)
        let generated = try await FileTrustStore(url: written, peers: store).localIdentity()
        let fields = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: written))
        #expect(
            fields == [
                "certificateDER": generated.certificateDER.base64EncodedString(),
                "privateKeyPEM": generated.privateKeyPEM,
            ])
    }

    /// **Never regenerates on a read failure.**
    ///
    /// A conformance that regenerated here would turn a transient read error —
    /// a disk hiccup, a half-written file, a truncated restore — into a silent
    /// re-pair of every peer. Reported instead, so the daemon refuses to start
    /// and the user can move the file aside deliberately.
    @Test("an unreadable key is reported, never replaced")
    func refusesToReplaceAnUnreadableKey() async throws {
        let directory = try Self.temporaryDirectory()
        let url = directory.appending(path: "device.key", directoryHint: .notDirectory)
        try Data("not a device identity".utf8).write(to: url)
        let before = try Data(contentsOf: url)

        let trust = FileTrustStore(url: url, peers: try SQLiteHistoryStore(location: nil))
        await #expect(throws: FileTrustStore.IdentityError.self) {
            _ = try await trust.localIdentity()
        }
        // The bytes are untouched, which is the whole point: whatever was there
        // may be recoverable, and this build must not be what destroyed it.
        #expect(try Data(contentsOf: url) == before)
    }

    @Test("the peer half is the store's, not a second copy")
    func delegatesPeersToTheStore() async throws {
        let directory = try Self.temporaryDirectory()
        let store = try SQLiteHistoryStore(location: nil)
        let trust = FileTrustStore(
            url: directory.appending(path: "device.key", directoryHint: .notDirectory),
            peers: store
        )
        let identity = try await trust.localIdentity()
        let peer = PairedPeer(
            certificateDER: identity.certificateDER,
            deviceName: "peer",
            platform: .macos,
            pairedAt: Date()
        )
        try await trust.savePairedPeer(peer)

        // Written through the trust store, readable from the store itself —
        // one table, two views of it.
        #expect(try await store.pairedPeers().count == 1)
        #expect(try await trust.pairedPeer(peer.deviceID)?.deviceName == "peer")

        try await trust.recordProtocolVersion(.v1, for: peer.deviceID)
        try await trust.setLivePushChoice(.on, for: peer.deviceID)
        try await trust.refreshPeerIdentity(
            PeerIdentity(
                deviceID: peer.deviceID,
                deviceName: "renamed",
                platform: .linux,
                protocolVersion: .v1,
                capabilities: []
            ))
        #expect(try await store.highestProtocolVersion(for: peer.deviceID) == .v1)
        #expect(try await trust.highestProtocolVersion(for: peer.deviceID) == .v1)
        #expect(try await store.livePushChoice(for: peer.deviceID) == .on)
        #expect(try await trust.livePushChoice(for: peer.deviceID) == .on)
        #expect(try await store.pairedPeer(peer.deviceID)?.platform == .linux)
        #expect(try await trust.pairedPeers().map(\.deviceName) == ["renamed"])

        try await trust.forgetPairedPeer(peer.deviceID)
        #expect(try await store.pairedPeers().isEmpty)
    }
}
