# Skrepka

A clipboard-history manager for macOS 26 and Linux. On the Mac: menu-bar
daemon, no Dock icon, a global hotkey opens a Liquid Glass picker panel over
the frontmost app. On Linux: the `skrepkad` daemon, the `skrepka` CLI, and
`skrepka-gui` — tray icon, picker and Settings in one GTK 4 process. Paired
machines on either platform sync over the local network.

Linux is supported on KDE Plasma (tested on a real Steam Deck), GNOME, sway and
X11 — but GNOME, sway and X11 have only ever run in headless containers. Keep
that distinction in anything you write about them.

The stack is Swift in one SwiftPM package, with no Xcode project: SwiftUI, AppKit
and SwiftData on the Mac, GTK 4 and SQLite on Linux, SwiftNIO with TLS for sync
on both.

Read before you change anything:

- `GLOSSARY.md`: the domain's words. Use them in code, docs and prompts.
- `docs/adr/`: the load-bearing decisions. A change that contradicts one adds an
  ADR that supersedes it. Decisions on sync and the Linux side taken before this
  folder existed are in `docs/linux-sync/open-questions.md`.
- `.ensemblr-factory/verify.md`: the checks a change passes before it is done.

## Build and run

```
scripts/setup.sh      # resolve dependencies, warm the debug build
scripts/run.sh        # build, bundle, sign, launch
scripts/test.sh       # just the test suite; arguments go to `swift test`
scripts/format.sh     # rewrite Sources and Tests with swift-format
scripts/bundle.sh     # build build/Skrepka.app only
scripts/notarize.sh   # build, sign, notarize, staple — the .zip and .dmg a release carries
scripts/make-dmg.sh   # just the notarized .dmg, from the last notarized build
scripts/release-notes.sh <version>  # a CHANGELOG.md section as a GitHub release body
scripts/doctor.sh     # the quality gate — run after every change
scripts/make-icon.sh  # redraw AppIcon.icns from scripts/make-icon.swift; --hicolor, the Linux icons
scripts/regenerate-wayland-protocols.sh  # regenerate Sources/CWaylandProtocols from its XML
scripts/setup-linux.sh  # build skrepkad, skrepka and skrepka-gui, install into ~/.local — Linux only
```

Almost every script in that first block branches on the OS it runs on, so the
same commands — and the same Ensemblr buttons, which are those scripts — work on
a Linux machine without macOS or Xcode. There, `setup.sh`, `test.sh` and
`format.sh` drive the Linux targets through `scripts/linux-env.sh`, `doctor.sh`
hands over to `doctor-linux.sh`, `run.sh` hands over to `run-linux.sh`, and
`bundle.sh`, `notarize.sh` and `make-dmg.sh` refuse to run. Two do not branch:
`release-notes.sh` only rewrites text and needs no toolchain on either platform,
and `make-icon.sh` is macOS-only — it reaches for `xcrun` and `iconutil` without
checking, so on Linux it fails rather than refusing.

Three more run on the Mac alone and belong to no gate:

```
scripts/probe-runbook.sh      # two skrepka-sync-probe peers driven against each other over loopback
scripts/record-demo-macos.sh  # film the Mac half of the README demo over a running Skrepka
scripts/make-demo-gif.sh      # compose both halves into docs/images/demo.gif — needs ffmpeg and ImageMagick
```

The Linux side has its own gate and its own entry points; from a Mac they run
in the container:

