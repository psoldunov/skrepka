// `RepresentationIndex` encodes a column only the SwiftData store has, so this
// is the only place it can be exercised.
#if canImport(SwiftData)

    import Foundation
    import SkrepkaSync
    import Testing

    @testable import SkrepkaCore

    @Suite("History store mapping")
    @MainActor
    struct HistoryStorePairingTests {
        @Test("An empty representation index encodes and decodes as empty")
        func representationIndexHandlesEmptyData() throws {
            #expect(try RepresentationIndex.decode(Data()).isEmpty)
            #expect(try RepresentationIndex.decode(RepresentationIndex.encode([:])).isEmpty)
        }
    }

#endif
