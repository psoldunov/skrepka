import SkrepkaCore
import SkrepkaIPC

extension PickerController {
    /// What the row of `document` is drawn from, given the pictures so far.
    func content(of document: ClipDocument) -> PickerRowView.Content {
        PickerRowView.Content(
            document: document,
            row: PickerRow(document, requests: previewRequests),
            pictures: previewRequests.drawable(
                PreviewTarget.pictures(of: document), cached: thumbnails.texture(for:)))
    }

    /// Caches a picture, redraws the row it belongs to, and asks for the next.
    ///
    /// A picture that is not coming redraws the row too: it gives up its place,
    /// or releases the stack layers held back behind it.
    ///
    /// - Parameters:
    ///   - document: The daemon's answer.
    ///   - target: The picture it answers for.
    func store(preview document: PreviewDocument, for target: PreviewTarget) {
        let texture = document.bytes.flatMap { thumbnails.store(hash: target.key, data: $0) }
        previewRequests = previewRequests.answered(target.key, .init(document, decoded: texture != nil))
        if let row = model.rows.first(where: { $0.contentHash == target.hash }) {
            window.panel.list.update(content(of: row))
            if texture == nil { window.resize() }
        }
        requestPreviews()
    }

    /// The list moved: the pointer rests on another row, and others are in view.
    func viewChanged() {
        model.selection = model.selection.scrolled()
        requestPreviews()
    }

    /// Asks for the pictures of the rows in view and those about to be. A hidden
    /// picker asks for nothing.
    func requestPreviews() {
        guard isVisible else { return }
        let next = previewRequests.next(
            for: model.rows, inView: window.panel.list.rowsInView, isCached: thumbnails.contains)
        for target in next {
            previewRequests = previewRequests.asking(target.key)
            link.preview(target)
        }
    }
}
