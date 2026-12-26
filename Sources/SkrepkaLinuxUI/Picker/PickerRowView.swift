import CGtk4
import Foundation
import SkrepkaCore
import SkrepkaIPC

/// Builds what one history row holds: the leading tile or thumbnail, the title
/// and subtitle, the pin marker and the Alt+N badge — the same anatomy as the
/// macOS `ClipRowView`, laid out with GTK boxes instead of an `HStack`.
///
/// It decides nothing: ``PickerRow`` has the row's words and its visual, and
/// ``ThumbnailCache`` its pictures.
enum PickerRowView {
    /// Everything a row is drawn from.
    struct Content {
        let document: ClipDocument
        let row: PickerRow
        /// Those of the visual's pictures that can be drawn, front first. While
        /// there are none a stand-in of the right size holds their place, so
        /// the list does not jump when they land.
        let pictures: [OpaquePointer]
    }

    /// A row's body, and the subtitle line a transfer's progress bar replaces.
    struct Body {
        let widget: UnsafeMutablePointer<GtkWidget>
        let transfer: PickerTransferSlot
    }

    /// Builds the body of one row.
    ///
    /// - Parameters:
    ///   - content: What to draw.
    ///   - index: Its place in the list, for the Alt+N badge.
    ///   - metrics: The sizes in force.
    /// - Returns: The body, or nil when GTK refuses a widget.
    static func make(_ content: Content, index: Int, metrics: PaletteMetrics) -> Body? {
        let document = content.document
        let subtitle = content.row.subtitle(
            age: RelativeTime.string(from: document.createdAt, to: Date()),
            formatBytes: DecimalByteCount.string)
        guard let body = Build.box(GTK_ORIENTATION_HORIZONTAL, spacing: 11, "skrepka-rowbody"),
            let tile = tile(content, metrics: metrics),
            let column = textColumn(title: document.preview, subtitle: subtitle)
        else { return nil }

        gtk_widget_set_size_request(body, -1, metrics.rowHeight(for: content.row))
        gtk_widget_set_valign(tile, GTK_ALIGN_CENTER)
        Build.append(body, tile)
        Build.append(body, column.widget)
        if document.isPinned, let pin = Build.icon(pinNames, "skrepka-pin") {
            gtk_widget_set_valign(pin, GTK_ALIGN_CENTER)
            Build.append(body, pin)
        }
        if index < 9, let badge = badge(index + 1) {
            gtk_widget_set_valign(badge, GTK_ALIGN_CENTER)
            Build.append(body, badge)
        }
        return Body(widget: body, transfer: column.transfer)
    }

    // "view-pin-symbolic" draws a real pin in Breeze and Adwaita alike;
    // "starred-symbolic" stands in for a theme without one. The last is one of
    // the icons GTK carries built in, as pre-rendered PNGs: a host with no SVG
    // loader for gdk-pixbuf draws no themed symbolic icon at all, and a pinned
    // row must not end up wearing GTK's broken-image placeholder instead.
    private static let pinNames = ["view-pin-symbolic", "starred-symbolic", "bookmark-new-symbolic"]

    /// The title over the subtitle, both leading and truncated, filling the row
    /// — with the subtitle's stand-in for a transfer beside it, hidden.
    ///
    /// - Parameters:
    ///   - title: The entry's preview.
    ///   - subtitle: What the row says about it.
    /// - Returns: The column and its transfer slot, or nil when GTK refuses a
    ///   widget.
    private static func textColumn(
        title: String, subtitle: String
    ) -> (widget: UnsafeMutablePointer<GtkWidget>, transfer: PickerTransferSlot)? {
        guard let column = Build.box(GTK_ORIENTATION_VERTICAL, spacing: 2),
            let title = Build.leadingLabel(title, "skrepka-title")
        else { return nil }
        gtk_widget_set_hexpand(column, 1)
        gtk_widget_set_valign(column, GTK_ALIGN_CENTER)
        Build.append(column, title)
        guard let transfer = PickerTransferSlot.make(subtitle: subtitle, in: column) else { return nil }
        return (column, transfer)
    }

    /// The leading visual, with the file count in its corner when the entry
    /// holds several.
    ///
    /// - Parameters:
    ///   - content: What to draw.
    ///   - metrics: The sizes in force.
    /// - Returns: The tile, or nil when GTK refuses a widget.
    private static func tile(
        _ content: Content, metrics: PaletteMetrics
    ) -> UnsafeMutablePointer<GtkWidget>? {
        guard let leading = leading(content, metrics: metrics) else { return nil }
        guard let count = content.row.badge else { return leading }
        return counted(leading, count: count)
    }

