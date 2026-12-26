import Foundation
import SkrepkaIPC
import SkrepkaSync

/// Turning the short string a user types into exactly one device — or into
/// nothing — and the two members that act on a paired one.
extension Daemon {
    /// Forgets a paired device, or the warning that a device may list this one.
    public func unpair(fingerprint: String) async -> ActionDocument {
        await onDevice(matching: fingerprint, among: Self.forgettable) { device in
            do {
                try await session.unpair(device.id)
            } catch {
                return .refused("could not forget it: \(error)")
            }
            return .succeeded("forgot \(device.name)", subject: device.id.fingerprint)
        }
    }

    /// Records whether what is copied here goes straight to one paired device.
    /// Takes effect on the next copy.
    public func setLivePush(device selector: String, choice: LivePushChoice) async -> ActionDocument {
        await onDevice(matching: selector, among: Self.paired) { device in
            do {
                let isOn = try await session.setLivePush(choice, for: device.id).isOn
                return .succeeded(
                    "live clipboard is \(isOn ? "on" : "off") for \(device.name)",
                    subject: device.id.fingerprint)
            } catch {
                return .refused("could not save that: \(error)")
            }
        }
    }

    /// A device as an answer names it.
    private typealias Named = (id: SyncDeviceID, name: String)

    private static func paired(in state: SyncState) -> [Named] {
        state.peers.filter { $0.paired != nil }.map { ($0.id, PeerLabels.name(of: $0)) }
    }

    /// The paired devices, and those a
    /// ``SkrepkaSync/SyncProblem/oneSidedPairing(_:name:)`` is about, none of
    /// which is paired here.
    private static func forgettable(in state: SyncState) -> [Named] {
        paired(in: state)
            + state.problems.compactMap { problem in
                guard case .oneSidedPairing(let id, let name) = problem else { return nil }
                return (id, SafeText.oneLine(name, limit: SafeText.nameLimit))
            }
    }

    /// Runs `act` on the one device of `candidates` a selector names, or
    /// answers why there is not exactly one.
    private func onDevice(
        matching selector: String,
        among candidates: (SyncState) -> [Named],
        _ act: (Named) async -> ActionDocument
    ) async -> ActionDocument {
        guard let wanted = Self.selector(selector) else { return .refused(Self.blankSelectorDetail) }
        let state = await session.state
        for case .roster(let error) in state.problems {
            return .refused("could not read the paired devices: \(error)")
        }
        let matches = candidates(state).filter { Self.names(wanted, $0.id) }
        guard let device = matches.first else {
            return .refused("no paired device matches \"\(selector)\"")
        }
        guard matches.count == 1 else {
            return .refused("\"\(selector)\" matches more than one paired device")
        }
        return await act(device)
    }

    /// The one device in sight a selector names, or nil: pairing with whichever
    /// of two a short prefix happened to hit is the mistake the whole handshake
    /// exists to rule out.
    static func sighted(matching selector: String, in peers: [SyncPeer]) -> SyncPeer? {
        guard let wanted = Self.selector(selector) else { return nil }
        let matches = peers.filter { $0.sighting != nil && names(wanted, $0.id) }
        return matches.count == 1 ? matches.first : nil
    }

    /// Whether a device ID starts with `wanted`, a ``selector(_:)``, or has it
    /// as its fingerprint.
    private static func names(_ wanted: String, _ deviceID: SyncDeviceID) -> Bool {
        deviceID.hex.hasPrefix(wanted) || deviceID.fingerprint.lowercased() == wanted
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
