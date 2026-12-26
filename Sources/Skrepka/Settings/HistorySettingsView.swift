import SkrepkaCore
import SkrepkaRules
import SwiftUI

/// Retention limits, a summary of what is stored, and the clear button.
struct HistorySettingsView: View {
    let coordinator: AppCoordinator

    @State private var isConfirmingClear = false

    private var preferences: Preferences { coordinator.preferences }

    var body: some View {
        HistorySummary(items: coordinator.store.items)

        SettingsCard(
            title: "Retention",
            footer: "Pinned entries are never discarded, whatever these say."
        ) {
            SettingsRow(title: "Keep at most", symbol: "tray.full") {
                Picker(
                    "",
                    selection: Binding(
                        get: { preferences.maximumItems },
                        set: {
                            preferences.maximumItems = $0
                            coordinator.preferencesChanged()
                        }
                    )
                ) {
                    ForEach(SettingLimit.items.choices(including: preferences.maximumItems), id: \.self) {
                        Text(SettingLimit.items.label(for: $0)).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }

            SettingsRowSeparator()

            SettingsRow(title: "Discard after", symbol: "calendar") {
                Picker(
                    "",
                    selection: Binding(
                        get: { preferences.maximumAgeDays },
                        set: {
                            preferences.maximumAgeDays = $0
                            coordinator.preferencesChanged()
                        }
                    )
                ) {
                    ForEach(SettingLimit.ageDays.choices(including: preferences.maximumAgeDays), id: \.self) {
                        Text(SettingLimit.ageDays.label(for: $0)).tag($0)
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
        }

        SettingsCard(
            title: "Stored data",
            footer: "Skrepka stores history in Application Support and never sends it anywhere."
        ) {
            SettingsRow(
                title: "Clear history",
                subtitle: "Remove stored entries from this Mac.",
                symbol: "trash"
            ) {
                Button("Clear…", role: .destructive) { isConfirmingClear = true }
                    .buttonStyle(.bordered)
            }
        }
        .confirmationDialog(
            "Clear clipboard history?",
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button("Clear, keeping pinned", role: .destructive) {
                Task { await coordinator.clearHistory(keepingPinned: true) }
            }
            Button("Clear everything", role: .destructive) {
                Task { await coordinator.clearHistory(keepingPinned: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This cannot be undone.")
        }
    }
}

/// Three glass tiles: what is actually in the store right now.
private struct HistorySummary: View {
    let items: [ClipSummary]

    var body: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 10) {
                MetricTile(value: items.count, label: "Entries")
                MetricTile(value: items.count { $0.isPinned }, label: "Pinned")
                MetricTile(value: items.count(where: \.isPicture), label: "Images")
            }
        }
    }
}

/// Just the number and what it counts.
///
/// An icon per tile was tried and read as clutter — the caption already says
/// what the number is.
private struct MetricTile: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value.formatted())
                .font(.system(size: 25, weight: .medium, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .glassSurface()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(value) \(label)")
    }
}
