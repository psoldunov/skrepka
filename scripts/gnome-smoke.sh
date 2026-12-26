#!/usr/bin/env bash
# Smoke-test a Linux release tarball in a fresh Ubuntu 26.04 / GNOME 50 session.
# Evidence: build/gnome/smoke/<run>/{shots,logs,summary.txt}.
# The session's container is removed when the script ends, since an idle
# emulated desktop keeps a CPU busy for as long as it exists; KEEP=1 leaves it
# running, to look at.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)
RELEASE=${SKREPKA_GNOME_RELEASE:-v0.5.1}
ASSET=skrepka-linux-x86_64.tar.gz
RUN_ID=$(date +%Y%m%d-%H%M%S)
RUN_DIR=${REPO}/build/gnome/smoke/${RUN_ID}
RUN=/out/smoke/${RUN_ID}
mkdir -p "${RUN_DIR}"/{input,logs,shots}
start=$SECONDS

if [[ -n ${SKREPKA_TARBALL:-} ]]; then
    [[ -f ${SKREPKA_TARBALL} ]] || { echo "SKREPKA_TARBALL=${SKREPKA_TARBALL} does not exist" >&2; exit 1; }
    SOURCE=${SKREPKA_TARBALL}
else
    CACHE=${REPO}/build/gnome/release/${RELEASE}
    SOURCE=${CACHE}/${ASSET}
    if [[ ! -f ${SOURCE} ]]; then
        mkdir -p "${CACHE}"
        URL=https://github.com/psoldunov/skrepka/releases/download/${RELEASE}/${ASSET}
        curl -fsSL -o "${SOURCE}.part" "${URL}"
        curl -fsSL -o "${SOURCE}.sha256" "${URL}.sha256"
        mv "${SOURCE}.part" "${SOURCE}"
    fi
fi
cp "${SOURCE}" "${RUN_DIR}/input/${ASSET}"
cp scripts/gnome-smoke-lib.sh "${RUN_DIR}/input/"
[[ ! -f ${SOURCE}.sha256 ]] || cp "${SOURCE}.sha256" "${RUN_DIR}/input/${ASSET}.sha256"
echo "subject: ${SOURCE}"
echo "run: build/gnome/smoke/${RUN_ID}"
[[ -n ${KEEP:-} ]] || trap 'scripts/gnome.sh down' EXIT
scripts/gnome.sh up --fresh
session() { scripts/gnome.sh env RUN="${RUN}" bash -s; }
session <<'EOF'
skrepka-gnome-screenshot "${RUN}/shots/0-desktop-ready.png" >/dev/null
EOF

