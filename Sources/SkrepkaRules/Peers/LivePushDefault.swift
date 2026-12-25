/// Whether live clipboard push is on for a pair of platforms when nobody has
/// said otherwise, and *why* — a switch that is off without a reason reads as
/// broken.
public enum LivePushDefault: String, Sendable, Hashable, CaseIterable {
    /// Two different systems, or two Linux machines: live push is the point of
    /// pairing them.
    case on

    /// Universal Clipboard already carries the live clipboard between two Apple
    /// devices, and two systems owning one pasteboard race.
    case offBetweenAppleDevices

    /// Nothing says what the other device runs yet, or it runs something this
    /// build has never heard of — more likely a future Apple device than a
    /// future Linux one, so off is the guess that costs a flipped switch rather
    /// than a pasteboard collision.
    case offForUnrecognisedPlatform

    public var isOn: Bool { self == .on }

    /// The sentence beside the "Live clipboard" switch.
    ///
    /// - Parameter isChosen: whether the user set the switch, which makes the
    ///   default beside the point.
    public func explanation(isOn: Bool, isChosen: Bool) -> String {
        if isOn { return "What you copy here goes straight to this device's clipboard." }
        if isChosen { return "Only history is shared with this device." }
        return switch self {
        case .on:
            "Off. History is still shared."
        case .offBetweenAppleDevices:
            """
            Off by default — Universal Clipboard already does this between two \
            Apple devices. History is still shared.
            """
        case .offForUnrecognisedPlatform:
            "Off until Skrepka knows what system this device runs. History is still shared."
        }
    }
}