```
scripts/linux-env.sh <command>  # run anything with the Linux toolchain, wherever it is
scripts/run-linux.sh         # debug skrepkad + skrepka-gui against this session
scripts/linux.sh <command>   # run anything inside the Linux build image
scripts/linux-image.sh       # build that image, which scripts/linux.sh requires
scripts/doctor-linux.sh      # the Linux quality gate
scripts/build-deck.sh        # the x86_64 release tarballs, .deb and .rpm, each with a .sha256
scripts/build-packages.sh    # just the .deb and .rpm, from the stage build-deck.sh leaves
scripts/pin-release.sh <version> <tarball>  # point the Nix flake, the COPR spec and the pacscript at a release
scripts/pin-master-deps.sh   # re-hash the SwiftPM checkouts the flake's `master` package builds from
scripts/test-copr.sh         # build the COPR package and install it in every Fedora it targets
scripts/publish-copr.sh <version>  # upload it to COPR and wait for the builds
scripts/test-pacstall.sh     # install the pacscript with Pacstall in clean Ubuntu and Debian
scripts/publish-pacstall.sh <version>  # open its pull request in pacstall-programs
scripts/screenshot-settings.sh  # the Settings window and the picker under headless sway
scripts/kde-image.sh         # a headless Plasma 6.4.3 image built from SteamOS 3.8's packages
scripts/kde.sh <command>     # run, screenshot, type or click inside that Plasma session
scripts/kde-smoke.sh         # tray, shortcut, picker and click-away checks against a tarball
scripts/gnome-image.sh       # an Ubuntu 26.04 / GNOME 50 headless test image
scripts/gnome.sh <command>   # run, screenshot, type, click or eval inside GNOME
scripts/gnome-smoke.sh       # install, capture, tray, shortcut, picker and paste checks
scripts/record-demo-linux.sh # film the Linux half of the README demo in that Plasma session
```

`scripts/linux-env.sh` picks the Linux toolchain in this order, unless
`SKREPKA_LINUX_RUNNER=native|nix|container` names one:

- **native** — `swift` 6.3 or newer on PATH *and* pkg-config finding sqlite3,
  wayland-client, xfixes and gtk4-layer-shell-0. A Swift install without those
  headers is skipped, not used.
- **nix** — any x86_64 Linux host with `nix`. `nix/dev-env.nix` is a bubblewrap
  FHS sandbox holding swift.org's Swift 6.4.3 (the build image's release) and
  nixos-24.05's libraries, which are Ubuntu 24.04's versions — glibc 2.39, GLib
  2.80, GTK 4.14, Wayland 1.22, sway 1.9. Built once into `.build-nix/dev-env`
  (the first build downloads about 1 GB) and rebuilt only when `flake.nix`,
  `flake.lock`, `nix/packages.nix` or `nix/dev-env.nix` change. `nix develop`
  opens a shell in it.
- **container** — `scripts/linux.sh`. Always the runner on macOS.

`doctor-linux.sh` and `regenerate-wayland-protocols.sh` re-enter themselves
under that runner. Every runner builds into `.build-linux`. Current nixpkgs is
deliberately not used for the sandbox: against GLib 2.88 and GTK 4.22,
`SkrepkaLinuxUI` does not compile (newer GLib flag enums import as option sets,
and `gdk_texture_new_for_pixbuf` is deprecated), so a native gate there would
check a different thing than the container does.

Release artifacts stay in the container whatever runner is available:
`scripts/build-deck.sh` calls `scripts/linux.sh` directly, because the build
image is what defines the glibc and GTK floor the tarball promises.

`scripts/run-linux.sh` builds `skrepkad` and `skrepka-gui` in debug and runs
both in the foreground against the live desktop session. An installed copy
steps aside for the run — the tray app is asked to `--quit` and
`skrepkad.service` is stopped — and both come back when it ends. The dev daemon
uses `.build-linux/dev-data` and does not sync, so the real history, device key
and peers are untouched; `SKREPKA_DEV_DATA_DIR` and `SKREPKA_DEV_SYNC=1`
change that. It needs the native or nix runner: the container has no display.

The KDE image is the Steam Deck's Desktop Mode without a Deck: the same KWin,
plasmashell, kglobalacceld and portals, down to the package release. Run
`SKREPKA_TARBALL=build/deck/skrepka-linux-x86_64.tar.gz scripts/kde-smoke.sh`
after `scripts/build-deck.sh` before asking anyone to try a build on real
hardware. It renders without a GPU, so blur and other OpenGL-only effects are
missing from its screenshots.

