import CGtk4

/// The fan of pictures a copy of several image files leads with.
///
/// A `GtkFixed`, whose per-child transform is what GTK 4 offers for tilting a
/// widget without a custom `GtkWidget` subclass.
enum PickerStackView {
    /// Builds the fan.
    ///
    /// - Parameters:
    ///   - textures: The pictures that have arrived, front first; not empty.
    ///   - metrics: The sizes in force.
    /// - Returns: The tile, or nil when GTK refuses a widget.
    static func make(
        _ textures: [OpaquePointer],
        metrics: PaletteMetrics
    ) -> UnsafeMutablePointer<GtkWidget>? {
        guard let fixed = gtk_fixed_new() else { return nil }
        for (depth, texture) in textures.enumerated().reversed() {
            let layer = FileStackLayout.layer(depth: depth, metrics: metrics)
            guard let picture = picture(texture, side: layer.side) else { return nil }
            skrepka_fixed_put_tilted(
                fixed,
                picture,
                Float(layer.pivotX),
                Float(layer.pivotY),
                Float(layer.degrees),
                Float(layer.side)
            )
        }
        gtk_widget_set_size_request(fixed, metrics.stackSize.width, metrics.stackSize.height)
        gtk_widget_set_halign(fixed, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(fixed, GTK_ALIGN_CENTER)
        return fixed
    }

    /// One layer's picture, fitted whole into its square.
    ///
    /// - Parameters:
    ///   - texture: The decoded picture.
    ///   - side: The square's side.
    /// - Returns: The widget, or nil when GTK refuses one.
    private static func picture(_ texture: OpaquePointer, side: Int32) -> UnsafeMutablePointer<GtkWidget>? {
        PickerRowView.picture(
            texture,
            size: (side, side),
            fit: GTK_CONTENT_FIT_CONTAIN,
            cssClass: "skrepka-layer"
        )
    }
}