    /// The row's visual, or its stand-in while no picture has arrived.
    ///
    /// - Parameters:
    ///   - content: What to draw.
    ///   - metrics: The sizes in force.
    /// - Returns: The tile, or nil when GTK refuses a widget.
    private static func leading(
        _ content: Content, metrics: PaletteMetrics
    ) -> UnsafeMutablePointer<GtkWidget>? {
        let pictures = content.pictures
        switch content.row.visual {
        case .preview:
            guard let texture = pictures.first else {
                return placeholder(PickerIconName.names(for: .image), size: metrics.previewSize)
            }
            return picture(
                texture, size: metrics.previewSize, fit: GTK_CONTENT_FIT_COVER, cssClass: "skrepka-thumb")
        case .stack:
            guard pictures.isEmpty else { return PickerStackView.make(pictures, metrics: metrics) }
            let symbol = symbolTile(PickerIconName.names(for: .imageFile), side: metrics.tileSide)
            return slot(symbol, size: metrics.stackSize)
        case .fileIcon(let name):
            return fileTile(name: name, side: metrics.tileSide)
        case .symbol(let kind):
            return symbolTile(PickerIconName.names(for: kind), side: metrics.tileSide)
        case .lock:
            return symbolTile(PickerIconName.lock, side: metrics.tileSide)
        }
    }

    /// Holds an icon tile in a stack-sized space, so the row's text does not
    /// move when the stack's pictures land.
    ///
    /// - Parameters:
    ///   - tile: The icon tile, or nil.
    ///   - size: The space to take.
    /// - Returns: The space, or nil when GTK refused a widget.
    private static func slot(
        _ tile: UnsafeMutablePointer<GtkWidget>?, size: (width: Int32, height: Int32)
    ) -> UnsafeMutablePointer<GtkWidget>? {
        guard let tile, let box = Build.box(GTK_ORIENTATION_HORIZONTAL) else { return nil }
        gtk_widget_set_size_request(box, size.width, size.height)
        centre(tile, in: box)
        return box
    }

    /// Lays the file count over the bottom trailing corner of `tile`.
    ///
    /// - Parameters:
    ///   - tile: The leading visual.
    ///   - count: How many files the entry holds.
    /// - Returns: The two together, or nil when GTK refuses a widget.
    private static func counted(
        _ tile: UnsafeMutablePointer<GtkWidget>, count: Int
    ) -> UnsafeMutablePointer<GtkWidget>? {
        guard let frame = gtk_overlay_new(), let overlay = skrepka_as_overlay(frame),
            let label = Build.label("\(count)", "skrepka-count")
        else { return nil }
        gtk_overlay_set_child(overlay, tile)
        gtk_widget_set_halign(label, GTK_ALIGN_END)
        gtk_widget_set_valign(label, GTK_ALIGN_END)
        gtk_overlay_add_overlay(overlay, label)
        gtk_widget_set_halign(frame, GTK_ALIGN_CENTER)
        return frame
    }

