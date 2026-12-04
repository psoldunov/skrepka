import CGtk4
import Foundation
import SkrepkaIPC

/// The canned history the demo shows — one row of every kind the picker draws:
/// an image with a real preview, multi-line code, a link, a plain command, a
/// pinned note, a file with a size, and a concealed entry. Modelled on the
/// macOS `docs/images/picker.png` so the two can be compared side by side.
enum DemoClips {
    private static let linkPreview =
        "https://developer.apple.com/documentation/swiftui/glasseffectcontainer"
    private static let codePreview =
        "func rowHeight(for item: ClipSummary) -> CGFloat { item.thumbnail != nil ? imageRow…"
    private static let notePreview =
        "Retention is two dials, not one: a hard item count and an age cutoff. Pinned entries a…"

    /// The canned history, newest first.
    ///
    /// - Returns: Every demo row.
    static func all() -> [ClipDocument] {
        let rows = singles()
        return Array(rows.prefix(1)) + selections() + Array(rows.dropFirst())
    }

    /// Copies of several files: three pictures, which stack, and three mixed
    /// files, which do not.
    ///
    /// - Returns: The two rows.
    private static func selections() -> [ClipDocument] {
        let now = Date()
        return [
            doc(
                hash: "j10",
                preview: "sunset.png, forest.png, lake.png",
                kind: "imageFile",
                at: now.addingTimeInterval(-15),
                bytes: 3_100_000,
                files: 3,
                hasPreview: true),
            doc(
                hash: "k11",
                preview: "report.pdf, data.csv, notes.zip",
                kind: "file",
                at: now.addingTimeInterval(-20),
                bytes: 840_000,
                files: 3),
        ]
    }

    /// One row of every kind that holds a single thing.
    ///
    /// - Returns: The rows, newest first.
    private static func singles() -> [ClipDocument] {
        let now = Date()
        func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }
        return [
            doc(
                hash: "a1",
                preview: "512 × 512",
                kind: "image",
                at: ago(10),
                width: 512,
                height: 512,
                hasPreview: true),
            doc(hash: "b2", preview: linkPreview, kind: "link", at: ago(24)),
            doc(hash: "c3", preview: codePreview, kind: "text", at: ago(40), lines: 3),
            doc(
                hash: "d4",
                preview: "xcrun notarytool submit build/Skrepka.zip --wait",
                kind: "text",
                at: ago(62)),
            doc(hash: "e5", preview: "#0A84FF", kind: "text", at: ago(95)),
            doc(hash: "f6", preview: notePreview, kind: "text", at: ago(140), pinned: true, lines: 3),
            doc(hash: "g7", preview: "skrepka.store", kind: "file", at: ago(180), bytes: 2_400_000, files: 1),
            doc(hash: "h8", preview: "••••••••••••", kind: "text", at: ago(210), concealed: true),
            doc(
                hash: "i9",
                preview: "git rebase --onto master feature~3 feature",
                kind: "text",
                at: ago(320)),
        ]
    }

    private static func doc(
        hash: String,
        preview: String,
        kind: String,
        at date: Date,
        pinned: Bool = false,
        bytes: Int? = nil,
        lines: Int? = nil,
        width: Int? = nil,
        height: Int? = nil,
        files: Int? = nil,
        concealed: Bool = false,
        hasPreview: Bool = false
    ) -> ClipDocument {
        ClipDocument(
            contentHash: hash,
            preview: preview,
            kind: kind,
            isPinned: pinned,
            createdAt: date,
            byteCount: bytes,
            representations: [],
            lineCount: lines,
            imageWidth: width,
            imageHeight: height,
            fileCount: files,
            isConcealed: concealed,
            hasPreview: hasPreview)
    }

    /// A colour, each part from 0 to 1.
    typealias Tint = (red: Double, green: Double, blue: Double)

    /// The pictures of the demo's three-image selection, front first.
    ///
    /// - Returns: PNGs in three colourings.
    static func layerPNGs() -> [Data] {
        [
            previewPNG(from: (1.0, 0.62, 0.04), to: (1.0, 0.22, 0.37)),
            previewPNG(from: (0.19, 0.82, 0.35), to: (0.0, 0.35, 0.3)),
            previewPNG(from: (0.39, 0.82, 1.0), to: (0.37, 0.36, 0.9)),
        ].compactMap { $0 }
    }

    /// A gradient with a couple of glass discs, drawn with Cairo and encoded as
    /// PNG — a stand-in screenshot, so a thumbnail reads as a real picture next
    /// to the macOS one.
    ///
    /// - Parameters:
    ///   - start: The top-left colour; blue by default.
    ///   - end: The bottom-right colour; pink by default.
    /// - Returns: The PNG, or nil when Cairo cannot make it.
    static func previewPNG(from start: Tint = (0.04, 0.48, 1.0), to end: Tint = (1.0, 0.42, 0.82)) -> Data? {
        guard let surface = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, 512, 512),
            let context = cairo_create(surface)
        else { return nil }
        defer {
            cairo_destroy(context)
            cairo_surface_destroy(surface)
        }
        paint(into: context, from: start, to: end)
        let path = NSTemporaryDirectory() + "skrepka-demo-preview.png"
        guard cairo_surface_write_to_png(surface, path) == CAIRO_STATUS_SUCCESS else { return nil }
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    /// Paints the gradient and its discs.
    ///
    /// - Parameters:
    ///   - context: Where to paint.
    ///   - start: The gradient's top-left colour.
    ///   - end: Its bottom-right colour.
    private static func paint(into context: OpaquePointer, from start: Tint, to end: Tint) {
        if let gradient = cairo_pattern_create_linear(0, 0, 512, 512) {
            cairo_pattern_add_color_stop_rgb(gradient, 0, start.red, start.green, start.blue)
            cairo_pattern_add_color_stop_rgb(gradient, 1, end.red, end.green, end.blue)
            cairo_set_source(context, gradient)
            cairo_paint(context)
            cairo_pattern_destroy(gradient)
        }
        cairo_set_source_rgba(context, 1, 1, 1, 0.28)
        cairo_arc(context, 360, 150, 92, 0, 2 * Double.pi)
        cairo_fill(context)
        cairo_set_source_rgba(context, 1, 1, 1, 0.16)
        cairo_arc(context, 170, 360, 130, 0, 2 * Double.pi)
        cairo_fill(context)
    }
}