# 1. Install into the fresh container home; no systemd user manager exists.
session <<'EOF' | tee "${RUN_DIR}/logs/1-install.txt"
set -uo pipefail
source "${RUN}/input/gnome-smoke-lib.sh"
cp "${RUN}/input/skrepka-linux-x86_64.tar.gz" /tmp/skrepka-subject.tar.gz
rm -rf /tmp/skrepka-release && mkdir /tmp/skrepka-release
if tar -xzf /tmp/skrepka-subject.tar.gz -C /tmp/skrepka-release \
    && bash /tmp/skrepka-release/*/install.sh --tarball /tmp/skrepka-subject.tar.gz \
        >"${RUN}/logs/install.log" 2>&1; then
    installed=yes
else
    installed=no
fi
pkill -x skrepka-gui 2>/dev/null || true
pkill -x skrepkad 2>/dev/null || true
wait_for "${LIMIT}" gone bus_up
nohup ~/.local/bin/skrepkad >"${RUN}/logs/skrepkad.log" 2>&1 &
wait_for "${LIMIT}" bus_up
nohup dbus-monitor "type=error" \
    "interface=org.freedesktop.portal.RemoteDesktop" \
    "interface=org.freedesktop.portal.Request" \
    "interface=org.freedesktop.portal.Session" \
    >"${RUN}/logs/dbus-portal.log" 2>&1 &
nohup ~/.local/bin/skrepka-gui --background >"${RUN}/logs/skrepka-gui.log" 2>&1 &
echo $! >/tmp/gnome/gui.pid
wait_for "${LIMIT}" gui_running
extension_dir=${XDG_DATA_HOME}/gnome-shell/extensions/skrepka@dev.soldunov
extension_enabled=$(gsettings get org.gnome.shell enabled-extensions 2>/dev/null || true)
if [[ ${installed} == yes ]] \
    && busctl --user status dev.soldunov.Skrepka >/dev/null 2>&1 \
    && [[ -f ${extension_dir}/extension.js ]] \
    && [[ ${extension_enabled} == *"'skrepka@dev.soldunov'"* ]]; then
    echo "RESULT 1 install PASS: daemon, app and enabled GNOME capture extension installed"
else
    echo "RESULT 1 install FAIL: installer, daemon startup or GNOME extension setup failed"
fi
EOF

# A live Wayland Shell does not discover a brand-new extension directory. The
# installer enables its UUID for the next login, which this restart exercises
# without throwing away the clean home we just installed into.
scripts/gnome.sh restart

# 2. Capture from GNOME's server-side Wayland selection and X11 xclip. The
# headless virtual monitor advertises no keyboard to Wayland clients, so a GTK
# client cannot claim wl_data_device; setting a memory selection inside Shell
# drives the same Meta.Selection path the extension observes on a real seat.
session <<'EOF' | tee "${RUN_DIR}/logs/2-capture.txt"
set -uo pipefail
source "${RUN}/input/gnome-smoke-lib.sh"
# Succeeds while the Shell reports the capture extension running.
extension_active() { gnome-extensions info skrepka@dev.soldunov 2>&1 | grep -q 'State: ACTIVE'; }
leave_overview || { echo 'the session stayed in the Overview'; exit 1; }
pkill -x skrepka-gui 2>/dev/null || true
pkill -x skrepkad 2>/dev/null || true
wait_for "${LIMIT}" gone bus_up || { echo 'old daemon kept the D-Bus name'; exit 1; }
# With DISPLAY absent the daemon has no XFIXES fallback, so every native
# Wayland result below can only have arrived through the Shell extension.
nohup env -u DISPLAY ~/.local/bin/skrepkad >"${RUN}/logs/skrepkad-wayland.log" 2>&1 &
wait_for "${LIMIT}" bus_up || { echo 'Wayland-only daemon did not claim the D-Bus name'; exit 1; }
nohup dbus-monitor "type=error" \
    "interface=org.freedesktop.portal.RemoteDesktop" \
    "interface=org.freedesktop.portal.Request" \
    "interface=org.freedesktop.portal.Session" \
    >"${RUN}/logs/dbus-portal.log" 2>&1 &
wait_for "${LIMIT}" extension_active
gnome-extensions info skrepka@dev.soldunov 2>&1
png='GLib.base64_decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")'
wayland_text=no wayland_image=no wayland_file=no x11=no
capture 'gnome wayland capture' wayland_copy 'text/plain;charset=utf-8' "$(utf8 'gnome wayland capture')" \
    && wayland_text=yes
~/.local/bin/skrepka list --json >"${RUN}/logs/list-after-wayland-text.json" 2>>"${RUN}/logs/skrepka-cli.stderr.log"
capture '"kind":"image"' wayland_copy image/png "${png}" && wayland_image=yes
~/.local/bin/skrepka list --json >"${RUN}/logs/list-after-wayland-image.json" 2>>"${RUN}/logs/skrepka-cli.stderr.log"
printf 'gnome wayland file capture' >/tmp/gnome/wayland-capture.txt
capture wayland-capture.txt wayland_copy text/uri-list "$(utf8 'file:///tmp/gnome/wayland-capture.txt\r\n')" \
    && wayland_file=yes
~/.local/bin/skrepka list --json >"${RUN}/logs/list-after-wayland-file.json" 2>>"${RUN}/logs/skrepka-cli.stderr.log"

# Prove X11 capture belongs to the daemon's XFIXES backend, not the Shell
# extension observing an Xwayland client's selection through Mutter.
gnome-extensions disable skrepka@dev.soldunov >/dev/null
extension_disabled=no
wait_for "${LIMIT}" gone extension_active && extension_disabled=yes
pkill -x skrepkad 2>/dev/null || true
wait_for "${LIMIT}" gone bus_up || { echo 'Wayland-only daemon kept the D-Bus name'; exit 1; }
nohup ~/.local/bin/skrepkad >"${RUN}/logs/skrepkad.log" 2>&1 &
wait_for "${LIMIT}" bus_up || { echo 'XFIXES daemon did not claim the D-Bus name'; exit 1; }
capture 'gnome x11 capture' x11_copy 'gnome x11 capture' && x11=yes
~/.local/bin/skrepka list --json >"${RUN}/logs/list-after-x11.json" 2>>"${RUN}/logs/skrepka-cli.stderr.log"
gnome-extensions enable skrepka@dev.soldunov >/dev/null
extension_enabled=no
wait_for "${LIMIT}" extension_active && extension_enabled=yes
# The restarted XFIXES daemon should stop warning once an extension submission
# proves native Wayland capture is covered.
capture 'gnome wayland diagnostics' wayland_copy 'text/plain;charset=utf-8' \
    "$(utf8 'gnome wayland diagnostics')"
nohup ~/.local/bin/skrepka-gui --background >"${RUN}/logs/skrepka-gui.log" 2>&1 &
echo $! >/tmp/gnome/gui.pid
wait_for "${LIMIT}" gui_running
~/.local/bin/skrepka doctor --json >"${RUN}/logs/doctor.json" 2>>"${RUN}/logs/skrepka-cli.stderr.log"
backend=$(jq -r '.session.backendName + "; xwayland=" + (.session.isXWaylandFallback|tostring)' "${RUN}/logs/doctor.json" 2>/dev/null || echo unknown)
wayland_warnings=$(jq '[.problems[] | select(test("XWayland|native Wayland"))] | length' "${RUN}/logs/doctor.json" 2>/dev/null || echo 1)
echo "backend: ${backend}"
echo "stale Wayland warnings after extension submission: ${wayland_warnings}"
echo "GNOME Wayland text: ${wayland_text}; image: ${wayland_image}; file: ${wayland_file}"
echo "X11 client: ${x11}, with the extension disabled: ${extension_disabled}"
if [[ ${extension_enabled}/${wayland_text}/${wayland_image}/${wayland_file} == yes/yes/yes/yes ]] \
    && [[ ${extension_disabled}/${x11}/${wayland_warnings} == yes/yes/0 ]]; then
    echo "RESULT 2 capture PASS: Shell extension captured Wayland text, image and file; XFIXES captured X11 (${backend})"
else
    problem=$(jq -r '.session.problem // "clipboard entries missing"' "${RUN}/logs/doctor.json" 2>/dev/null)
    echo "RESULT 2 capture FAIL: extension inactive or a selection missing (${backend}); ${problem}"
fi
EOF

# 3. StatusNotifierItem registration with Ubuntu's AppIndicator watcher.
session <<'EOF' | tee "${RUN_DIR}/logs/3-tray.txt"
set -uo pipefail
source "${RUN}/input/gnome-smoke-lib.sh"
pid=$(cat /tmp/gnome/gui.pid)
# Succeeds once the watcher lists the app's item; leaves the list in "items".
registered() {
    items=$(busctl --user get-property org.kde.StatusNotifierWatcher /StatusNotifierWatcher \
        org.kde.StatusNotifierWatcher RegisteredStatusNotifierItems 2>/dev/null || true)
    [[ ${items} == *"-${pid}-"* ]]
}
items=
wait_for "${LIMIT}" registered
printf 'watcher: %s\n' "${items}"
skrepka-gnome-screenshot "${RUN}/shots/3-tray.png" >/dev/null
if [[ ${items} == *"-${pid}-"* ]] && gnome-extensions list --enabled | grep ubuntu-appindicators >/dev/null; then
    echo "RESULT 3 tray PASS: ${items}; Ubuntu AppIndicator extension enabled"
else
    echo "RESULT 3 tray FAIL: no Skrepka item in the AppIndicator watcher (${items:-no watcher})"
fi
EOF

# 4. Accept GNOME's GlobalShortcuts dialog via real key events, then press the shortcut.
session <<'EOF' | tee "${RUN_DIR}/logs/4-shortcut.txt"
set -uo pipefail
source "${RUN}/input/gnome-smoke-lib.sh"
title='Add Keyboard Shortcuts'
dialog=no accepted=no bound=no opened=no
wait_for "${LIMIT}" window_open "${title}" && dialog=yes
if [[ ${dialog} == yes ]]; then
    skrepka-gnome-screenshot "${RUN}/shots/4-shortcut-dialog.png" >/dev/null
    accept_dialog "${title}" skrepka-gnome-input key alt+a && accepted=yes
fi
wait_for "${LIMIT}" shortcut_bound && bound=yes
~/.local/bin/skrepka-gui --status
if [[ ${bound} == yes ]]; then
    skrepka-gnome-input key super+shift+v
    wait_for "${LIMIT}" picker_focused && opened=yes
fi
skrepka-gnome-screenshot "${RUN}/shots/4-shortcut-pressed.png" >/dev/null
if [[ ${opened} == yes ]]; then
    echo "RESULT 4 shortcut PASS: GNOME accepted show-picker and a real Super+Shift+V opened it, focused"
else
    echo "RESULT 4 shortcut FAIL: dialog=${dialog}, accepted=${accepted}, bound=${bound}; no focused picker"
    # Do not let the still-modal consent window contaminate picker focus tests.
    pkill -f gnome-control-center-global-shortcuts-provider 2>/dev/null || true
fi
close_picker
EOF

# 5. The picker over a normal app window: context menu, a copy that arrives
# while the menu is up, an Escape that closes only the menu, Delete picked from
# the menu of the entry that arrived, an Escape that closes the picker, then a click
# beside it on the bare desktop and one low on the window under it.
session <<'EOF' | tee "${RUN_DIR}/logs/5-picker.txt"
set -uo pipefail
source "${RUN}/input/gnome-smoke-lib.sh"
cat > /tmp/picker-backdrop.py <<'PY'
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gtk
app = Gtk.Application(application_id="dev.soldunov.PickerBackdrop")
def activate(application):
    window = Gtk.ApplicationWindow(application=application, title="Background Window")
    window.set_default_size(720, 480)
    window.set_child(Gtk.Label(label="The picker should float above this window"))
    window.present()
app.connect("activate", activate)
app.run()
PY
nohup python3 /tmp/picker-backdrop.py >"${RUN}/logs/picker-backdrop.log" 2>&1 &
backdrop=$!
backdrop_ready=no
wait_for "${LIMIT}" window_focused 'Background Window' && backdrop_ready=yes
# Opens the picker from the command line. Exit 0 once it has focus, else 1.
open_picker() {
    ~/.local/bin/skrepka-gui --picker >>"${RUN}/logs/skrepka-gui.log" 2>&1
    wait_for "${LIMIT}" picker_focused
}
# Right-clicks the first row of the picker: the panel hangs 18% down its
# window, and the row starts 50px below that. Exit 0 once the menu is up,
# 1 without a picker window or if no menu appears.
open_row_menu() {
    local geometry
    geometry=$(skrepka-gnome-windows | grep -E "${PICKER_LINE}" | head -1 | cut -d'|' -f3)
    [[ ${geometry} =~ ^([0-9]+),([0-9]+),([0-9]+)x([0-9]+)$ ]] || return 1
    skrepka-gnome-input click $((BASH_REMATCH[1] + BASH_REMATCH[3] / 2)) \
        $((BASH_REMATCH[2] + BASH_REMATCH[4] * 18 / 100 + 80)) secondary
    wait_for "${LIMIT}" menu_open
}
# Clicks Delete, the last item of the open row menu. Exit 1 without a menu.
choose_delete() {
    local geometry
    geometry=$(skrepka-gnome-windows | grep -E '^[^|]*\|\|' | head -1 | cut -d'|' -f3)
    [[ ${geometry} =~ ^([0-9]+),([0-9]+),([0-9]+)x([0-9]+)$ ]] || return 1
    skrepka-gnome-input click $((BASH_REMATCH[1] + BASH_REMATCH[3] / 2)) \
        $((BASH_REMATCH[2] + BASH_REMATCH[4] - 21))
}
# Opens the picker and clicks at $1,$2. Exit 0 once that has closed it, else 1.
click_away() {
    open_picker && skrepka-gnome-input click "$1" "$2" && wait_for "${LIMIT}" gone picker_open
}
mapped=no menu=no stayed=no kept=no deleted=no escaped=no beside=no over=no
open_picker && mapped=yes
skrepka-gnome-screenshot "${RUN}/shots/5-picker-over-window.png" >/dev/null
if open_row_menu; then
    menu=yes
    skrepka-gnome-screenshot "${RUN}/shots/5-picker-context-menu.png" >/dev/null
    # The pause gives the app the time to read the new entry and redraw.
    capture 'gnome arrives under the menu' \
        wayland_copy 'text/plain;charset=utf-8' "$(utf8 'gnome arrives under the menu')" &&
        sleep 5 && menu_open && stayed=yes
    skrepka-gnome-screenshot "${RUN}/shots/5-picker-menu-after-copy.png" >/dev/null
    skrepka-gnome-input key Escape
    wait_for "${LIMIT}" gone menu_open && wait_for "${LIMIT}" picker_focused && kept=yes
    open_row_menu && choose_delete &&
        wait_for "${LIMIT}" history_lacks 'gnome arrives under the menu' && deleted=yes
    wait_for "${LIMIT}" gone menu_open
fi
skrepka-gnome-input key Escape
wait_for "${LIMIT}" gone picker_open && escaped=yes
close_picker
click_away 100 200 && beside=yes
close_picker
click_away 640 630 && over=yes
skrepka-gnome-screenshot "${RUN}/shots/5-after-click-away.png" >/dev/null
close_picker
kill "${backdrop}" 2>/dev/null || true
outcome=${backdrop_ready}/${mapped}/${menu}/${stayed}/${kept}/${deleted}/${escaped}/${beside}/${over}
if [[ ${outcome} == yes/yes/yes/yes/yes/yes/yes/yes/yes ]]; then
    echo "RESULT 5 picker PASS: focused; the menu outlived a copy, Escape closed it alone and its Delete worked, then Escape, a click on the desktop and one on a window each closed the picker"
else
    echo "RESULT 5 picker FAIL: backdrop focused=${backdrop_ready}, focused=${mapped}, menu opened=${menu}, menu kept through a copy=${stayed}, menu Delete worked=${deleted}, first Escape kept picker=${kept}, Escape closed=${escaped}, desktop click closed=${beside}, window click closed=${over}"
fi
EOF

# 6. Auto-paste into a focused native Wayland GTK4 text view.
session <<'EOF' | tee "${RUN_DIR}/logs/6-paste.txt"
set -uo pipefail
source "${RUN}/input/gnome-smoke-lib.sh"
cat > /tmp/paste-target.py <<'PY'
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gtk
path = "/tmp/paste-target.txt"
app = Gtk.Application(application_id="dev.soldunov.Skrepka.PasteTarget")
def activate(application):
    window = Gtk.ApplicationWindow(application=application, title="Skrepka Paste Target")
    window.set_default_size(500, 240)
    view = Gtk.TextView()
    view.get_buffer().connect("changed", lambda b: open(path, "w").write(b.get_text(b.get_start_iter(), b.get_end_iter(), True)))
    window.set_child(view)
    window.present()
    view.grab_focus()
app.connect("activate", activate)
app.run()
PY
rm -f /tmp/paste-target.txt
nohup python3 /tmp/paste-target.py >"${RUN}/logs/paste-target.log" 2>&1 &
wait_for "${LIMIT}" window_focused 'Skrepka Paste Target'
text='gnome automatic paste'
# Succeeds once the target holds the text.
pasted() { grep -q "${text}" /tmp/paste-target.txt; }
# Opens the picker and picks the first row. By the shortcut when it is bound;
# otherwise directly, so that paste is still tested when the shortcut check
# failed, which "shortcut ready" below records.
pick_first() {
    close_picker
    if shortcut_bound; then
        skrepka-gnome-input key super+shift+v
    else
        ~/.local/bin/skrepka-gui --picker >>"${RUN}/logs/skrepka-gui.log" 2>&1
    fi
    wait_for "${LIMIT}" picker_focused && skrepka-gnome-input key alt+1
}
shortcut_ready=no
shortcut_bound && shortcut_ready=yes
capture "${text}" x11_copy "${text}"
pick_first
consent=no accepted=no
wait_for "${LIMIT}" window_open 'Remote Desktop' && consent=yes
if [[ ${consent} == yes ]]; then
    skrepka-gnome-screenshot "${RUN}/shots/6-remote-desktop-consent.png" >/dev/null
    accept_dialog 'Remote Desktop' share_desktop && accepted=yes
fi
first=no retried=no
wait_for "${LIMIT}" pasted && first=yes
if [[ ${first} == no ]]; then
    # A first-use portal can return before focus has gone back to the target.
    # Retry once to tell that race from a portal or session failure.
    wait_for "${LIMIT}" gone window_open 'Remote Desktop'
    pick_first
    wait_for "${LIMIT}" pasted && retried=yes
fi
skrepka-gnome-screenshot "${RUN}/shots/6-paste-result.png" >/dev/null
echo "shortcut ready: ${shortcut_ready}"
echo "consent dialog: ${consent}, accepted: ${accepted}"
echo "target text: $(cat /tmp/paste-target.txt 2>/dev/null)"
echo "app paste log:"
grep -a 'paste:' "${RUN}/logs/skrepka-gui.log" || true
echo "portal traffic:"
grep -a -E 'member=(CreateSession|SelectDevices|Start|NotifyKeyboardKeycode|Response)|uint32 [012]|error_name=' \
    "${RUN}/logs/dbus-portal.log" || true
if [[ ${first} == yes ]]; then
    echo "RESULT 6 paste PASS: GNOME granted RemoteDesktop and the first Ctrl+V reached the GTK4 target"
elif [[ ${retried} == yes ]]; then
    echo "RESULT 6 paste FAIL: GNOME granted RemoteDesktop but the first Ctrl+V missed; one retry reached the target"
else
    echo "RESULT 6 paste FAIL: the text never reached the target (consent=${consent}, accepted=${accepted})"
fi
EOF

# 7. Copy a formatted entry as plain text. The daemon writes the clipboard itself
# and the extension hands that write back, which must not become a second entry.
session <<'EOF' | tee "${RUN_DIR}/logs/7-plain-copy.txt"
set -uo pipefail
source "${RUN}/input/gnome-smoke-lib.sh"
cat > /tmp/formatted-copy.py <<'PY'
import gi
gi.require_version("Gtk", "4.0")
gi.require_version("Gdk", "4.0")
from gi.repository import Gdk, GLib, Gtk
def offer(kind, data): return Gdk.ContentProvider.new_for_bytes(kind, GLib.Bytes.new(data))
app = Gtk.Application(application_id="dev.soldunov.Skrepka.FormattedCopy")
def activate(application):
    window = Gtk.ApplicationWindow(application=application, title="Formatted Copy")
    window.present()
    window.get_clipboard().set_content(Gdk.ContentProvider.new_union([
        offer("text/html", b"<b>gnome formatted copy</b>"),
        offer("text/plain;charset=utf-8", b"gnome formatted copy"),
    ]))
app.connect("activate", activate)
app.run()
PY
# An X11 client, which may claim the clipboard without having had any input.
GDK_BACKEND=x11 nohup python3 /tmp/formatted-copy.py >"${RUN}/logs/formatted-copy.log" 2>&1 &
# Prints the history as JSON.
history_json() { ~/.local/bin/skrepka list --limit 100 --json 2>>"${RUN}/logs/skrepka-cli.stderr.log"; }
# Succeeds once the formatted entry is listed with its HTML; leaves its hash in "entry".
formatted_listed() {
    entry=$(history_json | jq -r '.clips[] | select(.preview == "gnome formatted copy"
        and any(.representations[]; test("html"))) | .contentHash')
    [[ -n ${entry} ]]
}
# Succeeds once the clipboard offers the text without the HTML.
clipboard_plain() {
    local targets
    targets=$(xclip -selection clipboard -o -t TARGETS) && ! grep -q text/html <<<"${targets}"
}
bus=/tmp/gnome/plain-copy-bus.log
text=$(printf 'gnome formatted copy' | base64)
# Succeeds once the daemon has answered the extension's Submit of the plain
# text: the call that carries it without the HTML, and the reply to its serial.
submission_answered() {
    local sender serial
    read -r sender serial < <(awk -v text="${text}" '
        /^method call .*member=Submit$/ { header = $0; next }
        header != "" && index($0, text) && !index($0, "text/html") { print header; exit }
        { header = "" }' "${bus}" | sed -n 's/.* sender=\(:[0-9.]*\) .* serial=\([0-9]*\) .*/\1 \2/p')
    [[ -n ${serial} ]] && grep -Eq "^method return .* destination=${sender} .* reply_serial=${serial}$" "${bus}"
}
entry= before= after= formatted=no written=no answered=no followed=no
wait_for "${LIMIT}" formatted_listed && formatted=yes
if [[ ${formatted} == yes ]]; then
    before=$(history_json | jq .total)
    stdbuf -oL dbus-monitor --session >"${bus}" 2>&1 &
    monitor=$!
    wait_for "${LIMIT}" test -s "${bus}"
    ~/.local/bin/skrepka copy --plain "${entry}"
    wait_for "${LIMIT}" clipboard_plain && written=yes
    # A copy made sooner would replace the write within the extension's
    # debounce, and it would never be submitted.
    wait_for "${LIMIT}" submission_answered && answered=yes
    capture 'gnome after plain copy' wayland_copy 'text/plain;charset=utf-8' "$(utf8 'gnome after plain copy')" \
        && followed=yes
    after=$(history_json | jq '[.clips[] | select(.preview != "gnome after plain copy")] | length')
    kill "${monitor}"
    cp "${bus}" "${RUN}/logs/plain-copy-bus.log"