    /// A file row's tile, its icon guessed from the file name's type so a `.zip`
    /// and a `.png` look different — falling back to the generic document glyph,
    /// which is a GTK built-in and so always renders.
    ///
    /// - Parameters:
    ///   - name: The file's name.
    ///   - side: The tile's side.
    /// - Returns: The tile, or nil when GTK refuses a widget.
    private static func fileTile(name: String, side: Int32) -> UnsafeMutablePointer<GtkWidget>? {
        guard let box = Build.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, "skrepka-tile"),
            let widget = gtk_image_new(), let image = skrepka_as_image(widget)
        else { return nil }
        skrepka_image_set_file_icon(image, name, "text-x-generic-symbolic")
        gtk_widget_set_size_request(box, side, side)
        centre(widget, in: box)
        return box
    }

    /// A picture in a frame of exactly `size`, however wide or tall it is.
    ///
    /// A size request is only a minimum. A `GtkPicture` asks for the row's
    /// height times the picture's aspect ratio, and the row's box hands it that
    /// much, so a long screenshot came out as a tile half the panel wide. The
    /// picture is therefore an *overlay child* of a `GtkOverlay` with no main
    /// child: the overlay leaves overlay children out of its measurement, so it
    /// asks for its size request and nothing more, and stretches a filling
    /// overlay child across all of it. `can-shrink` keeps the picture's own
    /// minimum at zero, so it is laid out at the frame and never larger.
    ///
    /// - Parameters:
    ///   - texture: The decoded picture.
    ///   - size: The frame.
    ///   - fit: Whether the picture covers the frame, cropped, or fits inside.
    ///   - cssClass: The frame's style.
    /// - Returns: The frame, or nil when GTK refuses a widget.
    static func picture(
        _ texture: OpaquePointer,
        size: (width: Int32, height: Int32),
        fit: GtkContentFit,
        cssClass: String
    ) -> UnsafeMutablePointer<GtkWidget>? {
        guard let frame = gtk_overlay_new(), let overlay = skrepka_as_overlay(frame),
            let widget = gtk_picture_new(), let picture = skrepka_as_picture(widget)
        else { return nil }
        gtk_picture_set_paintable(picture, skrepka_texture_as_paintable(texture))
        gtk_picture_set_content_fit(picture, fit)
        gtk_picture_set_can_shrink(picture, 1)
        gtk_widget_set_halign(widget, GTK_ALIGN_FILL)
        gtk_widget_set_valign(widget, GTK_ALIGN_FILL)
        gtk_overlay_add_overlay(overlay, widget)
        gtk_widget_set_size_request(frame, size.width, size.height)
        if fit == GTK_CONTENT_FIT_COVER { gtk_widget_set_overflow(frame, GTK_OVERFLOW_HIDDEN) }
        gtk_widget_add_css_class(frame, cssClass)
        return frame
    }

    /// The stand-in for a preview still on its way.
    ///
    /// - Parameters:
    ///   - names: The icon's fallback chain.
    ///   - size: The preview's size.
    /// - Returns: The tile, or nil when GTK refuses a widget.
    private static func placeholder(
        _ names: [String], size: (width: Int32, height: Int32)
    ) -> UnsafeMutablePointer<GtkWidget>? {
        guard let box = Build.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, "skrepka-thumb"),
            let icon = Build.icon(names)
        else { return nil }
        gtk_widget_set_size_request(box, size.width, size.height)
        centre(icon, in: box)
        return box
    }

    /// A square tile holding the kind's symbol.
    ///
    /// - Parameters:
    ///   - names: The icon's fallback chain.
    ///   - side: The tile's side.
    /// - Returns: The tile, or nil when GTK refuses a widget.
    private static func symbolTile(_ names: [String], side: Int32) -> UnsafeMutablePointer<GtkWidget>? {
        guard let box = Build.box(GTK_ORIENTATION_HORIZONTAL, spacing: 0, "skrepka-tile"),
            let icon = Build.icon(names)
        else { return nil }
        gtk_widget_set_size_request(box, side, side)
        centre(icon, in: box)
        return box
    }

    /// Packs `icon` into the middle of a fixed-size `box`.
    ///
    /// A single child in a box is packed at the main-axis start, so `halign`
    /// alone leaves the glyph against the left edge. The icon must `expand` to
    /// be given the whole fixed tile and then `align` centre within it, on both
    /// axes. The tile itself is pinned to `expand: false` explicitly, so the
    /// child's expand does not propagate up and stretch the tile in the row.
    ///
    /// - Parameters:
    ///   - icon: What to centre.
    ///   - box: The tile.
    private static func centre(
        _ icon: UnsafeMutablePointer<GtkWidget>, in box: UnsafeMutablePointer<GtkWidget>
    ) {
        gtk_widget_set_hexpand(icon, 1)
        gtk_widget_set_vexpand(icon, 1)
        gtk_widget_set_halign(icon, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(icon, GTK_ALIGN_CENTER)
        gtk_widget_set_hexpand(box, 0)
        gtk_widget_set_vexpand(box, 0)
        gtk_widget_set_halign(box, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(box, GTK_ALIGN_CENTER)
        Build.append(box, icon)
    }

    /// The Alt+N shortcut badge.
    ///
    /// - Parameter number: The row's number, from 1.
    /// - Returns: The label, or nil when GTK refuses it.
    private static func badge(_ number: Int) -> UnsafeMutablePointer<GtkWidget>? {
        Build.label("Alt \(number)", "skrepka-badge")
    }
}
