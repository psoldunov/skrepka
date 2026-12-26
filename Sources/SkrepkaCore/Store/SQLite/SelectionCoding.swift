// Raw SQLite is the Linux persistence engine (D-3); macOS never resolves the
// CSQLite target, so every file in this directory is fenced to Linux.
#if os(Linux)

    import Foundation

    /// The list of file URLs a clip holds, as a blob and back.
    ///
    /// SwiftData stores `[String]?` on `ClipRecord` itself; SQLite has no array
    /// type, so the property is one blob here. A binary property list, not JSON,
    /// for the reason ``ClipRecordMapping`` uses one for the payload.
    ///
    /// Nil in, nil out, on both sides. A `NULL` column means what a `nil`
    /// property means on the other engine — "this row predates the column" — and
    /// an empty list is a different fact that neither store writes.
    enum SelectionCoding {
        /// Encodes the absolute URL strings of the files a row holds.
        ///
        /// - Parameter fileURLStrings: The strings, or nil.
        /// - Returns: The blob, or nil when there are no strings.
        /// - Throws: The encoder's error.
        static func encode(fileURLStrings: [String]?) throws -> Data? {
            guard let fileURLStrings else { return nil }
            return try encoder().encode(fileURLStrings)
        }

        static func decodeFileURLStrings(_ data: Data?) throws -> [String]? {
            guard let data, !data.isEmpty else { return nil }
            return try PropertyListDecoder().decode([String].self, from: data)
        }

        private static func encoder() -> PropertyListEncoder {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            return encoder
        }
    }

#endif
