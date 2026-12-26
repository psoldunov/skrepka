#if canImport(SwiftData)
    import Foundation
    import SkrepkaTestSupport
    import Testing

    @testable import SkrepkaCore

    /// Exercises the suspension inside the Mac store's capture operation.
    @Suite("Clear during file details", .temporaryFolders)
    struct HistoryClearDetailsTests {
        /// A file awaiting the detail renderer cannot cross a clear boundary.
        /// - Parameter keepingPinned: Whether clear preserves pinned rows.
        @Test(arguments: [true, false])
        @MainActor
        func delayedDetails(keepingPinned: Bool) async throws {
            let store = try HistoryStore(location: nil, retention: .unlimited)
            let file = TemporaryFolders.path("pending.txt")
            try Data("pending".utf8).write(to: file)
            let item = ClipItem(
                kind: .file,
                text: file.lastPathComponent,
                payload: ClipPayload(representations: [PasteboardType.fileURL: Data(file.absoluteString.utf8)]
                ))
            let (entered, continuation) = AsyncStream<Void>.makeStream()
            let release = DispatchSemaphore(value: 0)
            let holding = Task.detached {
                await store.fileCaptureRenderer.holdDetails(continuation, until: release)
            }
            for await _ in entered { break }
            let (started, begin) = AsyncStream<Void>.makeStream()
            let capture = Task {
                begin.yield(())
                return await store.capture(item)
            }
            for await _ in started { break }
            store.clear(keepingPinned: keepingPinned)
            release.signal()
            await holding.value
            #expect(await !capture.value)
            #expect(store.items.isEmpty)
            let later = ClipItem(kind: .text, text: "later", payload: ClipPayload(representations: [:]))
            #expect(await store.capture(later))
            #expect(store.items.map(\.text) == ["later"])
        }
    }

    extension ThumbnailRenderer {
        /// Occupies the real details actor until the test releases it.
        /// - Parameters:
        ///   - entered: Reports that details cannot run yet.
        ///   - release: The test's release signal.
        fileprivate func holdDetails(
            _ entered: AsyncStream<Void>.Continuation, until release: DispatchSemaphore
        ) {
            entered.yield(())
            release.wait()
        }
    }
#endif
