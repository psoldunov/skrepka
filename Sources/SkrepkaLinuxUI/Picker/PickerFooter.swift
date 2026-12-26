import CGtk4

/// The key hints along the bottom edge, and a gear that opens Settings — the
/// macOS `FooterHintsView`, with Alt where the Mac shows ⌘, plus the one thing
/// the Mac keeps in its menu bar and Linux has nowhere else to put.
///
/// The hints share their row with a place for an error: a copy that could not
/// be written says so here rather than closing the picker, so the row swaps the
/// hints for one sentence and swaps them back when the next keystroke clears it.
final class PickerFooter {
    let root: UnsafeMutablePointer<GtkWidget>
    private let hints: UnsafeMutablePointer<GtkWidget>
    private let action: UnsafeMutablePointer<GtkWidget>
    private let error: UnsafeMutablePointer<GtkWidget>

    /// Fires when the gear is clicked; the controller closes the picker and
    /// opens Settings.
    var onOpenSettings: (() -> Void)?

    private typealias Hint = (keys: [String], label: String)

    private static let hintData: [Hint] = [
        (["↑", "↓"], "Navigate"),
        (["↩"], actionLabel(isAutomatic: true)),
        (["Alt", "⇧", "↩"], "Plain text"),
        (["Alt", "P"], "Pin"),
        (["Esc"], "Close"),
    ]

    static func actionLabel(isAutomatic: Bool) -> String {
        isAutomatic ? "Paste" : "Copy"
    }

    /// Builds the footer with its hints showing. Nil when GTK cannot create a
    /// widget.
    init?() {
        guard let root = GtkBuild.box(vertical: false, spacing: 0, classes: ["skrepka-footer"]),
            let builtHints = Self.buildHints(),
            let error = Build.leadingLabel("", "skrepka-error"),
            let gear = gtk_button_new(),
            let gearIcon = Build.icon(["preferences-system-symbolic", "emblem-system-symbolic"])
        else { return nil }

        let hints = builtHints.row
        gtk_widget_set_hexpand(hints, 1)
        gtk_widget_set_halign(hints, GTK_ALIGN_START)
        gtk_widget_set_hexpand(error, 1)

        gtk_button_set_child(skrepka_as_button(gear), gearIcon)
        gtk_widget_add_css_class(gear, "skrepka-gear")
        gtk_widget_set_valign(gear, GTK_ALIGN_CENTER)
        gtk_widget_set_tooltip_text(gear, "Settings")
        skrepka_set_accessible_label(gear, "Settings")

        GtkBuild.append(hints, to: root)
        GtkBuild.append(error, to: root)
        GtkBuild.append(gear, to: root)

        self.root = root
        self.hints = hints
        self.action = builtHints.action
        self.error = error
        showError(nil)
        GtkSignal.connect(UnsafeMutableRawPointer(gear), "clicked") { [weak self] in
            self?.onOpenSettings?()
        }
    }

    func showPasteAutomatically(_ isAutomatic: Bool) {
        guard let action = skrepka_as_label(action) else { return }
        gtk_label_set_text(action, Self.actionLabel(isAutomatic: isAutomatic))
    }

    /// Shows `message` in place of the hints, or the hints again when nil.
    func showError(_ message: String?) {
        if let message, let label = skrepka_as_label(error) {
            gtk_label_set_text(label, message)
        }
        gtk_widget_set_visible(error, message == nil ? 0 : 1)
        gtk_widget_set_visible(hints, message == nil ? 1 : 0)
    }

    /// Builds the row of key hints.
    /// - Returns: The row, and the label that says what Return does. Nil when GTK
    ///   cannot create a widget.
    private static func buildHints() -> (row: GtkWidgetPointer, action: GtkWidgetPointer)? {
        guard let row = GtkBuild.box(vertical: false, spacing: 14) else { return nil }
        var action: GtkWidgetPointer?
        for (index, hint) in hintData.enumerated() {
            guard let built = buildHint(hint) else { return nil }
            if index == 1 { action = built.label }
            GtkBuild.append(built.group, to: row)
        }
        guard let action else { return nil }
        return (row, action)
    }

    /// Builds one hint: its keys as caps, then what they do.
    /// - Parameter hint: The keys and the label.
    /// - Returns: The hint and the label in it, or nil when GTK cannot create a
    ///   widget.
    private static func buildHint(
        _ hint: Hint
    ) -> (group: GtkWidgetPointer, label: GtkWidgetPointer)? {
        guard let group = GtkBuild.box(vertical: false, spacing: 5),
            let caps = GtkBuild.box(vertical: false, spacing: 3),
            let label = Build.label(hint.label, "skrepka-hint")
        else { return nil }
        for key in hint.keys {
            guard let cap = keycap(key) else { return nil }
            GtkBuild.append(cap, to: caps)
        }
        gtk_widget_set_valign(caps, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(label, GTK_ALIGN_CENTER)
        GtkBuild.append(caps, to: group)
        GtkBuild.append(label, to: group)
        return (group, label)
    }

    /// One key as a cap: a square around a single character, as the Mac's
    /// `KeyCap` draws it, and a padded one around a word. Arrows, return and
    /// shift are drawn — see ``KeyGlyph`` — and a letter or a word is text.
    private static func keycap(_ key: String) -> GtkWidgetPointer? {
        guard let cap = GtkBuild.box(vertical: false, spacing: 0, classes: ["skrepka-keycap"]) else {
            return nil
        }
        if key.count == 1 { gtk_widget_add_css_class(cap, "skrepka-keycap-single") }
        gtk_widget_set_valign(cap, GTK_ALIGN_CENTER)

        let face: GtkWidgetPointer?
        if let glyph = KeyGlyph(symbol: key) {
            face = glyphFace(glyph)
            skrepka_set_accessible_label(cap, glyph.spokenName)
        } else {
            face = Build.label(key)
        }
        guard let face else { return nil }
        gtk_widget_set_hexpand(face, 1)
        gtk_widget_set_halign(face, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(face, GTK_ALIGN_CENTER)
        GtkBuild.append(face, to: cap)
        return cap
    }

    /// A drawing area that strokes `glyph` in the cap's text colour, sized by
    /// the stylesheet so it grows with the interface.
    private static func glyphFace(_ glyph: KeyGlyph) -> GtkWidgetPointer? {
        guard let area = gtk_drawing_area_new() else { return nil }
        gtk_widget_add_css_class(area, "skrepka-keyglyph")
        PickerRowSignals.setDrawFunc(area) { cairo, width, height in
            var color = GdkRGBA()
            gtk_widget_get_color(area, &color)
            glyph.draw(cairo, width: width, height: height, color: color)
        }
        return area
    }
}
