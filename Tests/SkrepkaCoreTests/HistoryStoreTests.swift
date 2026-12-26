// Exercises the SwiftData store. Not recreated for Linux: HistoryStoringTests covers every
// conformance. What the off-actor detail pass puts on a row is in HistoryStoreDetailsTests.
#if canImport(SwiftData)

    import Foundation
    import Testing

    @testable import SkrepkaCore

    @Suite("History store")
    @MainActor
    struct HistoryStoreTests {
        /// Opens an in-memory store.
        ///
        /// - Parameter retention: The store's limits.
        /// - Returns: The store.
        /// - Throws: The store's opening error.
        private func makeStore(retention: RetentionPolicy = .unlimited) throws -> HistoryStore {
            try HistoryStore(location: nil, retention: retention)
        }

        /// Builds a copy with a plain-text payload.
        ///
        /// - Parameters:
        ///   - text: The copied text.
        ///   - kind: The entry's kind.
        ///   - date: When it was copied.
        /// - Returns: The item.
        private func item(
            _ text: String,
            kind: ClipKind = .text,
            at date: Date = Date()
        ) -> ClipItem {
            ClipItem(
                kind: kind,
                text: text,
                payload: ClipPayload(representations: [PasteboardType.string: Data(text.utf8)]),
                createdAt: date
            )
        }

        @Test("Payloads survive a round trip through the store")
        func payloadRoundTrip() async throws {
            let store = try makeStore()
            let payload = ClipPayload(representations: [
                PasteboardType.string: Data("plain".utf8),
                PasteboardType.rtf: Data("{\\rtf1 styled}".utf8),
            ])
            let captured = ClipItem(kind: .richText, text: "plain", payload: payload)
            await store.capture(captured)

            let id = try #require(store.items.first?.id)
            let loaded = try #require(store.contents(for: id))
            #expect(loaded.payload == payload)
        }

        @Test("Pinning hoists an entry to the top and survives newer captures")
        func pinningHoists() async throws {
            let store = try makeStore()
            await store.capture(item("old", at: Date(timeIntervalSince1970: 1000)))
            await store.capture(item("new", at: Date(timeIntervalSince1970: 2000)))
            #expect(store.items.first?.text == "new")

            let oldID = try #require(store.items.first(where: { $0.text == "old" })?.id)
            store.togglePin(oldID)
            #expect(store.items.first?.text == "old")
            #expect(store.items.first?.isPinned == true)

            store.togglePin(oldID)
            #expect(store.items.first?.text == "new")
        }

        @Test("Deleting removes just that entry")
        func deletesEntry() async throws {
            let store = try makeStore()
            await store.capture(item("keep"))
            await store.capture(item("drop"))
            let id = try #require(store.items.first(where: { $0.text == "drop" })?.id)
            store.delete(id)
            #expect(store.items.map(\.text) == ["keep"])
        }

        @Test("Clear spares pinned entries by default")
        func clearKeepsPinned() async throws {
            let store = try makeStore()
            await store.capture(item("pinned"))
            let pinnedID = try #require(store.items.first?.id)
            store.togglePin(pinnedID)
            await store.capture(item("transient"))

            store.clear()
            #expect(store.items.map(\.text) == ["pinned"])

            store.clear(keepingPinned: false)
            #expect(store.items.isEmpty)
        }

        @Test("Tightening retention evicts immediately")
        func retentionAppliesOnChange() async throws {
            let store = try makeStore()
            for index in 0..<4 {
                await store.capture(
                    item("entry \(index)", at: Date(timeIntervalSince1970: 1000 + Double(index))))
            }
            #expect(store.items.count == 4)
            store.retention = RetentionPolicy(maximumItems: 1, maximumAge: nil)
            #expect(store.items.map(\.text) == ["entry 3"])
        }
    }

#endif
