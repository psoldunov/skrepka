import Foundation
import SkrepkaCore
import Testing

@testable import SkrepkaLinuxPlatform

/// The KDE password-manager hint against live servers, when it is offered
/// beside text and its value does or does not arrive.
///
/// The owner is a second Skrepka reader, the one exception to using outside
/// tools: neither `wl-copy` nor `xclip` can offer two targets at once. It serves
/// an empty hint for the lost transfer, which reaches the observer exactly as a
/// refused or abandoned one does — no value.
enum SecretHintCase {
    static let text = "correct horse"

    /// The hint's bytes, and whether the text beside it may be stored.
    static let arguments: [(hint: String, isStored: Bool)] = [("", false), ("public", true)]

    /// What the capture rules make of a clipboard `owner` takes, holding the
    /// text under `textTarget` and `hint` under the KDE hint, as `observer` read
    /// it. Starts and stops `owner`; nil when no change reached `observer`.
    static func decision(
        offering hint: String,
        beside textTarget: String,
        from owner: some ClipboardSession,
        to observer: some ClipboardSession
    ) async throws -> CaptureDecision? {
        try await owner.start()
        let before = await observer.changeCount()
        await owner.setSelection(
            [textTarget: Data(text.utf8), PrivacyMarkers.kdePasswordManagerHint: Data(hint.utf8)],
            as: .copy
        )
        let changed = await BackendHarness.waitForChange(past: before, on: observer, timeout: .seconds(10))
        let read = await observer.read(sourceBundleID: nil)
        await owner.stop()
        guard changed != nil, case .contents(let snapshot) = read else { return nil }
        return CaptureRules().decide(snapshot)
    }
}

extension WaylandBackendTests {
    /// Checks the capture decision for the offered hint and text.
    @Test("empty KDE hints reject capture and public hints allow it", arguments: SecretHintCase.arguments)
    func resolvesSecretHint(hint: String, isStored: Bool) async throws {
        try await BackendHarness.withWayland("hint-\(isStored)") { session, observer in
            let decision = try #require(
                await SecretHintCase.decision(
                    offering: hint,
                    beside: "text/plain;charset=utf-8",
                    from: DataControlReader(.wlrDataControl, displayName: session.waylandSocketPath),
                    to: observer
                ))
            if isStored {
                #expect(decision.item?.text == SecretHintCase.text)
            } else {
                #expect(decision == .rejectedPrivacyMarker)
            }
        }
    }
}

extension X11BackendTests {
    /// Checks the capture decision for the offered hint and text.
    @Test("empty KDE hints reject capture and public hints allow it", arguments: SecretHintCase.arguments)
    func resolvesSecretHint(hint: String, isStored: Bool) async throws {
        try await BackendHarness.withX11("hint-\(isStored)") { session, observer in
            let decision = try #require(
                await SecretHintCase.decision(
                    offering: hint,
                    beside: "UTF8_STRING",
                    from: XFixesReader(displayName: session.x11Display),
                    to: observer
                ))
            if isStored {
                #expect(decision.item?.text == SecretHintCase.text)
            } else {
                #expect(decision == .rejectedPrivacyMarker)
            }
        }
    }
}
