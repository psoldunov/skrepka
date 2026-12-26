# shellcheck shell=bash
#
# The bookkeeping scripts/doctor.sh and scripts/doctor-linux.sh share. Sourced
# from the repository root, never run: a check that fails or cannot run is
# recorded here, and the gate reports both lists at its end.

# shellcheck source=scripts/lib/shell.sh
source scripts/lib/shell.sh || exit 1

FAILED=()
# shellcheck disable=SC2034 # filled and read by the gates
SKIPPED=()

# red MESSAGE — prints a failure line.
red() { printf '\033[31m%s\033[0m\n' "$1"; }

# yellow MESSAGE — prints a warning line.
yellow() { printf '\033[33m%s\033[0m\n' "$1"; }

# check NAME COMMAND... — runs the command under a heading, and adds NAME to
# FAILED when it fails. The gate carries on either way.
check() {
	local name="$1"
	shift
	bold "${name}"
	if "$@"; then
		return 0
	fi
	FAILED+=("${name}")
}
