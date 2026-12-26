// AppKit-only: this is the `NSPasteboard` conformance of ``ClipboardSource``.
// Linux gets its own conformances in Phase 5 — two Wayland data-control
// backends and one X11 XFixes backend — so the file is excluded here rather
// than abstracted.
#if canImport(AppKit)

    import AppKit
    import Foundation

    /// The thin AppKit shim between `NSPasteboard` and the pure capture rules.
    ///
    /// `NSPasteboard` carries no `NS_SWIFT_UI_ACTOR` annotation in the macOS 26
    /// SDK (verified against `NSPasteboard.h`), so reading it off the main actor
    /// is sanctioned rather than merely tolerated.
    ///
    /// Polls: macOS declares no clipboard notification, so
    /// ``ClipboardSource/changeNotifications()`` keeps its default of nil and
    /// ``ClipboardWatcher`` runs its timer.
    public struct PasteboardReader: ClipboardSource {
        /// Types Skrepka pulls data for. Reading every declared type would drag in
        /// megabytes of private app formats for no benefit.
        static let interestingTypes: Set<String> = Set(PasteboardType.readOrder)

        public init() {}

        /// Current change counter. Cheap — a single IPC round-trip.
        public func changeCount() -> Int {
            NSPasteboard.general.changeCount
        }

        /// Freezes the general pasteboard into a value.
        ///
        /// Returns ``PasteboardRead/unreadable`` rather than an empty snapshot when
        /// the pasteboard yields no item at all, so a denied read is reportable
        /// instead of silent. The snapshot is dated before the pasteboard is
        /// touched, because asking for its items may block on their owner.
        ///
        /// - Parameter sourceBundleID: The app the copy came from, where known.
        /// - Returns: The snapshot, or `.unreadable`.
        public func read(sourceBundleID: String?) -> PasteboardRead {
            let capturedAt = Date()
            guard
                let snapshot = Self.snapshot(
                    of: NSPasteboard.general.pasteboardItems ?? [],
                    sourceBundleID: sourceBundleID,
                    capturedAt: capturedAt
                )
            else { return .unreadable }
            return .contents(snapshot)
        }

        /// Freezes the supplied items and source app into a snapshot.
        ///
        /// - Parameters:
        ///   - items: The pasteboard's items.
        ///   - sourceBundleID: The app the copy came from, where known.
        ///   - capturedAt: When the read began. The default is evaluated at the
        ///     call, so it too precedes any item's data.
        /// - Returns: The snapshot, or nil when there are no items.
        static func snapshot(
            of items: [NSPasteboardItem], sourceBundleID: String?, capturedAt: Date = Date()
        ) -> PasteboardSnapshot? {
            guard let item = items.first else { return nil }

            let fileURLType = NSPasteboard.PasteboardType(PasteboardType.fileURL)
            let consumedItems = [item] + items.dropFirst().filter { $0.types.contains(fileURLType) }
            let declaredTypes = consumedItems.flatMap(\.types).map(\.rawValue)
            guard !PrivacyMarkers.isRejected(types: declaredTypes) else {
                return PasteboardSnapshot(
                    representations: [:],
                    declaredTypes: declaredTypes,
                    sourceBundleID: sourceBundleID,
                    capturedAt: capturedAt
                )
            }

            var representations: [String: Data] = [:]
            for type in item.types where Self.interestingTypes.contains(type.rawValue) {
                guard let data = item.data(forType: type), !data.isEmpty else { continue }
                representations[type.rawValue] = data
            }

            return PasteboardSnapshot(
                representations: representations,
                declaredTypes: declaredTypes,
                fileURLs: Self.fileURLs(in: consumedItems),
                sourceBundleID: sourceBundleID,
                capturedAt: capturedAt
            )
        }

        /// The file URL every item on the pasteboard points at.
        ///
        /// Reading past the first item is what makes a copy of several files one
        /// entry that knows it holds several — the first item is the only one the
        /// payload keeps. One string per item and no bytes off disk, so the
        /// watcher's tick pays a cheap IPC round trip per file rather than a read.
        ///
        /// Items carrying no file URL are skipped rather than counted, so a copy
        /// that mixes a file with something else does not claim a file it has not
        /// got. A URL string that will not parse as a file URL is skipped for the
        /// same reason — any app may put anything under that type.
        static func fileURLs(in items: [NSPasteboardItem]) -> [URL] {
            let fileURLType = NSPasteboard.PasteboardType(PasteboardType.fileURL)
            return items.compactMap { item in
                guard let string = item.string(forType: fileURLType),
                    let url = URL(string: string), url.isFileURL
                else { return nil }
                return url
            }
        }

        /// The system's current policy for programmatic reads of the general
        /// pasteboard. Reading the policy does not itself count as an access.
        public func accessBehavior() -> PasteboardAccess {
            PasteboardAccess(NSPasteboard.general.accessBehavior)
        }

        /// Writes a marker and reads it straight back, which is what provokes the
        /// system's pasteboard access alert on a first run.
        ///
        /// The marker is Skrepka's own content, so nothing of the user's is read
        /// to provoke the prompt. Call it through
        /// ``ClipboardWatcher/makeOwnWrite(_:)``, or the marker is captured.
        ///
        /// - Returns: the change count the marker left, and whether it came back
        ///   intact — direct proof that programmatic reads are allowed. The
        ///   policy cannot answer this: an "Allow Once" leaves `accessBehavior`
        ///   reporting `.ask`.
        public func probeAccess() -> (changeCount: Int?, answer: Bool) {
            let marker = "Skrepka is ready"
            let pasteboard = NSPasteboard.general
            let changeCount = pasteboard.clearContents()
            pasteboard.setString(marker, forType: .string)
            return (changeCount, pasteboard.pasteboardItems?.first?.string(forType: .string) == marker)
        }
    }

#endif
