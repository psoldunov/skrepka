import Foundation
import SkrepkaCore
import SkrepkaIPC
import Testing

@testable import SkrepkaLinuxUI

/// What leads a row, which pictures it asks for, and where a stack puts them.
struct PickerTileTests {
    /// One entry.
    ///
    /// - Parameters:
    ///   - kind: Its wire kind.
    ///   - files: How many files it holds.
    ///   - concealed: Whether it is concealed.
    ///   - hasPreview: Whether the daemon says it has a picture.
    /// - Returns: The entry.
    static func clip(
        _ kind: ClipKind, files: Int? = nil, concealed: Bool = false, hasPreview: Bool = false
    ) -> ClipDocument {
        ClipDocument(
            contentHash: "abc",
            preview: "a.png, b.png",
            kind: kind.rawValue,
            isPinned: false,
            createdAt: Date(timeIntervalSince1970: 0),
            byteCount: nil,
            representations: [],
            fileCount: files,
            isConcealed: concealed,
            hasPreview: hasPreview)
    }

    @Test(
        "a stack draws only the unbroken run of loaded layers from the front",
        arguments: [
            ([nil, nil, nil], []),
            ([nil, 1, 2], []),
            ([0, nil, 2], [0]),
            ([0, 1, nil], [0, 1]),
            ([0, 1, 2], [0, 1, 2]),
            ([], []),
        ] as [([Int?], [Int])])
    func frontRun(loaded: [Int?], drawn: [Int]) {
        #expect(PickerTile.frontRun(loaded) == drawn)
    }

    @Test("a copy of several image files asks for one layer per file, up to the stack's depth")
    func stackLayers() {
        let two = PickerTile(Self.clip(.imageFile, files: 2, hasPreview: true))
        #expect(two.targets(hash: "abc").map(\.layer) == [0, 1])
        let many = PickerTile(Self.clip(.imageFile, files: 30, hasPreview: true))
        #expect(many == .stack(layers: FileSelection.maximumStackedIcons))
        #expect(many.targets(hash: "abc").map(\.layer) == [0, 1, 2])
        #expect(many.isImageRow)
    }

    @Test("other copies of several files keep their icon tile and ask for no picture")
    func mixedSelections() {
        for (kind, tile) in [(ClipKind.file, PickerTile.file), (.folder, .symbol), (.imageFile, .symbol)] {
            let drawn = PickerTile(Self.clip(kind, files: 3, hasPreview: kind != .imageFile))
            #expect(drawn == tile)
            #expect(drawn.targets(hash: "abc").isEmpty)
            #expect(!drawn.isImageRow)
        }
    }

    @Test("a single picture still asks for the entry's own preview")
    func singlePreview() {
        for document in [
            Self.clip(.imageFile, files: 1, hasPreview: true), Self.clip(.image, hasPreview: true),
        ] {
            #expect(PickerTile(document).targets(hash: "abc") == [PreviewTarget(hash: "abc")])
        }
    }

    @Test("the count badge is for several files on disk, and never for a concealed entry")
    func badge() {
        #expect(PickerTile.badgeCount(Self.clip(.imageFile, files: 3)) == 3)
        #expect(PickerTile.badgeCount(Self.clip(.folder, files: 2)) == 2)
        #expect(PickerTile.badgeCount(Self.clip(.file, files: 1)) == nil)
        #expect(PickerTile.badgeCount(Self.clip(.text, files: 3)) == nil)
        let hidden = Self.clip(.imageFile, files: 3, concealed: true, hasPreview: true)
        #expect(PickerTile.badgeCount(hidden) == nil)
        #expect(PickerTile(hidden) == .symbol)
    }

    @Test("each layer is cached apart from the others and from the entry's own picture")
    func cacheKeys() {
        let targets = [PreviewTarget(hash: "abc")] + PickerTile.stack(layers: 3).targets(hash: "abc")
        #expect(Set(targets.map(\.key)).count == 4)
        #expect(PreviewTarget(hash: "abc").key == "abc")
        let cache = ThumbnailCache()
        cache.store(hash: targets[2].key, data: ThumbnailCacheTests.rotatedJPEG)
        let stacked = Self.clip(.imageFile, files: 3, hasPreview: true)
        #expect(cache.textures(for: stacked).isEmpty)
        cache.store(hash: targets[1].key, data: ThumbnailCacheTests.rotatedJPEG)
        let front = [targets[1], targets[2]].compactMap { cache.texture(for: $0.key) }
        #expect(front.count == 2)
        #expect(cache.textures(for: stacked) == front)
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