fi
history_json >"${RUN}/logs/list-after-plain-copy.json"
if [[ ${written}/${answered}/${followed} == yes/yes/yes && ${after} == "${before}" ]]; then
    echo "RESULT 7 plain copy PASS: written as plain text; the history kept its ${before} entries"
else
    echo "RESULT 7 plain copy FAIL: formatted entry=${formatted}, written=${written}, submitted=${answered}," \
        "next copy=${followed}, entries ${before:-?} before and ${after:-?} after"
fi
EOF

scripts/gnome.sh bash -c "mkdir -p '${RUN}/logs/session' && cp /tmp/gnome/logs/*.log '${RUN}/logs/session/'"
{
    echo "subject: ${SOURCE}"
    echo "duration: $((SECONDS - start))s"
    echo "session: $(scripts/gnome.sh bash -lc "gnome-shell --version; dpkg-query -W mutter-common xdg-desktop-portal xdg-desktop-portal-gnome libgtk-4-1 libglib2.0-0t64 libgl1-mesa-dri" | tr '\n' '; ')"
    grep -h '^RESULT' "${RUN_DIR}"/logs/[1-7]-*.txt || [[ $? -eq 1 ]]
} >"${RUN_DIR}/summary.txt"
cat "${RUN_DIR}/summary.txt"
echo "evidence: build/gnome/smoke/${RUN_ID}/"
missing=
for check in 1 2 3 4 5 6 7; do grep -q "^RESULT ${check} " "${RUN_DIR}/summary.txt" || missing="${missing} ${check}"; done
[[ -z ${missing} ]] || { echo "no result from check(s):${missing}" >&2; exit 1; }
# The screenshots are half of every result, and a capture that failed inside
# the session still leaves its check's PASS line behind. These six are taken on
# every run, whatever the checks found; the consent and menu shots are not.
absent=
for shot in 0-desktop-ready 3-tray 4-shortcut-pressed 5-picker-over-window 5-after-click-away 6-paste-result; do
    [[ -s "${RUN_DIR}/shots/${shot}.png" ]] || absent="${absent} ${shot}.png"
done
[[ -z ${absent} ]] || { echo "missing or empty screenshot(s):${absent}" >&2; exit 1; }
! grep -q '^RESULT .* FAIL' "${RUN_DIR}/summary.txt"
