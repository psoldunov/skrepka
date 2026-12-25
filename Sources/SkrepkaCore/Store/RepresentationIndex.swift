// The index column of the SwiftData ClipRecord, so it belongs to that
// conformance. The Linux SQLite store keeps byte counts on each representation
// row instead (D-9).
#if canImport(SwiftData)

    import Foundation

    /// Which representations a clip carries and how many bytes each one is —
    /// denormalised out of the payload so a row can be described without measuring it.
    ///
    /// It exists for ``HistoryStore/syncIndex(since:)``, which has to report exactly
    /// this. The only other place the *sizes* live is inside `ClipRecord.payloadData`,
    /// which is `@Attribute(.externalStorage)`: measuring a 500-item offer from there
    /// would mean 500 external reads and 500 property-list decodes to produce a few
    /// kilobytes of metadata.
    ///
    /// ``ClipRecord/representationIndex`` tracks what was offered;
    /// ``ClipRecord/heldRepresentationIndex`` tracks the bytes available to serve.
    ///
    /// Keys are the *platform's own* representation names — macOS pasteboard type
    /// raw values — not the canonical media types the wire carries. Mapping to the
    /// wire vocabulary is `RepresentationKeyMap`'s job, and it needs the origin key to
    /// keep a Mac↔Mac round trip lossless. See `RepresentationKey.origin`.
    ///
    /// Binary property list, matching ``ClipRecordMapping``: the index is written in
    /// the same transaction as the payload it describes, and two encodings for two
    /// halves of one row is a difference with no reason behind it.
    enum RepresentationIndex {
        private static let encoder: PropertyListEncoder = {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            return encoder
        }()

        /// Byte count per representation, keyed by pasteboard type raw value.
        static func make(from payload: ClipPayload) -> [String: Int] {
            payload.representations.mapValues(\.count)
        }

        static func encode(_ index: [String: Int]) throws -> Data {
            try encoder.encode(index)
        }

        /// Empty data decodes to an empty index rather than throwing — a row with no
        /// representations is a legitimate shape, not a corrupt one.
        static func decode(_ data: Data) throws -> [String: Int] {
            guard !data.isEmpty else { return [:] }
            return try PropertyListDecoder().decode([String: Int].self, from: data)
        }
    }

#endif
