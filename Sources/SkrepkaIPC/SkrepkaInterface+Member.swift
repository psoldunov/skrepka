extension SkrepkaInterface {
    /// Every member this build exports, spelled once.
    package enum Member {
        /// The only member whose signature is guaranteed for the
        /// life of the bus name, because it is what a client calls to find out
        /// what else it may call.
        package static let interfaceVersion = BusOperation(
            "InterfaceVersion",
            .empty,
            mayWait: false,
            reply: .number("version")
        )

        /// ``HistoryDocument`` as JSON, newest first with
        /// pinned entries hoisted. `limit` of 0 means every entry.
        package static let history = BusOperation(
            "History",
            .number("limit"),
            mayWait: false,
            reply: .json("history", HistoryDocument.self)
        )

        /// Puts one entry on the clipboard.
        /// ``ActionDocument`` as JSON. See ``ClipSelector``.
        package static let copy = BusOperation(
            "Copy",
            .selector,
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Records a clip this daemon could not observe —
        /// the GNOME path, where Mutter implements no data-control protocol and
        /// the Shell extension is the only thing that can see a copy happen.
        /// Takes ``SubmitRequest``, answers ``ActionDocument``.
        package static let submit = BusOperation(
            "Submit",
            .json("clip", SubmitRequest.self),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Registers or refreshes the GNOME Shell extension
        /// while `active` is true, and removes its registration when false.
        /// ``ActionDocument`` as JSON. Since version 6.
        package static let setShellExtensionActive = BusOperation(
            "SetShellExtensionActive",
            .flag("active"),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// ``PeersDocument`` as JSON.
        package static let peers = BusOperation(
            "Peers",
            .empty,
            mayWait: false,
            reply: .json("peers", PeersDocument.self)
        )

        /// ``DiagnosticsDocument`` as JSON — what `skrepka doctor`
        /// prints and what the Phase 7 status pane will read.
        package static let diagnostics = BusOperation(
            "Diagnostics",
            .empty,
            mayWait: false,
            reply: .json("diagnostics", DiagnosticsDocument.self)
        )

        /// Opens the pairing listener for `seconds`, and
        /// advertises its port. Answers ``PairingWindowDocument``.
        package static let openPairing = BusOperation(
            "OpenPairing",
            .number("seconds"),
            mayWait: true,
            reply: .json("window", PairingWindowDocument.self)
        )

        /// Closes it early. Idempotent.
        package static let closePairing = BusOperation(
            "ClosePairing",
            .empty,
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Dials a discovered peer and runs pairing up
        /// to the point a human has to compare words. Answers
        /// ``PairingProposalDocument``; the caller then calls
        /// ``confirmPairing``.
        package static let pairWith = BusOperation(
            "PairWith",
            .text("fingerprint"),
            mayWait: true,
            reply: .json("proposal", PairingProposalDocument.self)
        )

        /// Answers a proposal — either one
        /// ``pairWith`` returned, or one that arrived on the
        /// ``Signal/pairingRequested`` signal.
        package static let confirmPairing = BusOperation(
            "ConfirmPairing",
            BusBody.text("deviceId").followed(by: .flag("accept")),
            mayWait: true,
            reply: .json("result", ActionDocument.self)
        )

        /// Forgets a paired device.
        package static let unpair = BusOperation(
            "Unpair",
            .text("fingerprint"),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Records whether what is copied here
        /// goes straight to one paired device's clipboard. `device` names it
        /// the way ``unpair`` does — a fingerprint, or a prefix of the device
        /// ID that matches exactly one paired device. `choice` is one of
        /// ``PeerDocument/LivePushChoiceName``; anything else is refused as an
        /// invalid argument. Answers ``ActionDocument``. Since version 2.
        package static let setLivePush = BusOperation(
            "SetLivePush",
            BusBody.text("device").followed(by: .text("choice")),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Exchanges indexes with every live peer now rather than on
        /// the timer. ``ActionDocument``.
        package static let syncNow = BusOperation(
            "SyncNow",
            .empty,
            mayWait: true,
            reply: .json("result", ActionDocument.self)
        )

        /// ``HistoryDocument`` holding the entries
        /// that match `query`, best match first — `Matcher`'s ranking, run over
        /// the full text the daemon holds rather than the one-line previews a
        /// client has. `total` counts every match; `limit` of 0 means all of
        /// them. A blank query answers what ``history`` answers. Since
        /// version 3.
        package static let search = BusOperation(
            "Search",
            BusBody.text("query").followed(by: .number("limit")),
            mayWait: false,
            reply: .json("history", HistoryDocument.self)
        )

        /// ``copy``, in a chosen style: `style`
        /// is a ``CopyStyle`` wire name, and `plain` writes the entry's text
        /// alone so the app it lands in cannot pick up its formatting. Anything
        /// else is refused as an invalid argument. ``ActionDocument``. Since
        /// version 3.
        package static let copyAs = BusOperation(
            "CopyAs",
            BusBody.selector.followed(by: .copyStyle),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Pins or unpins one entry, and the
        /// change reaches paired devices the way a pin made on a Mac does.
        /// Idempotent: pinning a pinned entry succeeds and changes nothing.
        /// ``ActionDocument``. Since version 3.
        package static let setPinned = BusOperation(
            "SetPinned",
            BusBody.selector.followed(by: .flag("pinned")),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Deletes one entry, and records the deletion so
        /// a paired device does not bring it back. ``ActionDocument``. Since
        /// version 3.
        package static let delete = BusOperation(
            "Delete",
            .selector,
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// Deletes every entry — every unpinned one when
        /// `keepPinned` is true. Recorded for peers like ``delete``.
        /// ``ActionDocument``. Since version 3.
        package static let clear = BusOperation(
            "Clear",
            .flag("keepPinned"),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// The picture an entry holds, for a
        /// client to draw a thumbnail from. ``PreviewDocument`` as JSON, the
        /// bytes base64-encoded. `maxBytes` is capped at
        /// ``PreviewDocument/defaultByteLimit``: 0 uses that cap, and a larger
        /// value is clamped to it. An entry over the resulting limit or holding no
        /// picture answers a document with no data and a sentence saying why.
        /// Since version 3.
        package static let preview = BusOperation(
            "Preview",
            BusBody.selector.followed(by: .number("maxBytes")),
            mayWait: true,
            reply: .json("preview", PreviewDocument.self)
        )

        /// The picture of one file in
        /// a copied selection, for a client to draw the stack a multi-file row
        /// shows. The zero-based `index` follows the copied selection for local
        /// entries and the held file bundle for entries from a peer. Bundles
        /// omit folders and unreadable files, so positions can differ from the
        /// original selection. ``PreviewDocument`` as JSON, capped and
        /// clamped like ``preview``. A file that is not a picture, an index
        /// past the selection, bundle or ``FileSelection/maximumStackedIcons``,
        /// a concealed entry, or a file this device does not hold answers a
        /// document with no data and a sentence saying why. Since version 7.
        package static let previewLayer = BusOperation(
            "PreviewLayer",
            BusBody.selector.followed(
                by: BusBody.number("index").followed(by: .number("maxBytes"))),
            mayWait: true,
            reply: .json("preview", PreviewDocument.self)
        )

        /// ``SettingsDocument`` as JSON: retention, the sync switch,
        /// the history's figures and the markers that are always protected.
        /// Since version 4.
        package static let settings = BusOperation(
            "Settings",
            .empty,
            mayWait: false,
            reply: .json("settings", SettingsDocument.self)
        )

        /// Takes ``SettingsPatch`` as JSON and changes only
        /// what it names. A lower retention limit applies at once, not at the
        /// next copy; turning sync off withdraws this device from the network.
        /// Answers ``ActionDocument``; a limit out of range is `ok: false`,
        /// JSON that is not a patch is an invalid-argument error. Since
        /// version 4.
        package static let setSettings = BusOperation(
            "SetSettings",
            .json("patch", SettingsPatch.self),
            mayWait: false,
            reply: .json("result", ActionDocument.self)
        )

        /// ``TransfersDocument`` as JSON: every entry whose bytes
        /// are arriving from a peer right now, for a picker that opens midway
        /// through one. ``Signal/transfersChanged`` carries every change after
        /// that. Since version 5.
        package static let transfers = BusOperation(
            "Transfers",
            .empty,
            mayWait: false,
            reply: .json("transfers", TransfersDocument.self)
        )
    }
}
