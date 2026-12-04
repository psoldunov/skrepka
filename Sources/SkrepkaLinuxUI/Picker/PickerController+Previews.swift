import SkrepkaIPC

extension PickerController {
    /// Caches the picture in `document` for `hash`, and redraws an open picker.
    func store(preview document: PreviewDocument, for hash: String) {
        let texture = document.bytes.flatMap { thumbnails.store(hash: hash, data: $0) }
        previewRequests = previewRequests.answered(hash, .init(document, decoded: texture != nil))
        if texture != nil, isVisible { render(rebuild: true) }
    }

    /// Asks for the pictures of the first rows that have one and are not cached,
    /// once each — the macOS list prefetches the first twenty for the same
    /// reason, so scrolling does not stutter fetching them one at a time.
    func requestPreviews(_ rows: [ClipDocument]) {
        for document in rows.prefix(20) where document.hasPreview && !document.isConcealed {
            let hash = document.contentHash
            guard !thumbnails.contains(hash), previewRequests.needsAsking(hash) else { continue }
            previewRequests = previewRequests.asking(hash)
            link.preview(hash: hash)
        }
    }
}
