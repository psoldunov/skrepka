import AppKit

/// The modal alerts Skrepka puts in front of the user.
///
/// Gathered here so the wording lives together and the coordinator is left
/// deciding *whether* to ask rather than how to phrase it. Every one activates
/// first: Skrepka is LSUIElement, so an alert from a background accessory app
/// can otherwise open behind whatever the user was doing.
@MainActor
enum UserAlert {
    /// Explains why an entry was not pasted, and offers Accessibility settings
    /// only while that permission is missing.
    ///
    /// - Parameter reason: what went wrong, worded for the user.
    ///
    /// - Returns: true when the user asked to open Accessibility settings.
    static func confirmOpeningAccessibilitySettings(reason: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Not pasted"
        alert.informativeText = reason
        alert.alertStyle = .informational
        let offersSettings = !AccessibilityPermission.isTrusted
        if offersSettings { alert.addButton(withTitle: "Open Accessibility Settings") }
        alert.addButton(withTitle: "OK")
        return run(alert) && offersSettings
    }

    /// - Returns: true when the user confirmed the clear.
    static func confirmClearingHistory() -> Bool {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "Pinned entries are kept. This cannot be undone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Clear")
        alert.addButton(withTitle: "Cancel")
        return run(alert)
    }

    private static func run(_ alert: NSAlert) -> Bool {
        NSApp.activate()
        // Both of these can be asked for while the settings window is open, and
        // that window floats — see ``AppModalWindow`` for what an alert left at
        // its own level does underneath one.
        AppModalWindow.liftAboveFloatingPanels(alert.window)
        return alert.runModal() == .alertFirstButtonReturn
    }
}
