# shellcheck shell=bash
#
# The installed-package checks scripts/test-copr.sh and scripts/test-pacstall.sh
# share. Mounted into their containers and sourced there, after the check script
# has defined `fail MESSAGE`, which exits.

# check_skrepka_install VERSION LICENSE_PATH — checks that the three binaries
# run and resolve every library, that skrepkad reports VERSION, that the unit
# and the D-Bus file point at /usr/bin and that the packaged files, LICENSE_PATH
# among them, are not empty. Calls `fail` on the first check that does not hold.
check_skrepka_install() {
	local version="$1" license="$2" daemon_version missing path
	daemon_version="$(skrepkad --version)"
	[[ "${daemon_version}" == "skrepkad ${version}"* ]] || fail "skrepkad --version printed '${daemon_version}'."
	# The CLI has no --version; help exercises the same startup. skrepka-gui's
	# --help prints its usage before GTK is touched, so it needs no display.
	skrepka help > /dev/null || fail "skrepka help failed."
	skrepka-gui --help > /dev/null || fail "skrepka-gui --help failed."

	# grep exits 1 when no library is missing, the good case.
	missing="$(ldd /usr/bin/skrepkad /usr/bin/skrepka /usr/bin/skrepka-gui | grep 'not found')" \
		|| [[ $? == 1 ]] || fail "ldd could not read the binaries."
	[[ -z "${missing}" ]] || fail "unresolved libraries:
${missing}"

	grep -Fxq 'ExecStart=/usr/bin/skrepkad' /usr/lib/systemd/user/skrepkad.service \
		|| fail "the user unit does not start /usr/bin/skrepkad."
	grep -Fxq 'Exec=/usr/bin/skrepkad' /usr/share/dbus-1/services/dev.soldunov.Skrepka.service \
		|| fail "the D-Bus activation file does not start /usr/bin/skrepkad."
	for path in \
		/usr/share/applications/dev.soldunov.Skrepka.App.desktop \
		/etc/xdg/autostart/dev.soldunov.Skrepka.App.desktop \
		/usr/share/icons/hicolor/256x256/apps/dev.soldunov.Skrepka.App.png \
		/usr/share/icons/hicolor/scalable/status/skrepka-tray.svg \
		/usr/share/gnome-shell/extensions/skrepka@dev.soldunov/metadata.json \
		"${license}"; do
		[[ -s "${path}" ]] || fail "${path} is missing."
	done
}