The GNOME image is Ubuntu 26.04 LTS's GNOME 50 session: Mutter runs headless,
Ubuntu's AppIndicator extension hosts the tray, and GNOME's portal backends
handle global shortcuts and remote desktop. It uses Mesa llvmpipe under
OrbStack's amd64 Rosetta translation, so GPU-only Shell effects are not
representative, but application surfaces, focus, shortcuts and portal consent
are exercised through the real compositor.

`install.sh`, at the repository root, is the release installer — what a user
runs, with `curl … | bash`, to download the x86_64 tarball from a GitHub
release, check its SHA-256 and install it. It owns every rule about where files
go, how the unit is enabled and what `--uninstall` removes.
`scripts/setup-linux.sh` is the developer's path: it builds from a checkout and
hands the result to `install.sh --from-dir`, so the two cannot drift. Change
file placement in `install.sh`, building in `setup-linux.sh`.

Together they are the no-root install path for the Linux daemon
(`skrepkad`) and its CLI (`skrepka`): binaries into `~/.local/bin`, a systemd
**user** unit into `~/.config/systemd/user`, a D-Bus activation file so any
client starts the daemon on demand, the GNOME Wayland capture extension into
`~/.local/share/gnome-shell/extensions`, and — when the build has it — the GTK4
desktop app (`skrepka-gui`: tray icon, picker and Settings in one process) with
its launcher and autostart entries, the macOS app icon in the hicolor theme and,
from the Deck tarball, a private `libgtk4-layer-shell` in `~/.local/lib/skrepka`. A user
unit rather than a system one because the daemon needs the session bus and the
Wayland or X11 display, and a system unit has neither. `--uninstall` reverses it and deliberately
leaves the history database and the device key alone — deleting the key
un-pairs the machine from every peer, which is not something an uninstall
should do silently.

The same tarball ships four more ways. `scripts/build-packages.sh` lays its
files out under `/usr` for the `.deb` and `.rpm` (`packaging/nfpm.yaml`), with
no maintainer scripts — change a package's file placement there, not in
`install.sh`. `packaging/copr/skrepka.spec` lays out the same files for
Fedora's COPR, with Fedora's own `gtk4-layer-shell` in place of the bundled
one; a change to one layout wants the same change in the other.
`scripts/publish-copr.sh` uploads it to the `skrepka` project of the COPR
account whose API token is in `~/.config/copr` — `psoldunov/skrepka` for this
repository's releases. `packaging/pacstall/skrepka-deb.pacscript` hands the
`.deb` itself to Pacstall, with no layout of its own, and
`scripts/publish-pacstall.sh` opens each release's pull request in
`pacstall/pacstall-programs`. `flake.nix` and `nix/` repackage it for Nix, with
a NixOS module and a Home Manager module, each `programs.skrepka`. Every
release ends with `scripts/pin-release.sh` and a commit, which pins the flake,
the spec and the pacscript. The flake's `master` package is compiled from the
flake's own commit instead, inside the `nix/dev-env.nix` sandbox; whenever
`Package.resolved` changes, `scripts/pin-master-deps.sh` re-hashes its SwiftPM
checkouts into `nix/pins.json`, and that belongs in the same commit. `packaging/README.md` has the release checklist,
and why SteamOS stays on `install.sh` and nothing ships as a Flatpak.

`scripts/bundle.sh` signs without a secure timestamp, which is fine locally and
fatal for distribution: the notary service rejects it, and the signature dies
when the Developer ID certificate expires. `scripts/notarize.sh` sets
`SKREPKA_NOTARIZE=1`, which turns the timestamp on and makes an ad-hoc fallback
a hard error.

