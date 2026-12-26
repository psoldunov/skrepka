# shellcheck shell=bash
#
# Restarts Skrepka inside the KDE session. scripts/kde-smoke.sh and
# scripts/record-demo-linux.sh copy this into a run's input folder and source
# it there, since the container has no copy of scripts/.

# restart_skrepka LOG_DIR — stops the daemon and the app, then starts both, each
# writing its output into LOG_DIR. Leaves the app's pid in $!.
#
# install.sh starts the app with its output to /dev/null, and the app
# D-Bus-activates the daemon, so both are started again to keep their stderr.
# The container has no systemd user manager to run the unit, so the daemon is
# started the way the unit would, before the app.
restart_skrepka() {
	local logs="$1"
	pkill -x skrepka-gui || true
	pkill -x skrepkad || true
	for _ in $(seq 40); do
		pgrep -x 'skrepka-gui|skrepkad' > /dev/null || break
		sleep 0.25
	done
	nohup ~/.local/bin/skrepkad > "${logs}/skrepkad.log" 2>&1 &
	for _ in $(seq 40); do
		busctl --user status dev.soldunov.Skrepka > /dev/null 2>&1 && break
		sleep 0.25
	done
	nohup ~/.local/bin/skrepka-gui --background > "${logs}/skrepka-gui.log" 2>&1 &
}
