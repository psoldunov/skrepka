import Foundation
import SkrepkaCore
import SkrepkaIPC
import SkrepkaSync
import Testing

@testable import SkrepkaLinuxUI

/// A daemon's document as the facts of a row, and the pictures it can draw.
/// What a row makes of the facts is `PickerRowTests`'.
struct PickerRowDocumentTests {
    /// One entry.
    ///
    /// - Parameters:
    ///   - kind: Its wire kind.
    ///   - files: How many files it holds.
    ///   - concealed: Whether it is concealed.
    ///   - hasPreview: Whether the daemon says it has a picture.
    ///   - status: Whether its files came.
    ///   - firstFileName: The first file's name, as a daemon that sends it does.
    /// - Returns: The entry.
    static func clip(
        _ kind: ClipKind,
        files: Int? = nil,
        concealed: Bool = false,
        hasPreview: Bool = false,
        status: String? = nil,
        firstFileName: String? = nil
    ) -> ClipDocument {
        ClipDocument(
            contentHash: "abc",
            preview: "a.png, b.png",
            kind: kind.rawValue,
            isPinned: false,
            createdAt: Date(timeIntervalSince1970: 0),
            byteCount: 900,
            representations: [],
            lineCount: 3,
            imageWidth: 40,
            imageHeight: 30,
            fileCount: files,
            isConcealed: concealed,
            hasPreview: hasPreview,
            filesStatus: status,
            firstFileName: firstFileName)
    }

    /// The subtitle with fixed words for the platform's parts.
    ///
    /// - Parameter document: The entry.
    /// - Returns: Its subtitle.
    private func subtitle(_ document: ClipDocument) -> String {
        PickerRow(document, requests: PreviewRequests()).subtitle(age: "now") { "\($0) bytes" }
    }

    @Test("every detail of the document reaches the subtitle")
    func subtitles() {
        #expect(subtitle(Self.clip(.text)) == "Text · 40 × 30 · 900 bytes · 3 lines · now")
        #expect(
            subtitle(Self.clip(.imageFile, files: 1, status: ClipDocument.FilesStatusName.notSynced))
                == "Image · contents not synced · 40 × 30 · 900 bytes · now")
        #expect(
            subtitle(Self.clip(.file, files: 3, status: ClipDocument.FilesStatusName.pending))
                == "3 Files · contents not synced yet · 900 bytes · now")
        #expect(
            subtitle(Self.clip(.file, files: 3, status: ClipDocument.FilesStatusName.synced))
                == "3 Files · 900 bytes · now")
        #expect(subtitle(Self.clip(.text, concealed: true)) == "Text · now")
    }

    /// Checks the label for a received image selection before a preview is available.
    @Test func imageSelectionShowsCount() async throws {
        let store = try SQLiteHistoryStore(location: nil)
        let device = try #require(SyncDeviceID(hex: String(repeating: "a", count: 64)))
        let now = Date()
        let meta = SyncClipMeta(
            contentHash: String(repeating: "b", count: 64),
            kind: ClipKind.imageFile.rawValue,
            preview: "three pictures",
            createdAt: now,
            isPinned: LWWRegister(value: false, timestamp: now, deviceID: device),
            originDeviceID: device,
            fileCount: 3)
        try await store.applyRemote([.insert(meta)])

        let item = try #require(try await store.summaries().first)
        #expect(
            PickerRow(Self.clip(item.kind, files: item.fileCount), requests: .init()).typeLabel == "3 Images")
    }

    @Test("a copy of several files takes its icon from the first name, one file from the whole")
    func fileNames() {
        let none = PreviewRequests()
        #expect(PickerRow(Self.clip(.file, files: 2), requests: none).visual == .fileIcon(name: "a.png"))
        #expect(
            PickerRow(Self.clip(.file, files: 1), requests: none).visual == .fileIcon(name: "a.png, b.png"))
        let named = Self.clip(.file, files: 2, firstFileName: "Report, final.zip")
        #expect(PickerRow(named, requests: none).visual == .fileIcon(name: "Report, final.zip"))
    }

    @Test("a copy of several image files asks for one layer per file, up to the stack's depth")
    func stackLayers() {
        let two = Self.clip(.imageFile, files: 2, hasPreview: true)
        #expect(PreviewTarget.pictures(of: two).map(\.layer) == [0, 1])
        #expect(PickerRow(two, requests: .init()).visual == .stack(layers: 2))
        let many = Self.clip(.imageFile, files: 30, hasPreview: true)
        #expect(PreviewTarget.pictures(of: many).map(\.layer) == [0, 1, 2])
    }

    @Test("anything else with a picture asks for its own, and a concealed or bare entry for none")
    func ownPicture() {
        for document in [
            Self.clip(.imageFile, files: 1, hasPreview: true), Self.clip(.image, hasPreview: true),
            Self.clip(.file, files: 3, hasPreview: true),
        ] {
            #expect(PreviewTarget.pictures(of: document) == [PreviewTarget(hash: "abc")])
        }
        #expect(PreviewTarget.pictures(of: Self.clip(.imageFile, files: 3)).isEmpty)
        #expect(PreviewTarget.pictures(of: Self.clip(.image, concealed: true, hasPreview: true)).isEmpty)
    }

    @Test("a row none of whose pictures came back falls back to its icon until the next opening")
    func failedPictures() {
        let stacked = Self.clip(.imageFile, files: 2, hasPreview: true)
        let keys = PreviewTarget.pictures(of: stacked).map(\.key)
        let oneFailed = PreviewRequests().asking(keys[0]).answered(keys[0], .noPicture)
        #expect(PickerRow(stacked, requests: oneFailed).visual == .stack(layers: 2))
        let allFailed = oneFailed.answered(keys[1], .undecodable)
        #expect(PickerRow(stacked, requests: allFailed).visual == .symbol(.imageFile))
        #expect(!PickerRow(stacked, requests: allFailed).isTall)
        #expect(PickerRow(stacked, requests: allFailed.reopened()).visual == .stack(layers: 2))
        let single = PreviewRequests().answered("abc", .noPicture)
        #expect(PickerRow(Self.clip(.image, hasPreview: true), requests: single).visual == .symbol(.image))
    }

    @Test("each layer is cached apart from the others and from the entry's own picture")
    func cacheKeys() {
        let stacked = Self.clip(.imageFile, files: 3, hasPreview: true)
        let targets = [PreviewTarget(hash: "abc")] + PreviewTarget.pictures(of: stacked)
        #expect(Set(targets.map(\.key)).count == 4)
        #expect(PreviewTarget(hash: "abc").key == "abc")
    }

    @Test("a stack fans out inside its tile: smaller and higher behind, tilted to alternate sides")
    func fan() {
        let metrics = PaletteMetrics.standard
        let layers = (0..<3).map { FileStackLayout.layer(depth: $0, metrics: metrics) }
        #expect(layers.map(\.side) == [34, 30, 26])
        #expect(layers.map(\.degrees) == [0, 8, -8])
        #expect(layers.map(\.pivotY) == [41, 35, 29])
        #expect(layers.allSatisfy { $0.pivotX == 26 && $0.pivotY - Double($0.side) >= 0 })
    }
}

/// Which daemon member a picture is fetched with.
struct PreviewTargetTests {
    @Test("a layer is fetched as a layer, and an entry's own picture as its preview")
    func fetches() async throws {
        let daemon = PagedDaemon()
        let layer = try await PreviewTarget(hash: "abc", layer: 1).fetch(from: daemon)
        #expect(layer.bytes == nil)
        await #expect(throws: IPCError.self) { try await PreviewTarget(hash: "abc").fetch(from: daemon) }
    }
}