Notarization credentials come from `APPLE_API_KEY_PATH`, `APPLE_API_KEY_ID` and
`APPLE_API_ISSUER` — an App Store Connect API key, the same three variables the
Ensemblr repo's `forge.config.ts` reads, so one `.p8` covers both projects and
CI needs no keychain. Set all three or none; a partial set is an error rather
than a silent fallback. With none set it falls back to a notarytool keychain
profile, `xcrun notarytool store-credentials skrepka`, which wants an
app-specific password instead.

`notarize.sh` reads those three from `.env` in the repository root by itself —
copy `.env.example`, or point `SKREPKA_ENV_FILE` at another repo's `.env`
instead of duplicating a key path. The file is parsed as `KEY=VALUE` data, never
sourced, so nothing in it executes; anything already in the environment wins
over it.

Either way the credential is checked before anything is built — the universal
build and the timestamped signature are minutes of work to spend on a missing
`.p8`.

`scripts/bundle.sh` builds for the host architecture alone.
`SKREPKA_UNIVERSAL=1` builds arm64 + x86_64 instead, and `notarize.sh` sets it:
four Intel Macs still run macOS 26, and an arm64-only `.app` will not launch on
one. The script verifies with `lipo -archs` that every requested slice landed
before it signs.

`bundle.sh` and `notarize.sh` reveal what they built in Finder when they finish.
Set `SKREPKA_REVEAL=0` to suppress it — `run.sh` does, because it launches the
app, and `notarize.sh` does for its inner `bundle.sh` call, because that `.app`
has no ticket yet.

The app icon, the menu bar mark and the in-app artwork are all one drawing,
split across four files in `Sources/SkrepkaCore/Branding/`:

- `PaperclipMark.swift` — the artwork. The coordinate table, transcribed from
  `scripts/paperclip.svg`. **This is the file to edit to change the mark.**
- `MarkPath.swift` — the portable path types the table is written in, plus
  `MarkPath+Bounds.swift` for the bounding box both renderers fit against.
  Platform-free, so Linux can draw the same mark with Cairo (OQ-12).
- `PaperclipPath.swift` — the Core Graphics renderer, and nothing else. Fenced
  with `#if canImport(CoreGraphics)`.

`make-icon.sh` *compiles* `make-icon.swift` with all four branding source files linked in beside it,
so plain `swift scripts/make-icon.swift` no longer works — it takes one file.
Change the mark in one place.

Every script that runs Swift on the Mac pins `DEVELOPER_DIR` to
`/Applications/Xcode.app/Contents/Developer`. The Linux ones — `linux.sh`,
`linux-env.sh`, `linux-image.sh`, `doctor-linux.sh`, `run-linux.sh`,
`build-deck.sh`, `setup-linux.sh`, `install.sh` — do not: their Swift runs
inside the build image, the nix sandbox or on a Linux host, with no Xcode to
pin. On Linux, go through `scripts/linux-env.sh` with `--scratch-path
.build-linux` rather than a bare `swift build`, so every runner shares one
scratch directory. On a Mac, do not build with a bare `swift build`: `xcode-select -p` points at
CommandLineTools, whose toolchain ships no `libSwiftDataMacros.dylib`, so `@Model`
in `Sources/SkrepkaCore/Store/` fails to expand. Mixing the two toolchains also
invalidates `.build/` and forces a full rebuild every time you switch.

`scripts/doctor.sh` is the definition of done — on Linux it runs
`scripts/doctor-linux.sh`, which cannot compile the macOS app target, so a
change to `Sources/Skrepka/` or to shared code worked on from Linux still needs
a Mac run of `scripts/doctor.sh` before it merges, and should say so until it
has had one. Launch with `scripts/run.sh`, not
by executing the binary: TCC attributes permissions to the responsible process,
so a shell-launched binary inherits the terminal's grants instead of exercising
the real permission path.

## Layout

`GLOSSARY.md` has the domain terms the code uses.

- `Sources/SkrepkaCore/` — models, storage, pasteboard, search. Testable, no UI.
  Compiles on both platforms.
