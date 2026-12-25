#if canImport(ImageIO)
    import Foundation
    import SkrepkaSync
    import Testing
    import SkrepkaTestSupport

    @testable import SkrepkaCore

    @Suite("A synced JPEG gains a PNG", .temporaryFolders)
    struct PNGTranscodeTests {
        @Test("A JPEG gains an upright PNG beside it")
        func transcodesJPEG() throws {
            // Orientation 6 stores the picture on its side; upright, 30 × 20
            // stored reads 20 × 30.
            let url = try Fixtures.writeJPEG(width: 30, height: 20, orientation: 6, named: "photo.jpg")
            let jpeg = try Data(contentsOf: url)

            let completed = PNGTranscode.completing(ClipPayload(representations: [PasteboardType.jpeg: jpeg]))

            #expect(completed.data(forType: PasteboardType.jpeg) == jpeg)
            let png = try #require(completed.data(forType: PasteboardType.png))
            let size = try #require(ImageSignature.png.pixelSize(of: png))
            #expect(size.width == 20 && size.height == 30)
        }

        @Test("A PNG already there is kept, and bytes that are no picture gain none")
        func leavesTheRestAlone() {
            let garbage = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
            let both = ClipPayload(representations: [
                PasteboardType.png: Data([1]), PasteboardType.jpeg: garbage,
            ])
            let undecodable = ClipPayload(representations: [PasteboardType.jpeg: garbage])

            #expect(PNGTranscode.completing(both) == both)
            #expect(PNGTranscode.completing(undecodable) == undecodable)
        }

        @Test("A picture declaring more pixels than the budget is not decoded")
        func refusesOverBudget() throws {
            let url = try Fixtures.writeJPEG(width: 30, height: 20, orientation: 1, named: "small.jpg")
            let jpeg = try Data(contentsOf: url)
            #expect(PNGTranscode.png(from: jpeg, pixelBudget: 599) == nil)
            #expect(PNGTranscode.png(from: jpeg, pixelBudget: 600) != nil)
        }
    }
#endif
