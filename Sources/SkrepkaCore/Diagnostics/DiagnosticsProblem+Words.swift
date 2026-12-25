extension DiagnosticsProblem {
    /// A few words naming the problem: a menu bar row, a settings row's title.
    public var headline: String {
        switch self {
        case .storageUnavailable: "History is not being saved"
        case .storageUnreadable: "History can't be read"
        case .clipboardSessionUnsupported: "This session can't be watched"
        case .clipboardNeedsShellExtension: "GNOME needs the Skrepka extension"
        case .clipboardNotWatched: "The clipboard is not being watched"
        case .clipboardAccessDenied: "Skrepka can't read the clipboard"
        case .waylandCopiesUnseen: "Copies from Wayland apps are missed"
        case .accessibilityMissing: "Paste-back needs Accessibility"
        case .localNetworkDenied: "Skrepka can't use the local network"
        case .networkUnseen: "Other devices can't be found"
        case .notPublished, .notVisible: "Other devices can't find this one"
        case .listenerFailed: "Other devices can't connect"
        case .rosterUnreadable: "Paired devices can't be read"
        case .oneSidedPairing(let name, _): "Pairing with \(name) did not finish"
        case .pairingRefused(let name): "\(name) no longer accepts this device"
        case .peersSilent: "Paired devices can't connect back"
        case .portTaken(_, let wanted, _): "Port \(wanted) is taken"
        case .peersAbsent(let names): names.count == 1 ? "A paired device is away" : "Paired devices are away"
        case .clockNotSet: "This device's clock may be wrong"
        }
    }

    /// What is wrong and what it costs, in a sentence.
    public var summary: String {
        switch self {
        case .storageUnavailable:
            "Skrepka could not open its history database, so nothing is being saved."
        case .storageUnreadable:
            "Skrepka could not read its history database."
        case .clipboardSessionUnsupported:
            """
            This desktop session offers no way for a background app to watch the clipboard, \
            so nothing is being recorded.
            """
        case .clipboardNeedsShellExtension:
            """
            GNOME does not let a background app watch the clipboard, so nothing is being \
            recorded until the Skrepka Shell extension is installed.
            """
        case .clipboardNotWatched:
            "Skrepka has not started watching the clipboard, so nothing is being recorded."
        case .clipboardAccessDenied:
            "Skrepka is not allowed to read the clipboard, so nothing is being recorded."
        case .waylandCopiesUnseen:
            """
            Skrepka reads the clipboard through XWayland, which never shows it what native \
            Wayland apps copy.
            """
        case .accessibilityMissing:
            "Accessibility permission is not granted, so Skrepka can only copy."
        case .localNetworkDenied:
            "Skrepka needs access to your local network to find the devices you pair with."
        case .networkUnseen:
            "Skrepka cannot see the local network, so it cannot find other devices."
        case .notPublished, .notVisible:
            "This device is not published on the local network, so other devices cannot find it."
        case .listenerFailed:
            "Skrepka could not open a port for other devices to connect to."
        case .rosterUnreadable:
            "Skrepka could not read the devices you have paired with, so none of them can sync."
        case .oneSidedPairing(let name, _):
            "\(name) may list this device as paired, but this device did not save the pairing."
        case .pairingRefused(let name):
            "\(name) has repeatedly refused this device’s secure connection. It may have removed the pairing."
        case .peersSilent(let names, _):
            """
            Not connecting back: \(names.joined(separator: ", ")). What is copied there reaches \
            this device late, and never its clipboard.
            """
        case .portTaken(let use, let wanted, let bound):
            """
            Another program holds TCP port \(wanted), so Skrepka uses \(bound) for \(use). A \
            firewall rule for \(wanted) does not cover it.
            """
        case .peersAbsent(let names):
            "Paired but not on this network right now: \(names.joined(separator: ", "))."
        case .clockNotSet:
            """
            No time server has set this device's clock. Pins may not sync, and other devices \
            may refuse what is copied here.
            """
        }
    }

    /// What to do about it. Names each System Settings pane exactly once, so the
    /// wording cannot drift between the surfaces that send the user there.
    public var remedy: String {
        switch self {
        case .storageUnavailable:
            "Check that Skrepka can write to its Application Support folder, then relaunch it."
        case .storageUnreadable:
            "Check that the disk is not full, then restart Skrepka."
        case .clipboardSessionUnsupported:
            """
            Log in to a session that supports clipboard managers — most Wayland compositors \
            and any X11 session do — or run Skrepka under X11.
            """
        case .clipboardNeedsShellExtension:
            """
            Install the Skrepka GNOME Shell extension, or log in to the X11 session \
            from the login screen.
            """
        case .clipboardNotWatched:
            "Check again in a minute. If this stays, include `skrepka doctor --json` in a bug report."
        case .clipboardAccessDenied:
            "Set Skrepka to Allow in Privacy & Security ▸ Pasteboard."
        case .waylandCopiesUnseen:
            "Turn on the Skrepka GNOME Shell extension."
        case .accessibilityMissing:
            "Grant Skrepka Accessibility permission to let it paste for you."
        case .localNetworkDenied:
            "Allow it in System Settings ▸ Privacy & Security ▸ Local Network."
        case .networkUnseen:
            "Check that this device is on a network. Skrepka tries again by itself."
        case .notPublished(_, willRetry: true):
            "Skrepka tries again by itself."
        case .notPublished, .listenerFailed:
            "Turn sharing off and on again to retry."
        case .notVisible:
            "A firewall here is the usual cause: allow UDP 5353."
        case .rosterUnreadable:
            "Restart Skrepka to try again."
        case .oneSidedPairing(_, clearedBy: nil):
            "Pair again, or unpair this device there."
        case .oneSidedPairing(_, let command?):
            "Pair again, or unpair this device there and run `\(command)` here."
        case .pairingRefused(let name):
            "Pair the devices again, or remove \(name) from paired devices."
        case .peersSilent(_, let remedy):
            "A firewall here is the usual cause. \(remedy)"
        case .portTaken(_, let wanted, _):
            "Stop that program (`ss -ltnp 'sport = :\(wanted)'` names it), then restart skrepkad."
        case .peersAbsent:
            "Wake them, or connect them to the same network."
        case .clockNotSet:
            "Turn on time synchronisation: `sudo timedatectl set-ntp true`."
        }
    }
}
