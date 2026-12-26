import SkrepkaCore
import SwiftUI

/// The leading visual on a row, as ``PickerRow/visual`` decided it.
///
/// A picture gets a landscape tile wide enough to recognise it from; a 30-point
/// square tells you nothing about a screenshot. Everything else gets a square
/// one, so text rows stay compact.
struct ClipThumbnailView: View {
    let row: PickerRow
    /// The pictures ``PickerRow/visual`` calls for, front first. Empty when it
    /// calls for none, or when the stored bytes would not decode; the row then
    /// draws its kind's symbol.
    ///
    /// Handed in rather than looked up here so the resolution happens once per
    /// row that is actually built, and synchronously: a row that fetched its own
    /// preview asynchronously would draw a symbol first and swap it for the
    /// picture a frame later, which reads as the list flickering as it scrolls.
    let pictures: [NSImage]

    /// Square side for non-image rows.
    static let symbolSide: CGFloat = 30
    /// Image rows get a landscape preview at this size.
    static let previewSize = CGSize(width: 84, height: 48)
    /// The tile a stack of file icons is drawn in. Squarer than a preview and
    /// taller than a symbol: the layers behind the front icon lean out of its
    /// footprint, and a tile that only fitted the front icon would crop them.
    static let stackSize = CGSize(width: 52, height: 48)

    var body: some View {
        leading
            .overlay(alignment: .bottomTrailing) { fileCount }
            .accessibilityLabel(row.typeLabel)
    }

    @ViewBuilder private var leading: some View {
        switch row.visual {
        case .preview:
            if let picture = pictures.first { preview(picture) } else { symbol("photo") }
        case .stack:
            if pictures.isEmpty { symbol("doc") } else { FileIconStackView(images: pictures) }
        case .fileIcon:
            if let picture = pictures.first { fileIcon(picture) } else { symbol("doc") }
        case .symbol(let kind):
            symbol((kind ?? .text).symbolName)
        case .lock:
            symbol("lock.fill")
        }
    }

    private func preview(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFill()
            .frame(width: Self.previewSize.width, height: Self.previewSize.height)
            .clipped()
            .background(Color.primary.opacity(0.06))
            .modifier(TileChrome())
    }

    private func fileIcon(_ image: NSImage) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: Self.symbolSide, height: Self.symbolSide)
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 13))
            .foregroundStyle(.secondary)
            .frame(width: Self.symbolSide, height: Self.symbolSide)
            .background(Color.primary.opacity(0.06))
            .modifier(TileChrome())
    }

    @ViewBuilder private var fileCount: some View {
        if let badge = row.badge {
            Text("\(badge)")
                .font(.system(size: 9, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(.thickMaterial, in: .rect(cornerRadius: 4))
                .overlay {
                    RoundedRectangle(cornerRadius: 4)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                }
                .padding(3)
        }
    }
}

/// The rounded, hairline-bordered tile a preview or a kind symbol sits in.
///
/// Not applied to a stack: a pile of icons is not one object in a frame, and
/// boxing it would draw a border around the empty corners the tilt leaves.
private struct TileChrome: ViewModifier {
    func body(content: Content) -> some View {
        content
            .clipShape(.rect(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
            }
    }
}
