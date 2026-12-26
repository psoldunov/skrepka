# shellcheck shell=bash
# Waiting helpers for scripts/gnome-smoke.sh, sourced inside the GNOME session.
# The session is emulated and can run many times slower on a loaded host, so a
# step waits for the state it needs, with a generous limit, rather than a time.

LIMIT=90
PICKER_LINE='^[^|]*\|dev\.soldunov\.Skrepka\.App\|'

# Runs "$2"... until it succeeds. Fails after $1 seconds.
wait_for() {
    local end=$((SECONDS + $1))
    shift
    until "$@" >/dev/null 2>&1; do
        ((SECONDS < end)) || return 1
        sleep 0.5
    done
}

# Succeeds when "$@" fails, to wait for something to go away.
gone() { ! "$@"; }

# Succeeds while the daemon holds its bus name.
bus_up() { busctl --user status dev.soldunov.Skrepka; }
# Asks the bus, never `skrepka-gui --status`: sent before the app has registered,
# that call becomes the instance itself and the app under test never starts.
gui_running() { busctl --user status dev.soldunov.Skrepka.App; }
# Succeeds once the app reports the global shortcut bound.
shortcut_bound() { ~/.local/bin/skrepka-gui --status | grep -q '^shortcut: bound'; }
# Succeeds while Mutter lists a picker window.
picker_open() { skrepka-gnome-windows | grep -Eq "${PICKER_LINE}"; }
# Succeeds while the picker window has keyboard focus.
picker_focused() { skrepka-gnome-windows | grep -Eq "${PICKER_LINE}.*\|active$"; }
# Succeeds while the row menu is up: a popover is a Mutter window of its own,
# with no class.
menu_open() { skrepka-gnome-windows | grep -Eq '^[^|]*\|\|'; }
# Succeeds while a window titled exactly $1 has a size.
window_open() { skrepka-gnome-windows | grep -q "^$1|.*x[1-9]"; }
# Succeeds while the window titled exactly $1 has keyboard focus.
window_focused() { skrepka-gnome-windows | grep -q "^$1|.*|active$"; }

# Asks the Shell to hide the Overview; succeeds once it is hidden.
overview_left() {
    [[ $(skrepka-gnome-eval 'Main.overview.hide(); Main.overview.visible') == false ]]
}

# Leaves the Overview a session starts in, where no window can take focus, and
# stops a virtual pointer crossing the top left corner from opening it again.
# Exit 1 if it stays up.
leave_overview() {
    gsettings set org.gnome.desktop.interface enable-hot-corners false
    wait_for "${LIMIT}" overview_left
}

# Closes an open picker and waits until it is gone.
close_picker() {
    if picker_open; then ~/.local/bin/skrepka-gui --picker; fi
    wait_for "${LIMIT}" gone picker_open
}

# Focuses the dialog titled $1 and runs "$2"... on it until it has closed.
accept_dialog() {
    local title=$1
    shift
    for _ in 1 2 3; do
        skrepka-gnome-eval "global.get_window_actors().map(a => a.meta_window)
            .find(w => w.get_title() === '${title}')?.activate(global.get_current_time()); 'ok'" >/dev/null
        wait_for "${LIMIT}" window_focused "${title}" || continue
        "$@"
        wait_for 30 gone window_open "${title}" && return 0
    done
    return 1
}

# Turns on the Remote Desktop dialog's Allow Remote Interaction switch and
# clicks Share, which stays insensitive while the switch is off. Clicked rather
# than typed: a key that lands elsewhere can reach Cancel and refuse for good.
share_desktop() {
    local geometry
    geometry=$(skrepka-gnome-windows | grep '^Remote Desktop|' | head -1 | cut -d'|' -f3)
    [[ ${geometry} =~ ^([0-9]+),([0-9]+),([0-9]+)x ]] || return 1
    skrepka-gnome-input click $((BASH_REMATCH[1] + BASH_REMATCH[3] - 85)) $((BASH_REMATCH[2] + 157))
    skrepka-gnome-input click $((BASH_REMATCH[1] + BASH_REMATCH[3] - 48)) $((BASH_REMATCH[2] + 22))
}

# Puts $2, a JavaScript byte array, on GNOME's Wayland clipboard as type $1.
wayland_copy() {
    skrepka-gnome-eval "const Meta = imports.gi.Meta; const GLib = imports.gi.GLib;
        globalThis.skrepkaSmokeSource = Meta.SelectionSourceMemory.new('$1', new GLib.Bytes($2));
        global.display.get_selection().set_owner(
            Meta.SelectionType.SELECTION_CLIPBOARD, globalThis.skrepkaSmokeSource); 'set'" >/dev/null
}

# The JavaScript byte array holding the text $1, for wayland_copy.
utf8() { printf 'new TextEncoder().encode("%s")' "$1"; }

# Puts the text $1 on the X11 clipboard.
x11_copy() { printf '%s' "$1" | xclip -selection clipboard; }

# Succeeds once the history lists something matching $1.
history_holds() {
    local listing
    listing=$(~/.local/bin/skrepka list --json) || return 1
    grep -q "$1" <<<"${listing}"
}

# Succeeds once a successful history listing contains nothing matching $1.
history_lacks() {
    local listing
    listing=$(~/.local/bin/skrepka list --json) || return 1
    ! grep -q "$1" <<<"${listing}"
}

# Copies with "$2"... until the history holds $1: a watcher that has only just
# started may miss a copy, and only another copy tells it again.
capture() {
    local marker=$1 end=$((SECONDS + LIMIT))
    shift
    until history_holds "${marker}"; do
        ((SECONDS < end)) || return 1
        "$@"
        wait_for 5 history_holds "${marker}" || true
    done
}
