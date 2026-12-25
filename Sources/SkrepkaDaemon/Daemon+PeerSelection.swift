import Foundation
import SkrepkaIPC
import SkrepkaSync

/// Turning the short string a user types into exactly one device — or into
/// nothing — and the two members that act on a paired one.
extension Daemon {
    /// Forgets a paired device.
    public func unpair(fingerprint: String) async -> ActionDocument {
        await onPairedPeer(matching: fingerprint) { peer in
            do {
                try await session.unpair(peer.id)
            } catch {
                return .refused("could not forget it: \(error)")
            }
            return .succeeded("forgot \(PeerLabels.name(of: peer))", subject: peer.id.fingerprint)
        }
    }

    /// Records whether what is copied here goes straight to one paired device.
    /// Takes effect on the next copy.
    public func setLivePush(device selector: String, choice: LivePushChoice) async -> ActionDocument {
        await onPairedPeer(matching: selector) { peer in
            do {
                let isOn = try await session.setLivePush(choice, for: peer.id).isOn
                return .succeeded(
                    "live clipboard is \(isOn ? "on" : "off") for \(PeerLabels.name(of: peer))",
                    subject: peer.id.fingerprint)
            } catch {
                return .refused("could not save that: \(error)")
            }
        }
    }

    /// Runs `act` on the one paired device a selector names, or answers why
    /// there is not exactly one.
    private func onPairedPeer(
        matching selector: String,
        _ act: (SyncPeer) async -> ActionDocument
    ) async -> ActionDocument {
        guard Self.selector(selector) != nil else { return .refused(Self.blankSelectorDetail) }
        let state = await session.state
        for case .roster(let error) in state.problems {
            return .refused("could not read the paired devices: \(error)")
        }
        let matches = Self.peers(matching: selector, in: state.peers.filter { $0.paired != nil })
        guard let peer = matches.first else {
            return .refused("no paired device matches \"\(selector)\"")
        }
        guard matches.count == 1 else {
            return .refused("\"\(selector)\" matches more than one paired device")
        }
        return await act(peer)
    }

    /// The one device in sight a selector names, or nil: pairing with whichever
    /// of two a short prefix happened to hit is the mistake the whole handshake
    /// exists to rule out.
    static func sighted(matching selector: String, in peers: [SyncPeer]) -> SyncPeer? {
        let matches = Self.peers(matching: selector, in: peers.filter { $0.sighting != nil })
        return matches.count == 1 ? matches.first : nil
    }

    /// Every peer whose device ID starts with `selector`, or whose fingerprint
    /// it is.
    private static func peers(matching selector: String, in peers: [SyncPeer]) -> [SyncPeer] {
        guard let wanted = Self.selector(selector) else { return [] }
        return peers.filter {
            $0.id.hex.hasPrefix(wanted) || $0.id.fingerprint.lowercased() == wanted
        }
    }

    /// The lowercased selector, or nil when there is nothing to select with.
    ///
    /// **Blank is not a wildcard**, though `hasPrefix("")` is true of every
    /// string. Refused here rather than only in the CLI, because any client on
    /// the session bus can call these members.
    static func selector(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed.lowercased()
    }

    static let blankSelectorDetail = """
        name a device to act on. An empty fingerprint would match every one of \
        them. Run `skrepka peers` to see the fingerprints.
        """
}
