import SkrepkaCore
import SwiftUI

/// One history entry.
///
/// Flat by design: the panel already provides the glass surface, so a row is
/// just content plus a selection fill. That is what makes the list read as one
/// object rather than a stack of pills.
struct ClipRowView: View {
    let item: ClipSummary
    let row: PickerRow
    let index: Int
    let isSelected: Bool
    /// Resolved by the list, so the row draws its pictures in the same pass it
    /// draws everything else. See ``ClipThumbnailView/pictures``.
    let pictures: [NSImage]
    /// How far the row's bytes have got on their way from a peer, or nil —
    /// see `PickerModel.transferFraction(for:)`. While it is set the subtitle
    /// gives way to a progress bar, in the same line.
    let transferFraction: Double?

    var body: some View {
        HStack(spacing: 11) {
            ClipThumbnailView(row: row, pictures: pictures)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.previewText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))

                if let transferFraction {
                    TransferBarView(fraction: transferFraction, isSelected: isSelected)
                } else {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .lineLimit(1)
                        .foregroundStyle(
                            isSelected
                                ? AnyShapeStyle(Color.white.opacity(0.75))
                                : AnyShapeStyle(.secondary)
                        )
                }
            }

            Spacer(minLength: 8)

            if item.isPinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(
                        isSelected
                            ? AnyShapeStyle(Color.white.opacity(0.9))
                            : AnyShapeStyle(.secondary)
                    )
            }
            if index < 9 {
                ShortcutBadge(number: index + 1, isSelected: isSelected)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: PickerMetrics.rowHeight(for: row), alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor : .clear)
        }
        .contentShape(.rect(cornerRadius: 8))
    }

    /// Sizes and ages read as the rest of the Mac does: Finder's decimal units,
    /// in the user's language.
    private var subtitle: String {
        row.subtitle(age: item.createdAt.formatted(.relative(presentation: .numeric))) { bytes in
            bytes.formatted(.byteCount(style: .file, spellsOutZero: false))
        }
    }
}

/// The ⌘N affordance on the first nine rows.
private struct ShortcutBadge: View {
    let number: Int
    let isSelected: Bool

    var body: some View {
        Text("⌘\(number)")
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(
                isSelected ? AnyShapeStyle(Color.white.opacity(0.8)) : AnyShapeStyle(.tertiary)
            )
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background {
                RoundedRectangle(cornerRadius: 5)
                    .fill(isSelected ? Color.white.opacity(0.16) : Color.primary.opacity(0.06))
            }
    }
}
