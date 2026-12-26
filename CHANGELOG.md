# Changelog

Every released version, newest first. Dates are the day the release was
published. Each heading links to the tag it was cut from; the
[releases page](https://github.com/psoldunov/skrepka/releases) carries the same
notes alongside the notarized Mac app for that version — `Skrepka.zip` up to
0.2.1, `skrepka-macos-universal.zip` and `.dmg` from 0.3.0 — and, from 0.2.0,
the Linux tarballs with their checksums, from 0.3.0 also a `.deb` and an
`.rpm`.

Skrepka has no in-app updater, so `brew upgrade --cask skrepka` — or a fresh
download — is the whole update path on a Mac. On Linux it is re-running
`install.sh`, installing the next release's package, `dnf upgrade` from COPR on
Fedora, `pacstall -Up` with Pacstall, or `nix flake update`.

## [0.5.2](https://github.com/psoldunov/skrepka/releases/tag/v0.5.2) — 2026-12-26

Copying, searching, pasting and pairing behave correctly in a number of cases
where they did not, and both platforms now describe a paired device in the same
words.

### Fixed

- **The Linux picker refreshes when a paired device changes existing history.**
  Deletions, pin changes, repeat copies and arriving file contents now update
  the list and previews.
- **Clearing history also drops file copies still being read.** Files copied
  before the clear no longer reappear afterwards or reach paired devices.
- **Unpinning an older entry stays unpinned on paired devices.** History limits
  keep a recent pin change long enough to sync instead of restoring an old pin.
- **Pairing again restores clipboard sharing immediately.** Returning devices
  also reconnect without waiting out an old retry delay.
- **Diagnostics warn when a paired device repeatedly refuses this device.**
  Pair the devices again, or remove the pairing.
- **Synced history respects this device's item and age limits.** Older entries
  that would be discarded are skipped before their data is fetched. Pinned
  entries still sync, and raising a limit lets older entries arrive again.
- **A clipboard push being prepared when its sender is unpaired stays cancelled**
  even if the devices pair again before preparation finishes.
- **Linux capture recovers when its display starts late or restarts.** Skrepka
  keeps trying, and diagnostics name a display that is not answering.
- **Copying in another Linux app takes precedence over a pick still being
  prepared.** Skrepka's own earlier writes do not cancel the next pick. On
  GNOME, pasting plain text or receiving a peer's clipboard no longer creates
  an extra history entry or sends it back to peers.
- **Pairing no longer holds up the Linux daemon's other clients.** History,
  diagnostics and Settings remain available while a pairing waits.
- **Piping the CLI into `head` ends quietly** when the reader closes the pipe.
- **`skrepka --version` and `skrepka version` show the installed version**
  without connecting to the daemon.
- **Raising the file sync limit does not read files copied under a lower
  limit** while those copies were waiting to be prepared.
- **Devices keep trying to become visible while sharing is on.** A Linux device
  also chooses another service name when Avahi already holds its name locally.
- **A record that disappears just after publishing no longer retries every
  second.** Retries slow down until the record stays up.
- **Linux reports when Avahi stops**, and resumes discovery when it returns.
- **A pairing window closed just after opening no longer stays open on Linux
  peers** for minutes.
- **Searching on Linux selects the top result.** The picker kept the row that
  was selected before the search, so Return pasted that one.
- **The right-click menu in the Linux picker works.** Clicking Pin, Copy as
  Plain Text or Delete did nothing. Anything copied or synced while the menu was
  open also closed it, and after that a click outside the picker no longer
  closed the picker.
- **Pictures past the twentieth row of the Linux picker load as you scroll.**
- **A file of just under a megabyte reads "1 MB" in the Linux picker**, not
  "1000 KB".
- **A copy of several files shows the right icon in the Linux picker** when the
  first file's name has a comma in it.
- **On GNOME, clicking the empty desktop closes the picker.** It used to stay
  open.
- **The Linux picker and Settings are dark under a theme such as `Breeze-Dark`**
  when the desktop states no light or dark preference. A capital D in the
  theme's name used to make them light.
- **On GNOME, the shortcut and the tray give the picker the keyboard even when
  GNOME is set not to focus new windows.**
- **Closing Settings on Linux no longer refuses a pairing made with
  `skrepka pair`** with a device whose earlier pairing request had ended.
- **Launch at login works on Linux from a folder whose name has a `$`, a `%`, a
  quote, a backtick or a backslash in it.** If you already turned it on from
  such a folder, turn it off, delete
  `~/.config/autostart/dev.soldunov.Skrepka.App.desktop`, and turn it on again.
- **Screen readers hear when the Linux shortcut stops connecting.** They kept
  announcing "Connecting…" after Settings had changed to "Not set" or
  "Unavailable".
- **`skrepka` no longer prints D-Bus library warnings into your terminal.**
- **A history limit of one reads "1 item" in Settings**, not "1 items".
- **On Linux, a history that cannot be read no longer looks empty** in Settings
  and `skrepka config`. The figures show as unknown, and you can still change the
  settings.
- **The Linux app no longer fails an action because its connection to the daemon
  was being replaced at that moment.**
- **The selection in the Mac picker stays on its entry** when the list changes
  underneath it.
- **A Mac that nobody copies on still removes old entries.** The age limit was
  applied only after a copy or a change in Settings. Both platforms now apply it
  at launch, hourly and after every copy.
- **A synced link that arrived without its data pastes on the Mac**, and a row
  with nothing to paste no longer empties the clipboard.
- **Something you copy while the Mac app is pasting is kept.**
- **A slow paste on the Mac no longer replaces something you copied after
  picking it**, and a copy pushed from a paired device no longer replaces one
  the Mac has not recorded yet.
- **A copy from an excluded app stays out of the Mac's history** when Skrepka
  pasted something just before it.
- **On Linux, picking a second entry while the first is still being prepared
  leaves the second on the clipboard.** The first used to replace it when it was
  ready.
- **Paste as plain text works on Linux for entries stored with formatted text
  only.**
- **On GNOME, copying a password is no longer overwritten** by an older copy
  that a paired device had pushed and that was still waiting to be written.
- **Copy and paste on X11 no longer stall until the next clipboard event.**
- **Reading a slow file on Linux no longer holds up capturing other copies.**
- **Synced pictures and files keep their kind.** A GIF file from a paired
  device is no longer a plain file on the Mac, and a paired device's picture can
  no longer relabel a folder as an image.
- **Closing the pairing window ends the pairings still waiting in it**, and a
  pairing on the Mac now times out.
- **Settings on Linux no longer reports a pairing you accepted as failed**
  because the other device tried to pair at the same moment.
- **Skrepka says when only the other device may have recorded a pairing**, so
  you can pair again or remove it.
- **On Linux, a device on two networks no longer disappears when one of them
  goes**, and one that left while Avahi was restarting is no longer listed as
  nearby.
- **`skrepka doctor` no longer reports capture as blocked on GNOME** while the
  Shell extension is working. It now does say when Skrepka could not start
  watching the clipboard on Linux.
- **A paired device's status and its problems read the same on both
  platforms.**
- **Avahi can start after Skrepka on Linux.** Devices on the network used to
  stay out of sight until you turned sync off and on.
- **Copying the same large text or picture again puts it back on the paired
  device's clipboard.** Only that device's history noticed the second copy.
- **Automatic paste on Linux keeps its permission in one place** when
  `XDG_STATE_HOME` is empty or not an absolute path. It was saved in whatever
  folder Skrepka had been started from.
- **On X11, text pasted from Skrepka reaches terminals, Emacs and `xclip`**,
  which ask for it under an older name. Wayland apps that ask for plain
  `text/plain` get it too.
- **A pin survives copying the same thing again.** The new copy used to unpin
  the entry on every paired device. A device still on 0.5.1 can go on doing
  that until you update it.
- **A device you unpair while it is connecting stays unpaired.** It could come
  back as trusted the next time Skrepka started. Something it had just pushed
  no longer reaches your clipboard either.
- **`install.sh` refuses an empty `--tarball=`, `--from-dir=` or `--version=`.**
  `--tarball=` or `--from-dir=` with nothing after the `=` used to install the
  latest release instead.
- **A copy or a pin the Mac could not save no longer stays in the list.** It used
  to show up although storing it had failed, on a full disk for example.
- **A pairing or an unpairing the Mac could not save no longer takes effect
  later.** Skrepka reported the failure, but the next thing it saved could carry
  the change along with it.
- **The Mac history no longer looks empty when it cannot be read again after a
  failed change.** The entries were still stored, but the list hid them until
  Skrepka was restarted.
- **The Mac diagnostics report says capture is blocked when clipboard access is
  denied.** It said "Capturing: yes" until several reads had failed.
- **Synced files arrive even when one has an unusable name.** A name whose first
  character alone was too long for the file system kept every file of that copy
  from being written.
- **Copied text with a NUL character in it is kept whole on Linux.** The picker
  and search saw only the part before it. Entries already stored that way keep
  their short preview, and they paste in full as before.
- **Open Skrepka in the Mac menu bar shows its shortcut from launch.** The hint
  used to appear only after you changed a setting.
- **Escape cancels recording a shortcut on the Mac while Caps Lock is on.** It
  used to become the shortcut.
- **The Mac no longer accepts a single letter, Tab, Space or Return as the
  shortcut.** That key then stopped working in every other app. Hold ⌘, ⌥ or ⌃
  with it, or use a function key.
- **The Linux app no longer quits when an X server it has just connected to goes
  away** while the app is checking how it can paste.
- **Turning sharing off while a Linux device is still becoming visible hides
  it.** Where Avahi may not publish, the device could announce itself anyway and
  stay listed.
- **A large copy on X11 no longer loses its beginning.** The start of a long
  text or a big picture could be missing from the history.

## [0.5.1](https://github.com/psoldunov/skrepka/releases/tag/v0.5.1) — 2026-12-05

A copy of several files now reads the same on both platforms and on both ends
of sync. Three pictures copied together are "3 Images" with a fan of
thumbnails in the Linux picker, as they already were on the Mac, and a synced
selection keeps its kind and its count. A file from a paired device pastes
into more Linux apps, and the Nix flake's `master` package builds again.

**On Linux, going back to 0.5.0 leaves the history unreadable.** The first
0.5.1 `skrepkad` to open the history database moves it to a new format, which
0.5.0 refuses to open, so the history stays out of reach until you upgrade
again. A 0.5.1 machine syncs with a 0.5.0 one.

### Fixed

- **A copy of several files on Linux is labelled by what it holds.** Three
  pictures read "3 Images" and two folders "2 Folders", as on the Mac, where
  Linux used to say "3 Files". A mix of pictures and other files is still
  Files.
- **The Linux picker draws a copy of several files the way the Mac does.** The
  row carries a count badge, and a copy of several pictures fans out up to
  three of them. When none of the pictures loads, the row shows the Image
  symbol with the count, at the height of a text row.
- **Sync keeps a selection's kind and count.** Three pictures copied on one
  machine used to arrive on the other as a single "File". Both platforms now
  send the kind and the number of files and store them. Entries synced before
  this release keep their old label, and a peer still on 0.5.0 shows the
  singular one. On the Mac, a selection received from Linux shows the photo
  symbol with its count, because the Mac draws the fan only from files on its
  own disk.
- **A file from a paired device pastes into Linux apps that read only text.**
  Apps built on GPUI read the clipboard's UTF-8 text before anything else and
  got the file's bare name. Pasting a synced file now offers its `file://`
  address as that text, the same lines Dolphin and other Qt apps offer. Paste
  as plain text still gives the name, and files copied on the Linux machine
  itself paste as before.
- **The Nix flake's `master` package builds again.** Swift 6.4 builds through
  Swift Build, which could not find `swiftc` in the flake's toolchain, so
  `nix build .#master` and `swift build` inside `nix develop` failed. The
  release package, which repackages the release tarball, was not affected.

## [0.5.0](https://github.com/psoldunov/skrepka/releases/tag/v0.5.0) — 2026-12-04

Fixes from an audit of the whole codebase. Concealed copies stay concealed,
sync keeps going past about 13,000 entries, and pairing and file sync check
what a peer sends more strictly. On Linux the picker reads history a page at a
time, and a broken `config.json` no longer costs any history. A 0.5.0 machine
syncs with a 0.4.0 one, so devices can be updated one at a time.

### Fixed

- **Concealed copies stay concealed.** A password manager's copy of text
  already in your history now conceals the existing entry, which used to stay
  on show, and Skrepka checks the privacy markers on every item of a copy
  instead of the first alone. On the Mac, pasting a concealed entry marks it
  concealed again and keeps it off Universal Clipboard. On Linux, a copy that
  offers KDE's password-manager hint is dropped when the hint cannot be read,
  on Wayland and on X11.
- **A copy made while an excluded app was in front is refused, however briefly
  it was there.** The Mac app reads the clipboard on a timer, and an excluded
  app that came forward, copied and quit between two reads had its copy
  recorded. Every app switch since the last read now counts.
- **Automatic paste checks before it presses ⌘V.** If the app you chose the
  entry for is no longer in front, or something else changed the clipboard in
  the meantime, the Mac app leaves the entry on the clipboard and skips the
  keystroke.
- **Sync keeps going past about 13,000 entries.** A device sent the list of
  entries it holds as one message, and at around 13,000 entries that message
  outgrew the protocol's size limit. The list now goes out in pages, which
  0.4.0 already reads.
- **A deletion sticks when the device that copied the entry has a clock
  running ahead.** The deletion is now dated no earlier than the entry it
  removes. Copying the same thing again on purpose still brings it back, and
  an entry deleted while its contents were still arriving from a peer stays
  deleted.
- **A peer can no longer put one of this machine's own files on the
  clipboard.** A file reference that arrives from a peer is dropped unless
  Skrepka wrote that file itself. Entries stored before this release carry no
  record of where their files came from, so this covers new ones only.
- **Pairing is stricter.** A device on the network that is not paired is cut
  off at its first malformed message, and the diagnostics it can fill are
  capped. On the Mac, a pairing request still waiting for your answer is
  refused when pairing stops. The other device's fingerprint is now saved
  before Skrepka sends its confirmation.
- **A network volume that stops answering no longer stalls capture.**
  Inspecting a copied file happens outside the loop that records copies, and
  the copies waiting on it are limited, so a hung volume delays only its own
  entry.
- **A broken `config.json` on Linux no longer deletes history.** The daemon
  fell back to the default retention when it could not read its settings, and
  evicted whatever that allowed. It now keeps the unreadable file as
  `config.json.bad`, numbered when that name is taken, writes settings with
  eviction turned off in its place and logs a warning. Retention stays off
  until you set it again.
- **Losing the X server no longer takes `skrepkad` with it.** Xlib exited the
  whole daemon when its display went away. The X11 capture session now ends
  and the daemon starts a new one.
- **The Linux picker reads 200 entries at a time.** History and search ask the
  daemon for one page, the count still shows the full total, and reaching the
  end of the list by scrolling or with the keyboard loads the next page. A
  hidden picker keeps the replies it gets without building rows from them.
- **A slow copy no longer pastes into the next picker.** When the daemon was
  slow to answer, a paste could land after you had opened the picker again.
  Only the newest choice pastes now, and opening the picker cancels one still
  waiting.
- **Quitting `skrepka-gui` with Settings open ends the process.** It used to
  keep running and keep the app's name on the session bus.
- **Alt+F4 on the GNOME and X11 picker hides it, as Escape does.** The window
  manager's close destroyed the plain picker window.
- **Sync on the Mac no longer decodes every stored entry twice per paired
  device every 30 seconds.**

### Changed

- **Linux builds use Swift 6.4.3, up from 6.3.3.** The glibc and GTK versions
  a Linux machine needs are unchanged. Dependencies are updated on both
  platforms: swift-nio 2.105.3, swift-nio-ssl 2.37.8, swift-certificates
  1.21.2, swift-log 1.17.2 and, on the Mac, KeyboardShortcuts 3.1.0.

## [0.4.0](https://github.com/psoldunov/skrepka/releases/tag/v0.4.0) — 2026-10-04

A Linux picker you can size, and a round of Linux polish. Settings → General →
Appearance → Interface size draws the picker and Settings larger, a tray that
said the background service was not running at login now recovers by itself,
and a link copied on an iPhone pastes on Linux.

### Added

- **An interface size setting for the Linux picker and Settings.** Settings →
  General → Appearance → Interface size draws both windows at 100, 110, 125,
  150, 175 or 200 percent of their design size, on top of the desktop's own
  scaling. The picker was drawn at the Mac's sizes, which reads as small on a
  desktop whose own apps run larger. A change applies at once to both windows,
  including an open Settings window, which resizes to fit. The size is kept in
  `app.json` beside `config.json`, so it is not synced and the daemon never
  reads it.

### Fixed

- **The tray no longer says the background service is not running after a
  restart.** At login the tray app and `skrepkad` start together, and the
  daemon dropped the app's first calls while it was still opening its store, so
  the app timed out and never asked again. The daemon now holds those calls and
  answers them once it is ready, the tray checks again after 2, 5 and 10
  seconds and then every 30 until the daemon answers, and the picker re-reads
  the history when its last read failed.
- **A link copied on an iPhone pastes on Linux.** A link that reached a Mac
  through Universal Clipboard as a bare URL synced to Linux with no bytes, and
  the picker refused it. A link is now captured with its URL as plain text too,
  and a row that already crossed without it pastes from its preview when the
  preview is the whole URL. Your link's identity does not change.
- **The Linux picker's footer, Settings title bar and peer names look right on
  KDE.** The arrow, return and shift keycaps are drawn centred in their caps
  instead of from a fallback font's glyphs, the Settings window buttons stay
  round instead of stretching into a pill, and the window icon is the rounded
  icon rather than a white square. A paired device that is off the network is
  named as the Sync pane names it, not by its fingerprint.
- **A long screenshot no longer draws a preview half the picker wide.** The
  Linux picker's image preview is held to its 84×48 tile and crops to fit, as
  the Mac's does.
- **A Linux Settings drop-down no longer turns blue under the pointer with
  Breeze.** A drop-down's button shows its choice in a list row, and Breeze
  fills a list row with its selection colour on hover, so the value sat in a
  solid blue block inside the button. The button now keeps its own background,
  as GTK's default theme already does.
- **A copyable Settings label no longer selects its whole text when the window
  opens.** A call lost when Settings was merged into `skrepka-gui` is restored.
- **A debug build of the Linux picker no longer crashes when a transfer names a
  row that is not on screen.** Release builds, which every shipped artifact
  uses, were not affected.

### Documentation

- The docs are back in line with the code, and there is a per-distro install
  guide.

## [0.3.1](https://github.com/psoldunov/skrepka/releases/tag/v0.3.1) — 2026-09-28

Sync through a firewall, and two more ways to install on Linux. `skrepkad` now
listens on fixed ports, so a firewall can let paired devices in, and a Mac that
cannot reach a Linux machine says which ports to open rather than "Could not
connect." Fedora 43 and newer can install from COPR, Ubuntu 24.04+ and Debian
13+ through Pacstall. On KDE the shortcut works on every login, not only the
first, and copies are recorded from the moment the session starts.

**A Linux machine behind a firewall needs its ports opened once.** TCP 27182
and 27183, and mDNS on UDP 5353; [Sync](README.md#sync) has the NixOS,
firewalld and ufw lines.

### Added

- **A COPR repository for Fedora 43 and newer.** `sudo dnf copr enable
  psoldunov/skrepka && sudo dnf install skrepka` installs the release build,
  and `dnf upgrade` keeps it current. It carries the same files as the
  release's `.rpm`, except the private `libgtk4-layer-shell`: it uses Fedora's
  own. It upgrades the GitHub `.rpm` in place. 0.3.0 is the first version
  published there.
- **A Pacstall package for Ubuntu 24.04+ and Debian 13+.** `pacstall -I
  skrepka-deb` installs the release's own `.deb`, and `pacstall -Up` upgrades
  it. The pacscript lives in `packaging/pacstall/`; each release pins it and
  opens the update in Pacstall's repository.
- **A picture copied in a file manager previews in the Linux picker.** Copy a
  PNG, JPEG, GIF, BMP, TIFF or WebP file in Dolphin or Files and its row shows
  the picture, says Image rather than File, and gives its size — as the same
  copy always has on a Mac. A photo taken on its side is shown the right way up.
  The picture is decoded when the row is drawn: from the copy of the file
  Skrepka kept for sync when it was within the file-size limit, so it looks as
  it did when you copied it, and otherwise from the file itself. A picture over
  16 MB is not previewed, and a copy of several pictures is still Files. WebP
  needs GdkPixbuf's WebP loader, `webp-pixbuf-loader`, which SteamOS does not
  ship; without it the row says Image and shows the picture symbol. A picture
  copied before this update is relabelled the next time you copy it, and a GIF,
  BMP or WebP file from a paired device now previews too, where only a PNG, JPEG
  or TIFF did.

### Changed

- **`skrepkad` listens on fixed ports: TCP 27182 for sync and 27183 for
  pairing.** It used to take whatever port the kernel handed out, a new one for
  every start and every pairing window, so no firewall rule could let other
  devices in. If another program holds one of them, the daemon takes a free port
  instead and `skrepka doctor` says so. `--port N` moves the pair to N and N+1;
  `--port 0` asks for free ports as before. See [Sync](README.md#sync) for the
  firewalld and ufw commands.
- **The NixOS module has `programs.skrepka.openFirewall`.** It opens those two
  ports and UDP 5353 for discovery, and works without `enable`, so a NixOS
  machine that installs Skrepka through Home Manager can import the NixOS module
  for the firewall alone.

### Fixed

- **A Mac can pair with a Linux machine behind a firewall, once its ports are
  open, and says what is wrong when they are not.** Pairing started on a Mac
  with a NixOS machine waited ten seconds and said only "Could not connect.",
  while pairing the same two from the Linux side worked — NixOS drops incoming
  connections to every port nobody opened. The Mac now says the device did not
  answer and which ports to open on it; a refused, unreachable or unresolvable
  device gets its own sentence, on the Mac and on Linux, in the pairing sheet
  and in a paired device's row alike.
- **Linux notices when a paired device cannot reach it.** With the firewall
  closed, copies made on the Mac never reached the Linux clipboard, and nothing
  said so: the Linux side kept pulling the Mac's history every half minute, so
  the device showed as synced. `skrepka doctor` and Settings → Diagnostics now
  name a paired device that has not connected for three minutes while this
  machine reaches it, and say how to open the firewall on this distribution.
  `skrepka pair` and Settings name the ports while a pairing window is open.
- **`skrepka list` keeps its columns lined up.** A `richText` or `imageFile`
  entry pushed its date and preview out of line with every other row; the kind
  column now widens to the longest kind in the listing.
- **The shortcut works on every KDE login, not only the first.** From Plasma
  6.7.4, KDE's portal reports a saved shortcut as bound but only hands it to
  KWin when the app binds it again, and Skrepka stopped at the report — so from
  the second login on, Meta+Shift+V did nothing. It now binds on every start.
  No dialog appears for a shortcut KDE already knows, and a key you chose in
  System Settings is kept. The Steam Deck's Plasma 6.4 was never affected.
- **Copies are recorded from the start of a Plasma session.** `skrepkad` often
  starts before KWin has told systemd where the display is, and then recorded
  nothing until it was restarted by hand. It now asks the systemd user manager
  until the display appears and starts watching then — usually within a second
  or two of login. On X11 it also takes the session's authorization cookie
  from wherever the display manager keeps it, so the display lets it in.
- **The picker and Settings look right under a GTK theme set in `gtk.css`.**
  Home Manager's `gtk.gtk4.theme`, and setups like it, import a whole theme
  such as Breeze-Dark from `~/.config/gtk-4.0/gtk.css`. That theme outranked
  Skrepka's own styling, leaving black sidebars, broken switches and a search
  field boxed apart from its icon. Skrepka's styling now wins over it, as it
  already did over a theme chosen the usual way.
- **Long values on the Linux Status page wrap instead of crushing their
  label.** Where avahi's publishing is disabled, the Discovery line is long
  enough that its label broke into one syllable per line. The value now wraps
  between words, right-aligned, and the labels on the Status page stay on one
  line.

## [0.3.0](https://github.com/psoldunov/skrepka/releases/tag/v0.3.0) — 2026-09-22

**Linux is a supported platform, no longer a preview.** KDE Plasma has run on a
real Steam Deck. GNOME is implemented but has so far run only in a headless
container, never on a real machine — as have sway and X11; the README's
[Where it runs](README.md#where-it-runs) table says exactly what was tested
where.

Fixes from the first run on a real Steam Deck, and a Linux Settings window with
the Mac's settings in it. On the Deck the picker could only be closed with Esc,
the global shortcut did nothing, a Mac that opened pairing could not be paired
with, and Macs never saw the Deck at all. All four are fixed. Copied files and
pictures now reach the other machine as files and pictures, not as a path to
something only the sender has.

**Update the Mac app as well as the Linux build.** File transfer needs both
ends; a Mac on 0.2.1 keeps syncing text and pictures with an updated Linux box,
but not files.

### Added

- **`.deb` and `.rpm` packages** for Ubuntu 24.04 and newer, Debian 13 and
  newer, and Fedora 39 and newer, attached to the release beside the tarball.
  They install the same build system-wide: the binaries in `/usr/bin`, the
  daemon's user unit and D-Bus activation file, the launcher, autostart entry,
  icons and GNOME extension. Nothing runs as root at install time. Settings'
  Launch at login switch now reads a system-wide autostart entry and turns it
  off for you alone. `install.sh` stays the way onto SteamOS and other
  read-only systems.
- **A Nix flake,** for x86_64-linux, with a NixOS module and a Home Manager
  module — `programs.skrepka.enable` in either. It repackages the release
  tarball, so it installs the same build as every other route.
- **A disk image for the Mac,** `skrepka-macos-universal.dmg`, notarized like
  the app inside it: open it and drag Skrepka onto Applications. The zip beside
  it is now `skrepka-macos-universal.zip`, named like the Linux assets, and
  both have a `.sha256`. The Homebrew cask installs the zip, as before.
- **GNOME on Wayland records what you copy.** GNOME does not let an ordinary
  program watch the clipboard, so the installer adds a small GNOME Shell
  extension, `skrepka@dev.soldunov`, that hands each copy to `skrepkad` over the
  session bus. It has no settings, storage or network access of its own; the
  daemon still decides what is kept. A first install needs one log out and back
  in, and `skrepka doctor` says whether the extension is running. GNOME Shell 46
  to 50.
- **Choosing a Linux history entry now pastes it automatically by default.**
  Skrepka uses XTest on X11, a Wayland virtual keyboard on sway and Hyprland,
  and the Remote Desktop portal on KDE and GNOME. The portal may ask once for
  keyboard-control permission. If injection fails, the entry stays copied and
  Skrepka asks you once to press Ctrl+V; terminals may require Ctrl+Shift+V.
  The behaviour can be turned off in Settings or with
  `skrepka config set paste.automatic off`.
- **Copied files travel with the copy.** When you copy files — in Finder,
  Dolphin, or a screenshot tool that puts the file on the clipboard — Skrepka
  reads them at once, up to the file-size limit (32 MB unless you lower it) and
  1000 files per copy, and a paired device receives the files themselves.
  Pasting there gives real files in its own cache, and for a picture also the
  picture, so a file manager pastes a file and a chat app or editor pastes the
  image. A folder, or a copy over the limit, pastes as the file names, and its
  row says "contents not synced".
  Nothing ever pastes a path that exists only on the other machine.
- **Pictures over 256 KB arrive on the other clipboard within seconds.** They
  used to reach its history on the next half-minute exchange and never its
  clipboard. Nothing is written if you copied something else in the meantime.
- **Choose how large a copy of files may be and still sync — on the Mac and on
  Linux.** Settings → Sync → Sync files up to: Off, 1, 5, 10, 20 or 32 MB, 32 MB
  by default as before; `skrepka config set sync.file-limit <MB|off>` on Linux.
  Each device applies its own limit both ways: a larger copy made there is not
  read or sent, and a larger one another device offers is not fetched. Either
  way the copy still arrives, as the files' names: a row the sender held back
  says "contents not synced", and one this device declined says "contents over
  the sync size limit" until its limit is raised.
- **A row shows its progress while its bytes arrive.** A file or picture larger
  than one 256 KB chunk, on its way from another device, draws a progress bar
  and a percentage in place of its bottom line of text, in the Mac's picker and
  the Linux one, until it has landed.

- **Linux Settings has the Mac's panes, and looks like the picker.** A sidebar
  sized for the Deck's touch screen leads to five panes, drawn in the picker's
  colours and the desktop's accent, dark or light:
  - **General:** the global shortcut and where to change it, Paste
    automatically, and Launch at login.
  - **History:** how many entries, pinned entries and images there are; Keep at
    most and Discard after; and Clear…, keeping pinned entries or not.
  - **Privacy:** what is never recorded — anything a password manager marks
    secret — and why there is no per-app list on Linux: Wayland's clipboard
    protocols never say which app copied.
  - **Sync:** as before, plus a switch that stops sharing history altogether.
  - **Status:** what `skrepka doctor` reports, problems first, with Copy.
- **Retention is adjustable on Linux.** `skrepkad` still keeps at most 500
  unpinned entries for 30 days by default. Both limits can now be changed in
  Settings or with `skrepka config set retention.items|retention.days
  <N|unlimited>`. A lower limit applies at once, and old entries now age out
  hourly even when nothing new is copied. Pinned entries are never discarded.
- **Sync can be switched off and on while the daemon runs,** from Settings or
  with `skrepka config set sync.enabled on|off`. Off withdraws the device from
  the network straight away.
- **`skrepka config`** prints the settings (`--json` for scripts). They live in
  `~/.config/skrepka/config.json`; a damaged file is set aside as
  `config.json.bad` and the defaults are used.
- **`skrepka-gui --status`** says whether the tray icon was accepted, whether the
  global shortcut is bound and to which keys, and how the picker is shown. The
  app also writes this to the journal: `journalctl --user -t skrepka-gui`.
- **The daemon's D-Bus interface is version 5,** with `Settings` and
  `SetSettings` (the file-size limit and automatic paste among them), and
  `Transfers` with the `TransfersChanged` signal for arriving entries.

### Changed

- **The picker closes when you click outside it or switch to another window,**
  as on the Mac. On KDE and sway it now covers the screen with a transparent
  layer, so a click outside it closes it — that first click does not reach the
  window underneath.
- **The picker opens where it does on the Mac:** centred, with its top 18% of
  the way down the screen. The top stays put while a search shortens the list,
  so the search field no longer moves as you type. Its shadow fades out
  instead of ending in a hard-edged rectangle.
- **`install.sh` starts the app as a systemd user service** named after the app,
  so its messages reach the journal instead of being discarded.
- **The tray icon is a fifth smaller,** closer in weight to the icons beside it.

### Fixed

- **The global shortcut was never set up.** The app told the desktop portal
  which app it is only after GTK had already talked to the portal on the same
  connection, so the portal refused, and the app gave up without saying so. It
  now registers on a connection of its own, and carries on if that fails.
  KDE asks you to confirm Meta+Shift+V the first time the app starts.
- **KDE's confirmation of the shortcut was read as a refusal.** The portal
  answers a successful binding with an empty reply; the app now asks what was
  bound instead.
- **"Pair…" stayed greyed out for a Mac that was ready to pair.** The Linux
  daemon read a device's record once, when it first appeared, and never saw the
  Mac open its pairing window afterwards. It now follows the record, and the
  button enables within about a second.
- **Macs never saw a Steam Deck.** SteamOS configures avahi to refuse
  publishing anything (`disable-publishing=yes`). When avahi refuses,
  `skrepkad` now answers for its own service on the local network itself, with
  no root and nothing changed under `/etc`. `skrepka doctor` says which is
  publishing.
- **The tray's fallback picture was near-black,** invisible on a dark panel,
  and its edges were darkened. It is drawn light and with straight alpha. Plasma
  uses it only when it cannot find the `skrepka-tray` icon.
- **The Settings window's minimise, maximise and close buttons were invisible
  under KDE's Breeze theme,** which draws them as background pictures that the
  window's own styling cleared. They now draw the same under every theme.
- **The Settings window's stylesheet was never loaded.** Every appearance change
  also added another copy of the picker's stylesheet; each window now keeps one.

### Known limitations

- **A `.deb` or an `.rpm` cannot enable the GNOME extension for you.** After
  the first log out and back in, run `gnome-extensions enable
  skrepka@dev.soldunov`. There is no package repository yet, so a package
  updates only when you install the next one.
- **The Nix flake is x86_64-linux only** and repackages the release binaries
  rather than building them.
- **Copied files are kept in history,** up to the file-size limit — 32 MB per
  copy unless you lower it — until retention removes the entry, so history
  takes more disk than it did when a file copy was only a path. Keep at most,
  Discard after and Sync files up to bound it; Off keeps none.
- **A file copied before this update becomes a new entry the next time it is
  copied,** because an entry for files now includes their contents.
- **The built-in announcer speaks IPv4 only,** and does not break the tie when
  two devices claim the same name at the same instant.
- **Plasma 6.4 cannot open a shortcut editor for an app,** so Settings shows the
  keys and points at System Settings → Shortcuts.
- **GNOME has never run on a real machine,** only in the headless GNOME 50
  container `scripts/gnome-smoke.sh` starts. There, installing, capture, the
  tray icon and the picker pass; the global shortcut passed one run in three,
  and automatic paste none — Skrepka leaves the entry copied and asks for
  Ctrl+V instead. Bind `skrepka-gui --picker` as a custom shortcut in GNOME's
  keyboard settings if Meta+Shift+V does nothing.
- **sway, other wlroots compositors and X11 have only run headless,** in the
  Linux build image. Hyprland has not been tried at all.

## [0.2.1](https://github.com/psoldunov/skrepka/releases/tag/v0.2.1) — 2026-09-21

Linux gets a desktop app: a tray icon, the clipboard picker on a global
shortcut, and Settings, in one program. It also fixes the daemon going deaf
after its first answer, which left 0.2.0's Settings window and every later
`skrepka` command timing out.

### Added

- **`skrepka-gui`, one desktop app for Linux.** It holds the tray icon, the
  global shortcut, the picker and the Settings window in a single GTK4
  application, `dev.soldunov.Skrepka.App`. It replaces `skrepka-settings` and
  its "Skrepka Settings" launcher entry. It takes one option at most:
  - no option opens the picker;
  - `--picker` opens the picker, or closes it when it is open;
  - `--settings` opens Settings;
  - `--background` starts in the tray and shows nothing, which is what the
    autostart entry runs at login;
  - `--quit` quits the app. `skrepkad` keeps running and keeps recording.

  A second launch hands its option to the copy that is already running and
  exits, so the launcher, the tray and a shortcut never start two apps.
- **A clipboard picker on Linux.** It has the macOS layout: a search field,
  rows with a kind tile or an image thumbnail, a subtitle (type, size, lines,
  dimensions, how long ago), a pin glyph, Alt+1 to Alt+9 badges, the accent
  colour on the selection, key hints in the footer, a gear that opens Settings,
  and empty states with the paperclip mark. It follows the desktop's dark or
  light setting and its accent colour, read from the appearance portal. Search
  runs in the daemon over the whole text of every entry, not the first line.
  - **Return copies the entry to the clipboard and closes the picker.** You
    paste with Ctrl+V; Skrepka does not synthesise the keystroke
    ([D-11](docs/linux-sync/open-questions.md#d-11)). Alt+Return copies the
    rich form and Alt+Shift+Return plain text.
  - Alt+1 to Alt+9 choose that row, Alt+P pins or unpins, and Alt+Backspace or
    Alt+Delete deletes. Home, End, Page Up and Page Down move the selection,
    and Esc closes. Right-clicking a row offers Pin or Unpin, Copy as Plain
    Text and Delete.
  - The pointer selects a row only after it moves, so a picker that opens under
    a resting pointer does not steal the selection.
  - On KWin and sway it opens as a wlr-layer-shell overlay, which leaves the app
    underneath its caret. Where there is no layer-shell it falls back to an
    undecorated window kept above the others, centred on the pointer's monitor,
    with the keyboard grabbed. That fallback is for X11 sessions, which SteamOS
    before 3.8.10 uses in Desktop Mode. It has only been seen to map under Xvfb.
- **A global shortcut, Meta+Shift+V.** The app asks for it through the
  `org.freedesktop.portal.GlobalShortcuts` portal, mirroring ⌘⇧V on the Mac.
  The desktop asks you to confirm or change it the first time. Where there is no
  such portal, bind `skrepka-gui --picker` as a custom shortcut in the desktop's
  keyboard settings.
- **A tray icon.** A left click opens the picker, or closes it. The menu reads
  Open Skrepka, Clear History…, Settings… and Quit Skrepka. Clear History asks
  first and keeps pinned entries. When the daemon cannot be started, a row
  saying so sits at the top.
- **The daemon starts when something needs it.** The installer adds a D-Bus
  activation file, so any client call starts `skrepkad` through its systemd unit.
  The app also starts the daemon itself when the call finds it missing, by asking
  systemd for `skrepkad.service`, and shows the tray problem row when that fails.
- **`skrepka pin`, `unpin`, `delete`, `clear` and `copy --plain`.** They cover
  the same actions as the picker: `pin <n|hash>`, `unpin <n|hash>`,
  `delete <n|hash>`, `clear` for every unpinned entry and `clear --all` for
  every entry, and `copy --plain <n|hash>` for the plain-text form. The daemon's
  D-Bus interface is version 3, with `Search`, `CopyAs`, `SetPinned`, `Delete`,
  `Clear` and `Preview` members and the row fields the picker draws.
- **`install.sh` installs the app.** It adds `skrepka-gui`, a "Skrepka" launcher
  entry with a Settings action, an autostart entry that runs `--background`, the
  app icon at the hicolor sizes, a monochrome tray icon that follows the panel's
  text colour, and the D-Bus activation file. It removes the old
  `skrepka-settings` files, quits a running app before upgrading, and starts the
  app in the tray when it runs inside a graphical session. `--uninstall` removes
  all of it and still leaves your history and this device's sync identity.

### Changed

- **Settings opens from the tray, the picker's gear or the launcher's Settings
  action.** Its contents are the Sync pane 0.2.0 shipped, unchanged. It runs
  inside the app instead of as its own process.
- **`skrepka doctor` and the journal say why Avahi refused to publish.** A
  daemon that only reported `avahi refused EntryGroupNew` gave no way forward.
  The message now names the D-Bus error and, for the usual cause, says what to
  change. See the note under Fixed.

### Fixed

- **Universal Clipboard relays are no longer recorded as new copies.** A file or
  screenshot copied on one Mac no longer appears again when Universal Clipboard
  stages it on another Mac, and Sync no longer carries that relay back to the
  sender. The first sync startup also removes relays earlier builds left in
  history; peers discard and tombstone relays sent by older builds.
- **The picker returns to the top after it closes.** Reopening it no longer starts
  at the previous scroll position and then jumps while it resets the rows.
- **`skrepkad` answered one D-Bus call and then none.** The D-Bus library's send
  waits for a reply to every message it writes, including the method return the
  daemon sends back. That wait sat inside the connection's read loop, so the loop
  never read a second message. The first client got its answer; the Settings
  window and a second `skrepka` command then timed out. This affected 0.2.0.
  Replies are now written without waiting for anything.

### Known limitations

- **The tray, the shortcut and the picker have not been run on real KDE Plasma.**
  They are tested under a headless sway and against fake portals and a fake
  tray watcher on a private bus. The first Steam Deck session is still to come.
- **`could not publish the service: avahi refused EntryGroupNew…` means
  avahi-daemon is refusing services from user programs.** Its source refuses
  `EntryGroupNew` for exactly three reasons: `disable-user-service-publishing=yes`,
  too many clients, or too many objects for one client. On a daemon that has just
  started it is the first. Other devices cannot see this one while it lasts, so a
  Mac cannot dial it. The Linux device can still see and dial the Mac. To fix it,
  set `disable-user-service-publishing=no` under `[publish]` in
  `/etc/avahi/avahi-daemon.conf`, then run `sudo systemctl restart avahi-daemon`.
  On a Steam Deck `sudo` needs a password set with `passwd`. Whether an edit under
  `/etc` survives a SteamOS update is unverified.
- **`Failed to set thread priority for worker thread: pqc=… errno=13` in the
  journal is harmless.** Swift's libdispatch tries to lower a worker thread's nice
  value to imitate a quality-of-service class, and an unprivileged user service
  is not allowed to (`EACCES`). It happens once per process in any Swift program
  that uses Dispatch on Linux and changes nothing. It is left showing because
  `LIBDISPATCH_LOG=NO`, the switch that would hide it, hides libdispatch's
  assertion messages too.
- **Thumbnails of copied image files are not drawn.** An image copied as pixels
  gets its thumbnail. A file copied from a file manager still shows a kind tile.
- **Retention and exclusion settings are macOS only.** The Linux Settings window
  has the Sync pane and nothing else.

## [0.2.0](https://github.com/psoldunov/skrepka/releases/tag/v0.2.0) — 2026-09-18

Skrepka runs on Linux — as a preview — and a Linux box can share clipboard
history with a Mac.

### Added

- **A Linux daemon and CLI, as a preview.** `skrepkad` keeps clipboard history
  on Linux the way the Mac app does. It is a systemd user service. It records
  what you copy and skips anything a password manager marks secret with
  `x-kde-passwordManagerHint`, which KeePassXC and `wl-copy --sensitive` set.
  It syncs with paired devices over the same protocol as the Mac, with the same
  TLS 1.3 pinning and the same on-screen code. `skrepka` drives it from a
  terminal: `list`, `copy`, `pair`, `peers`, `sync`, `unpair` and `doctor`.
  - It reads and writes the clipboard on Wayland, through the wlroots and `ext`
    data-control protocols, and on X11.
  - The wlroots and X11 backends are tested against a headless Sway and Xvfb,
    not only in unit tests.
  - There is no Linux picker yet. `skrepka copy` puts an entry back on the
    clipboard.
- **A Settings window on Linux.** `skrepka-settings` is a GTK4 window, listed in
  the launcher as "Skrepka Settings", and mirrors the Mac's Sync pane:
  - this device's name and code;
  - the "Allow new devices to pair" switch;
  - every paired and sighted device, with Pair…, Unpair, Sync Now and a
    per-device live-clipboard switch;
  - a pairing dialog that works in both directions.

  It needs GTK 4.12 or newer.
- **One command installs Skrepka on Linux.** In a terminal on the machine
  itself — Konsole in the Steam Deck's Desktop Mode, for one — run:

  ```sh
  curl -fsSL https://raw.githubusercontent.com/psoldunov/skrepka/master/install.sh | bash
  ```

  This downloads the x86_64 build from the latest release, checks it against
  the published SHA-256 and installs it under `~/.local`. It also installs a
  systemd user unit and a launcher entry, and starts the daemon. It needs no
  root, and SteamOS's read-only system is left untouched. `--version` pins a
  release, and `--uninstall` removes everything except your history and this
  device's sync identity. Building from a checkout is now
  `scripts/setup-linux.sh`.

### Fixed

- **An image that arrives from a paired device shows as a picture.** A synced
  screenshot drew as a kind symbol on a text-height row, because no thumbnail
  crosses the wire and none was drawn on arrival. Skrepka now renders one from
  the bytes that came with it, off the main thread, for rows learned whole and
  rows filled in by a later fetch. A rich-text or link clipping that happens to
  carry a PNG still draws no picture, the same as it does locally.
- **A live push no longer echoes back.** With three devices, a push could
  return to its sender as a fresh copy and overwrite a newer clipboard with
  older content. Three changes close that loop:
  - A Mac writes a received push for this Mac only, so Universal Clipboard
    never relays it to another Mac.
  - A Linux daemon recognises its own write when the compositor or X server
    reports it back.
  - A hash a peer just sent is refused until something else is copied, with no
    time limit.

### Known limitations

- **Linux has not been run on real hardware yet.** Everything above is tested
  in containers against headless compositors. The first session on a Steam Deck
  — KDE Plasma on Wayland — is still to come. Treat Mac-to-Linux sync as a
  preview and [report](https://github.com/psoldunov/skrepka/issues) what
  breaks.
- **The Linux daemon has sync on unless it is started with `--no-sync`.** It
  advertises itself on the local network from the first run. A new device still
  cannot pair without the pairing window opened and the code confirmed on both
  screens.
- **The Linux build is x86_64 only.** On other architectures, clone the
  repository and run `scripts/setup-linux.sh` to build from source.

## [0.1.4](https://github.com/psoldunov/skrepka/releases/tag/v0.1.4) — 2026-09-07

Your clipboard follows you to your other Mac, over the local network and
nowhere else.

### Added

- **Clipboard history syncs between devices you have paired.** Settings gains a
  Sync pane: one switch to share history, one to open a pairing window, and the
  list of devices this Mac trusts and can see. Paired devices exchange history
  every half minute, "Sync Now" is there for impatience, and each device has a
  live-clipboard switch of its own that pushes what you copy across the moment
  you copy it. There is no account, no server and no relay — Skrepka finds the
  other machine on the local network with Bonjour and talks to it directly.
- **Pairing is a code you compare on both screens.** Both machines show the same
  sixteen hex digits, grouped `A3F2-91BC-D4E7-0182` in a face where `0` and `O`
  differ, and neither pairs until a person confirms on both ends. That
  comparison is the whole man-in-the-middle defence: TLS proves the two ends
  share a tunnel and says nothing about which machine is on the far end, so
  nothing is pre-selected and the button says what it confirms. Devices are
  identified afterwards by a pinned self-signed certificate; a device that
  cannot present the certificate you approved is refused, not re-asked.
- **Everything crosses inside TLS 1.3, and only to a device on the pinned
  list.** The port that serves history accepts approved certificates and nothing
  else. Accepting *new* devices is a second, separate listener that runs only
  while you have asked for it, and it closes itself — on the first pairing that
  succeeds, and on a five-minute expiry — so the window every attack on first
  contact needs is not left standing open because you got distracted.
- **Concealed content never leaves the machine.** A password your manager marked
  `org.nspasteboard.ConcealedType` is filtered out of both paths that could emit
  it — the index a peer browses and the payload it can fetch — so a peer is not
  even told the hash. Entries from apps on your exclusion list, and anything
  carrying a privacy marker, never reached storage to begin with and so cannot
  sync either.
- **Unpairing forgets the device.** Its certificate is dropped, its
  live-clipboard choice goes with it rather than lingering in preferences to
  re-apply if that machine ever pairs again, and anything already synced stays
  where it is.

### Changed

- **Skrepka now uses the network, and says so.** macOS asks for Local Network
  access the first time you switch sharing on, and Skrepka asks once: the
  bring-up stops after discovery, which is the one call that waits for your
  answer rather than failing on it, and publishing and dialling resume by
  themselves the moment you allow it. Decline it and the Sync pane says so with
  a button straight to the right System Settings pane. The whole feature is off
  until you turn it on, and [SECURITY.md](SECURITY.md)'s threat model has been
  rewritten around it.
- **Launch at Login reads launchd rather than a stored copy of it.** The switch
  was a preference that was reconciled only when you clicked it, so it went
  stale after a toggle in System Settings, after an approval granted there, and
  after the app was moved out of `/Applications` — and the card could show
  "Waiting for your approval" above a switch reading off. The preference is
  gone; `SMAppService` is the only authority.

### Fixed

- **Settings and the welcome window take focus, and stay in front until you
  dismiss them.** Skrepka has no Dock icon and never becomes the active app, so
  both windows opened without keyboard focus and the first click elsewhere
  buried them — with no Cmd-Tab entry to dig them back out and, for the welcome
  window, no way to reopen it at all. Both are now non-activating panels that
  float, take key while Skrepka is inactive, and stay visible in Mission
  Control. Alerts and the exclusion-list file picker were lifted with them, so a
  dialog opened from Settings can no longer draw behind the window that asked
  for it.
- **The first-run window opens centred.** It was placed before its content had
  been measured, and grew from that corner — 229pt off centre on the test
  display.
- **The Settings tab bar no longer crowds the traffic lights**, and switching to
  Status no longer redraws every card 17pt narrower. Under legacy scrollers a
  pane tall enough to scroll was laid out beside its scrollbar; the gutter is
  now reserved in every pane, which keeps the scrollbar for anyone who asked for
  one.
- **A copied file is asked about once rather than twice.** Two overlapping
  file-system round trips per captured file are microseconds on a local disk and
  a doubled stall on a path under a mount that has stopped responding — which is
  the case the whole detail pass exists for. It is also an atomic snapshot: the
  two old lookups could disagree about a file deleted between them.
- **A schema migration and the stamp recording it now land together or not at
  all.** A crash between the two left a database carrying the new column and
  still reading the old version, and every subsequent open threw on re-running
  the migration. A store nobody can reopen is worse than an upgrade that never
  happened.

### Known limitations

- **A live-pushed item over 256 KB reaches the other machine's history but not
  its clipboard.** It is in the picker on the far side and pastes normally; it
  simply does not land on the system pasteboard by itself. Below 256 KB — which
  is every text, link and small image — live push carries the bytes inline and
  the clipboard follows.
- **Sync is between machines running Skrepka on your local network.** Two
  devices that cannot see each other over Bonjour cannot pair or exchange
  anything, and there is no relay to fall back on.

## [0.1.3](https://github.com/psoldunov/skrepka/releases/tag/v0.1.3) — 2026-09-06

A copy of several files is one row that knows it holds several files.

### Added

- **A copied picture is called an Image.** A screenshot copied in Finder
  arrives as a `public.file-url` like any other file, so the row read "File"
  beside the picture it was already showing. The kind is now read from the
  file's content type in the same pass that already asks the file system about
  it, and a picture saved without an extension — which reports the generic
  `public.data` and cannot be named that way — is corrected once a thumbnail
  has been drawn out of it. It stays a file-system entry throughout, so no
  stored row loses its identity over the change.
- **A copy of several files is drawn as a stack of their own icons.** The first
  three files are layered front to back, each showing the file's own picture
  where one can be decoded and its `NSWorkspace` icon otherwise — the app's
  artwork, the folder, the PDF, rather than a repeated grey glyph. The row
  keeps a count badge beside the stack, so three layers say "several" whether
  the copy held three files or thirty. All three icons render or none do:
  dropping one that failed would promote the second file to the front and
  picture the wrong file as the leader, so the fallback is the single preview
  the row had before.

### Fixed

- **A copy of several files is no longer stored as one of them.** Only the
  first pasteboard item was ever read, so a three-file copy kept one file URL
  and took its name from Finder's text flavour, which lists the display names
  of the whole selection. The row ran all three names together, reported "3
  lines" it did not have, showed the first file's dimensions, and pasted one
  file. Capture now reads every item's file URL — the shape `NSPasteboard.h`
  names as the replacement for the deprecated `NSFilenamesPboardType` — and the
  entry keeps the whole list beside its payload. It is named from the files it
  holds, identified by the whole set so two selections sharing a first file
  stay two rows, measured across every file, and pasted back as one item per
  file.
- **Naming a large selection is bounded, pasting it is not.** Both file-system
  passes share one time budget and the names stop at a hundred; a selection
  past that ceiling is still counted and still pasted in full, only unnamed
  past the hundredth. Reading the URLs themselves is uncapped — 20,000 of them
  measure 172 ms, inside the poller's cadence — because a row that pastes fewer
  files than it claims is the defect this release fixes.

## [0.1.2](https://github.com/psoldunov/skrepka/releases/tag/v0.1.2) — 2026-09-05

Copied files say what they are and how big they are.

### Added

- **Rows show the size of what was copied.** A file reports the file system's
  answer, an application bundle reports everything inside it — the number
  Finder shows for it too — and an image copied as pasteboard bytes reports its
  richest representation rather than the sum of every format the app put on the
  pasteboard. Sizes use decimal units, so a row and Get Info agree about the
  same file, and they follow the machine's locale. Text, rich text and links
  get no size: the row already says how many lines they are.
- **A copied folder is measured by walking it**, bounded at 250 ms. Past that
  the size is left off entirely rather than shown short — "412 MB" under a
  folder holding 60 GB is worse than no number at all. Symbolic links are
  counted at neither end, and children the file system will not describe are
  skipped rather than failing the measurement.

### Fixed

- **A copied folder is no longer indistinguishable from a copied file.** Finder
  writes one `public.file-url` whether you copied a document, a folder or an
  application, so every such row read "File" and wore a document icon. Folders
  now carry a folder icon and a "Folder" label. Application bundles and
  document packages stay one item with their preview intact, the way Finder
  shows them.
- **Folders recorded before this release correct themselves.** Files and
  folders share a hash domain, so an old entry collapses onto today's capture
  instead of appearing twice, and copying it again fixes the stored kind —
  the same repeat-copy path that already backfills a missing thumbnail.

### Documentation

- Contributing guide, code of conduct, security policy, and issue and pull
  request templates.
- A phase-by-phase plan for a Linux port and LAN clipboard sync, under
  [`docs/linux-sync/`](docs/linux-sync/).

## [0.1.1](https://github.com/psoldunov/skrepka/releases/tag/v0.1.1) — 2026-09-05

The bundle identifier moves from `com.psoldunov.skrepka` to
`dev.soldunov.skrepka`. Nothing else changes.

### Changed

- **Bundle identifier is now `dev.soldunov.skrepka`.** macOS keys per-app state
  to the bundle identifier and this release ships no migration, so upgrading
  from 0.1.0 starts over: history is not carried across, settings reset to
  defaults, Accessibility has to be granted again, and Launch at Login is
  orphaned. The old store stays on disk at
  `~/Library/Application Support/com.psoldunov.skrepka/` — copy it over the new
  folder before first launch to carry the history across, or delete it once you
  are sure you do not want it, since it is the whole history in the clear. The
  dead "Skrepka" entries under System Settings → Privacy & Security →
  Accessibility and under General → Login Items & Extensions can be removed.

## [0.1.0](https://github.com/psoldunov/skrepka/releases/tag/v0.1.0) — 2026-09-05

First release. A clipboard-history manager for macOS 26 that lives in the menu
bar with no Dock icon; ⌘⇧V opens a Liquid Glass picker over whatever app you
are in, without taking focus away from it.

### Added

- Text, rich text, URLs, files and images, with inline image previews.
- Type to filter; ↑↓ to move; ↩ to paste into the app you were using. ⌘1–⌘9
  paste that row outright, ⇧⌘↩ pastes as plain text, ⌘P pins.
- Pinned entries never age out.
- Per-app exclusions, on top of automatically skipping anything a password
  manager marks transient or concealed.
- Retention by item count and age, both configurable.
- No permission is needed to capture history, and none for the global shortcut.
  Accessibility is asked for once, only so Skrepka can synthesise ⌘V into the
  frontmost app; decline it and pasting falls back to copying, which you then
  paste yourself.
