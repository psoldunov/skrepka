import CX11
import Foundation
import Testing

@testable import SkrepkaLinuxPlatform

/// The `MULTIPLE` target, against the real owner.
///
/// Split from ``X11BackendTests`` because it needs a third party neither of
/// those tests has: ``XMultipleRequestor``, a direct Xlib client. `xclip`
/// converts one target per invocation and never issues a `MULTIPLE`, so
/// `advertisesRequiredTargets` can only prove the atom is *listed*. The
/// pair-rewriting in ``XClipboardSession``'s handler — the part with behaviour
/// in it — needs a requestor that asks.
@Suite("X11 MULTIPLE", .serialized, .enabled(if: HeadlessSession.isAvailable(.xvfb)))
struct X11MultipleTests {
    /// ICCCM §2.6.2: "if the owner fails to convert the target named by an atom
    /// in the MULTIPLE property, it should replace that atom in the property
    /// with None." Both halves are asserted — the conversion that worked put
    /// its bytes where it was told, and the one that could not was marked as
    /// refused rather than silently left pointing at an empty property.
    @Test("an unservable pair in a MULTIPLE request comes back as None")
    func rewritesUnservablePairToNone() async throws {
        try await BackendHarness.withX11("multiple") { session, reader in
            let displayName = try #require(session.x11Display)
            try await assertMultiple(on: reader, session: session, displayName: displayName)
        }
    }

    /// The body of the test, split out so neither half carries both the
    /// lifecycle and the assertions.
    ///
    /// Ownership is not instant, the set being queued for the session's own
    /// loop, so another application pasting the bytes back is awaited first. A
    /// `MULTIPLE` that partly succeeded is still answered with the request
    /// property, not with None: the refusal is per pair.
    ///
    /// - Parameters:
    ///   - reader: The running selection owner.
    ///   - session: The X server both clients are on.
    ///   - displayName: The server's display, for the requestor.
    private func assertMultiple(
        on reader: XFixesReader,
        session: HeadlessSession,
        displayName: String
    ) async throws {
        let payload = Data("multiple works".utf8)
        await reader.setSelection(["UTF8_STRING": payload], as: .copy)
        try #require(
            await BackendHarness.pasteUntil("multiple works", from: session) == "multiple works")

        let requestor = try XMultipleRequestor(displayName: displayName)
        let outcome = try requestor.requestMultiple(
            servedTarget: requestor.atom(named: "UTF8_STRING"),
            unservableTarget: requestor.atom(named: XMultipleRequestor.unservableTargetName)
        )

        #expect(outcome.repliedProperty != X11.none)
        #expect(outcome.pairs.count == 4)
        #expect(outcome.servedPropertyAtom == requestor.servedProperty)
        #expect(outcome.servedBytes == payload)
        #expect(outcome.unservedPropertyAtom == X11.none)
    }
}
