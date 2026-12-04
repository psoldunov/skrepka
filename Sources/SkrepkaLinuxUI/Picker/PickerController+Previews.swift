import SkrepkaIPC

extension PickerController {
    /// Caches a picture and redraws an open picker.
    ///
    /// A stack layer answered without a picture redraws too: it releases the
    /// layers held back behind it.
    ///
    /// - Parameters:
    ///   - document: The daemon's answer.
    ///   - target: The picture it answers for.
    func store(preview document: PreviewDocument, for target: PreviewTarget) {
        let texture = document.bytes.flatMap { thumbnails.store(hash: target.key, data: $0) }
        previewRequests = previewRequests.answered(target.key, .init(document, decoded: texture != nil))
        if texture != nil || target.layer != nil, isVisible { render(rebuild: true) }
    }

    /// Asks for the pictures of the first rows that have any and are not
    /// cached, once each — the macOS list prefetches the first twenty for the
    /// same reason, so scrolling does not stutter fetching them one at a time.
    ///
    /// - Parameter rows: The rows on screen, in order.
    func requestPreviews(_ rows: [ClipDocument]) {
        for document in rows.prefix(20) {
            for target in PickerTile(document).targets(hash: document.contentHash) {
                guard !thumbnails.contains(target.key), previewRequests.needsAsking(target.key) else {
                    continue
                }
                previewRequests = previewRequests.asking(target.key)
                link.preview(target)
            }
        }
    }
}
