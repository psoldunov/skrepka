import SkrepkaCore
import SkrepkaIPC

extension PickerRow {
    /// The row of an entry the daemon described.
    ///
    /// A picture still on its way counts as one, so the row has its height
    /// before it lands. One that is not coming does not, and the row falls back
    /// to an icon.
    ///
    /// A daemon that does not send the first file's name leaves only the
    /// joined names to take it from, up to the first comma.
    ///
    /// - Parameters:
    ///   - document: The entry.
    ///   - requests: What has become of the pictures asked for so far.
    init(_ document: ClipDocument, requests: PreviewRequests) {
        let fileCount = document.fileCount ?? 0
        let targets = PreviewTarget.pictures(of: document)
        let hasPicture = !targets.allSatisfy { requests.hasFailed($0.key) }
        let names = document.preview
        self.init(
            kindName: document.kind,
            isConcealed: document.isConcealed,
            fileCount: fileCount,
            fileName: fileCount > 1 ? document.firstFileName ?? String(names.prefix { $0 != "," }) : names,
            imageSize: document.imageWidth.flatMap { width in
                document.imageHeight.map { ClipItem.ImageSize(width: width, height: $0) }
            },
            byteCount: document.byteCount,
            lineCount: document.lineCount,
            filesStatus: document.filesStatus.flatMap(SyncedFilesStatus.init(wireName:)),
            hasPreview: hasPicture,
            hasStack: hasPicture && targets.count > 1
        )
    }
}

extension SyncedFilesStatus {
    /// The status `wireName` spells in a document, or nil for one this build
    /// does not know.
    fileprivate init?(wireName: String) {
        switch wireName {
        case ClipDocument.FilesStatusName.synced: self = .synced
        case ClipDocument.FilesStatusName.pending: self = .pending
        case ClipDocument.FilesStatusName.notSynced: self = .notSynced
        case ClipDocument.FilesStatusName.overLimit: self = .overLimit
        default: return nil
        }
    }
}