- `Sources/SkrepkaSync/` — sync protocol, wire codec, merge engine and the
  history rules every store applies, TLS, and `SyncSession`, the one actor the
  Mac app, `skrepkad` and the probe run sync on. Both platforms.
- `Sources/SkrepkaRules/` — peer status, firewall advice and setting limits,
  decided once for both platforms. Foundation only, so the CLI can use it
  without linking SQLite or the TLS stack.
- `Sources/Skrepka/` — the Mac app: shell, panel, SwiftUI views, platform glue.
- `Sources/SkrepkaLinuxPlatform/`, `SkrepkaDaemon/`, `SkrepkaIPC/`,
  `SkrepkaCLI/`, `SkrepkaLinuxUI/` — the Linux clipboard backends, `skrepkad`,
  its D-Bus interface, `skrepka`, and `skrepka-gui`.
- `Sources/CSQLite/`, `CWaylandClient/`, `CWaylandProtocols/`, `CX11/`,
  `CGtk4/` — the pkg-config shims the Linux targets import, and the Wayland
  protocol bindings `scripts/regenerate-wayland-protocols.sh` generates.
- `Sources/SkrepkaProbe/` and `Sources/skrepka-sync-probe/` — the headless
  second peer sync is exercised against, on either platform.
- `Sources/skrepkad/`, `skrepka-cli/`, `skrepka-gui/` — the Linux executables'
  entry points, with the bring-up binaries `skrepka-clip-probe/`,
  `skrepka-palette-demo/` and `skrepka-settings-demo/` beside them.
- `gnome-extension/` — the GNOME Shell extension that forwards clipboard
  changes to `skrepkad`.
- `Tests/` — Swift Testing, one suite directory per library that has tests;
  `SkrepkaDaemonTests` covers the daemon, its D-Bus interface and the CLI
  together. `Tests/SkrepkaTestSupport/` is what the suites share.

## Gates

Each command checks and changes no tracked file. Rows with `local` run on this
machine, through Ensemblr's compute queue; rows with `CI` run in
`.github/workflows/ci.yml`, on every pull request and on pushes to `master`.

| Gate | Command | Where |
| --- | --- | --- |
| doctor | `scripts/doctor.sh` | local, CI |
| doctor-linux | `scripts/doctor-linux.sh` | CI |

CI runs `doctor` on a Mac, so a green CI `doctor` is the Mac run that a change
made on Linux still owes. `doctor-linux` can also run on a Mac before the push,
once `scripts/linux-image.sh` has built the image.

## Conventions

- `.env.example` lists every environment variable the app reads, except the
  ones the session or shell sets, and the three `APPLE_API_*` credentials of
  `scripts/notarize.sh`. The scripts' own `SKREPKA_*` options are not in it: read
  the script and the `scripts/lib/` files it sources.
- Secrets stay outside the repository: the notarization key at the path `.env`
  names, or a notarytool keychain profile, and the COPR token in
  `~/.config/copr`. A new secret comes from Infisical, an Ensemblr Secret row or
  a CI variable.
- Commit messages are `<type>: <description>`, with the types `CONTRIBUTING.md`
  lists. Commits and pull requests carry no AI attribution.

## Factory

This repo follows the ensemblr-factory repo contract: pack `generic`, base branch
`master`.

| File | Holds |
| --- | --- |
| `.ensemblr-factory/verify.md` | the verify checklist and the visual matrix |
| `.ensemblr/settings.toml` | setup and run scripts, the automations with their ready markers, the tracker scope |
| `.out-of-scope/<slug>.md` | one rejected idea per file; read before proposing one |

A `.out-of-scope/` file:

```markdown
# <Title of the rejected idea>

**Decision:** <one sentence>
**Why:**
- <reason>
**Rejected in:** <item ref or change request>
```

## Rules

@.agents/rules/verify-against-docs.md
@.agents/rules/swift-conventions.md
