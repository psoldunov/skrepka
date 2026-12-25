import SkrepkaRules
import SkrepkaSync
import SwiftUI

/// One device in the Sync pane: what it is, what it is doing, and the two
/// decisions the user can take about it.
struct PeerRowView: View {
    let peer: SyncPeer
    let pair: () -> Void
    let unpair: () -> Void
    let setLivePush: (LivePushChoice) -> Void

    @State private var isConfirmingUnpair = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsRow(title: peer.name, subtitle: status.sentence, symbol: symbol) {
                trailing
            }
            if peer.paired != nil {
                SettingsRowSeparator()
                livePushRow
            }
        }
    }

    // MARK: - The device itself

    private var symbol: String {
        switch peer.platform {
        case .macos: "macbook"
        case .linux: "pc"
        case .unknown: "desktopcomputer"
        }
    }

    private var status: PeerStatus {
        guard peer.paired != nil else {
            return PeerStatus(
                strangerWithFingerprint: peer.id.fingerprint, isAcceptingPairing: isAcceptingPairing)
        }
        return PeerStatus(
            fingerprint: peer.id.fingerprint,
            link: peer.activity.linkStatus,
            isSighted: peer.sighting != nil,
            lastSyncedAt: peer.activity.lastSyncedAt,
            now: Date()
        )
    }

    @ViewBuilder
    private var trailing: some View {
        if peer.paired != nil {
            HStack(spacing: 10) {
                StatusIndicator(state: status.indicator)
                Button("Unpair") { isConfirmingUnpair = true }
                    .font(SettingsMetrics.controlFont)
                    .buttonStyle(.borderless)
            }
            .confirmationDialog(
                "Forget \(peer.name)?",
                isPresented: $isConfirmingUnpair,
                titleVisibility: .visible
            ) {
                Button("Unpair", role: .destructive, action: unpair)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    """
                    Skrepka will stop trusting this device and will forget its \
                    certificate. Nothing already synced is deleted.
                    """
                )
            }
        } else {
            Button("Pair…", action: pair)
                .font(SettingsMetrics.controlFont)
                .buttonStyle(.bordered)
                .disabled(!isAcceptingPairing)
        }
    }

    private var isAcceptingPairing: Bool {
        peer.sighting?.advertisement.isAcceptingPairing == true
    }

    // MARK: - Live push

    private var livePushRow: some View {
        SettingsRow(
            title: "Live clipboard",
            subtitle: peer.livePush.reason.explanation(
                isOn: peer.livePush.isOn, isChosen: peer.livePush.isOverridden),
            symbol: "arrow.left.arrow.right"
        ) {
            Toggle(
                "",
                isOn: Binding(
                    get: { peer.livePush.isOn },
                    set: { setLivePush($0 ? .on : .off) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityLabel("Live clipboard with \(peer.name)")
        }
    }
}

extension PeerStatus {
    fileprivate var indicator: StatusIndicator.State {
        switch level {
        case .good: .good
        case .neutral: .neutral
        case .warning: .warning
        }
    }
}
