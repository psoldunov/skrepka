# Verify checklist

Answer every line that applies as `PASS`, `FAIL: <reason>` or `UNVERIFIABLE: <reason>`, with a path to the evidence. Ids never change; a new line takes the next free number.

## Always

- V1: every local gate in the Gates table of `AGENTS.md` passes on the head commit. Proof: each gate's command and exit code.
- V2: no new commit carries AI attribution. Proof: `git log origin/master..HEAD --format='%an%n%B'`.
- V3: `.env.example` lists every environment variable the change adds, within what the Conventions in `AGENTS.md` keep there. Proof: the diff of `.env.example` beside the new environment reads.
- V4: no secret and no environment-specific URL is hardcoded. Proof: the diff.
- V5: every line of the item's checklist is answered. Proof: the verdict file, one answer per checklist line.

## UI

- V10: every cell of the visual matrix (each width and theme below, each state the change reaches) passes. Proof: `verdict.md` and one screenshot per cell.
- V11: the changed screen matches its source (design, issue or existing screen) side by side. Proof: a screenshot of each.
- V12: the changed screens log no new error, GTK criticals and warnings included. Proof: the app's log output.

## test

- V20: new logic has a test that fails without the change. Proof: the test file and both runs.

## Visual matrix

A change that touches one of these paths is a UI change: every width, state and theme it can reach gets a screenshot and a verdict.

- Paths: `Sources/Skrepka/{Branding,MenuBar,Picker,Settings,Sync,Welcome}/**`, `Sources/Skrepka/Platform/{AccessoryPanel,AppModalWindow,UserAlert}.swift`, `Sources/SkrepkaLinuxUI/{App,Appearance,Branding,Picker,Settings,Tray}/**`, `Sources/SkrepkaLinuxUI/Backend/{CssInstaller,GtkBuild}.swift`, `Sources/SkrepkaCore/{Branding,MenuBar}/**`
- Widths: each window at its own size; on Linux at interface sizes 100% and 150%
- States: default, hover, focus, open, loading, empty, error
- Themes: light, dark

How to capture, since no browser reaches these screens:

- Linux Settings and picker: `scripts/screenshot-settings.sh`, which writes to `build/settings-shots/`. Its 150% shots are dark only and cover General and the picker; the demos it runs take `SKREPKA_DEMO_SCALE`, `SKREPKA_DEMO_APPEARANCE` and `SKREPKA_DEMO_SECTION` for the rest.
- Linux tray, shortcut, click-away and paste: `scripts/kde-smoke.sh` and `scripts/gnome-smoke.sh`, against a tarball from `scripts/build-deck.sh`. `CONTRIBUTING.md` names the GNOME checks that may fail today.
- Mac app: launch with `scripts/run.sh`, then capture the window. A cell that needs an unlocked screen or an Accessibility grant this machine lacks is `UNVERIFIABLE`.
