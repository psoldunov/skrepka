import CGtk4

/// The Settings window's left column: the app's mark and name, and one big
/// row per ``SettingsSection``.
///
/// Rows are 48px tall and a list box moves its selection with the arrow keys,
/// so the Steam Deck's d-pad — which Steam Input sends as arrows — walks the
/// sections as well as a finger or the trackpad does.
final class SettingsSidebar {
    /// The section the user picked.
    var onSelect: ((SettingsSection) -> Void)?

    let widget: GtkWidgetPointer
    private let list: OpaquePointer
    private let mark: GtkWidgetPointer
    private var accent = RGBColor(red: 10 / 255, green: 122 / 255, blue: 1)

    /// Builds the column with a row per section. The mark is inset an eighth of
    /// its tile on each side: 5 pixels at the design's 40.
    /// - Throws: ``SettingsError/widgetCreationFailed`` when GTK cannot create a
    ///   widget.
    init() throws {
        guard let column = GtkBuild.box(vertical: true, spacing: 0, classes: [SettingsStyle.sidebar]),
            let listWidget = gtk_list_box_new(),
            let list = skrepka_as_list_box(listWidget),
            let mark = gtk_drawing_area_new()
        else { throw SettingsError.widgetCreationFailed }
        gtk_widget_add_css_class(listWidget, SettingsStyle.nav)
        gtk_list_box_set_selection_mode(list, GTK_SELECTION_BROWSE)
        for section in SettingsSection.allCases {
            if let row = Self.row(section) { gtk_list_box_append(list, row) }
        }
        GtkBuild.append(try Self.identity(mark: mark), to: column)
        GtkBuild.append(listWidget, to: column)

        self.widget = column
        self.list = list
        self.mark = mark
        GtkSignal.onRowSelected(list) { [weak self] index in
            guard let self, SettingsSection.allCases.indices.contains(index) else { return }
            self.onSelect?(SettingsSection.allCases[index])
        }
        PickerRowSignals.setDrawFunc(mark) { [weak self] cairo, width, height in
            let inset = Double(min(width, height)) / 8
            let frame = MarkRenderer.Frame(
                x: inset, y: inset, width: Double(width) - inset * 2, height: Double(height) - inset * 2)
            MarkRenderer.fillMark(
                cairo, in: frame, color: self?.accent ?? RGBColor(red: 0, green: 0, blue: 1))
        }
    }

    /// Selects `section`'s row, which shows its page through ``onSelect``.
    func select(_ section: SettingsSection) {
        guard let index = SettingsSection.allCases.firstIndex(of: section),
            let row = gtk_list_box_get_row_at_index(list, Int32(index))
        else { return }
        gtk_list_box_select_row(list, row)
    }

    /// Redraws the mark in the desktop's accent.
    func apply(_ appearance: AppearancePreference) {
        accent = appearance.accent ?? RGBColor(red: 10 / 255, green: 122 / 255, blue: 1)
        gtk_widget_queue_draw(mark)
    }

    private static func identity(mark: GtkWidgetPointer) throws -> GtkWidgetPointer {
        guard let line = GtkBuild.box(vertical: false, spacing: 12, classes: [SettingsStyle.identity]),
            let text = GtkBuild.box(vertical: true, spacing: 1),
            let name = GtkBuild.label("Skrepka", classes: [SettingsStyle.identityName]),
            let tagline = GtkBuild.label("Clipboard history", classes: [SettingsStyle.identityVersion])
        else { throw SettingsError.widgetCreationFailed }
        // Sized by the stylesheet, so it grows with the interface.
        gtk_widget_add_css_class(mark, SettingsStyle.identityMark)
        gtk_widget_set_valign(mark, GTK_ALIGN_CENTER)
        gtk_widget_set_valign(text, GTK_ALIGN_CENTER)
        GtkBuild.append(name, to: text)
        GtkBuild.append(tagline, to: text)
        GtkBuild.append(mark, to: line)
        GtkBuild.append(text, to: line)
        return line
    }

    /// Builds one section's row: its icon and its title.
    /// - Parameter section: The section the row opens.
    /// - Returns: The row, or nil when GTK cannot create a widget.
    private static func row(_ section: SettingsSection) -> GtkWidgetPointer? {
        guard let line = GtkBuild.box(vertical: false, spacing: 12),
            let icon = Build.icon(section.iconNames),
            let label = GtkBuild.label(section.title)
        else { return nil }
        gtk_widget_set_valign(line, GTK_ALIGN_CENTER)
        gtk_widget_set_vexpand(line, 1)
        GtkBuild.append(icon, to: line)
        GtkBuild.append(label, to: line)
        return line
    }
}
