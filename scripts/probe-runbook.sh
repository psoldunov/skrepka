#!/usr/bin/env bash
#
# Two skrepka-sync-probe peers, driven against each other over loopback.
#
# This is the half of docs/linux-sync/phase-3-runbook.md that does not need a
# person at the keyboard: pairing and refusing a pairing, history in both
# directions, live push and the platform rule that governs it, pins, deletions
# that stay deleted, and unpairing. The steps that need a real pasteboard, a
# password manager or a second physical machine are not here and cannot be —
# see the runbook.
#
# It is deliberately NOT part of scripts/doctor.sh. It starts two processes,
# opens sockets, and waits on wall-clock time; a gate that does those things
# fails for reasons that have nothing to do with the change under test.
#
#   scripts/probe-runbook.sh              both scenarios
#   scripts/probe-runbook.sh cross        cross-platform pair only
#   scripts/probe-runbook.sh apple        two-Apple-devices pair only
#   KEEP=1 scripts/probe-runbook.sh       leave the working directory behind

set -uo pipefail

cd "$(dirname "$0")/.."
if [[ "$(uname -s)" == "Darwin" ]]; then
	export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
else
	unset DEVELOPER_DIR
fi

BIN="${BIN:-.build/debug/skrepka-sync-probe}"
SCENARIO="${1:-all}"

bold() { printf '\n\033[1m▸ %s\033[0m\n' "$1"; }
pass() { printf '\033[32m  ✓ %s\033[0m\n' "$1"; }
fail() { printf '\033[31m  ✗ %s\033[0m\n' "$1"; FAILED=$((FAILED + 1)); }

FAILED=0

if [[ ! -x "${BIN}" ]]; then
	echo "building the probe…"
	swift build --product skrepka-sync-probe > /dev/null || exit 1
	BIN=$(swift build --product skrepka-sync-probe --show-bin-path)/skrepka-sync-probe
fi
BIN="$(cd "$(dirname "${BIN}")" && pwd)/$(basename "${BIN}")"

# Two peers, each reading commands from a fifo held open for the run.
#
# `exec <>` rather than `exec >`: opening a fifo write-only blocks until a reader
# arrives, and the reader is the process this has not started yet.
# start_peers <alpha-platform> <beta-platform> [existing-workdir]
#
# Passing a directory relaunches two peers against stores they already have,
# which is what makes "they reconnect without asking again" testable.
start_peers() {
	WORK="${3:-$(mktemp -d "${TMPDIR:-/tmp}/skrepka-probe.XXXXXX")}"
	rm -f "${WORK}/a.in" "${WORK}/b.in"
	mkfifo "${WORK}/a.in" "${WORK}/b.in"
	exec 3<> "${WORK}/a.in"
	exec 4<> "${WORK}/b.in"

	(cd "${WORK}" && "${BIN}" run --dir ./a --name alpha --platform "$1" --pair --confirm-pairing \
		> a.out 2>&1 < a.in) &
	PEER_A=$!
	(cd "${WORK}" && "${BIN}" run --dir ./b --name beta --platform "$2" \
		> b.out 2>&1 < b.in) &
	PEER_B=$!
	sleep 2

	A_PAIR=$(grep -o 'pairing  port [0-9]*' "${WORK}/a.out" | head -1 | awk '{print $3}')
	A_SYNC=$(grep -o 'sync     port [0-9]*' "${WORK}/a.out" | head -1 | awk '{print $3}')
	A_DEVICE=$(grep -o '^device   [0-9a-f]*' "${WORK}/a.out" | head -1 | awk '{print $2}')
	B_SYNC=$(grep -o 'sync     port [0-9]*' "${WORK}/b.out" | head -1 | awk '{print $3}')
	B_DEVICE=$(grep -o '^device   [0-9a-f]*' "${WORK}/b.out" | head -1 | awk '{print $2}')
}

# stop_peers [keep]
#
# `keep` leaves the working directory for a relaunch. Otherwise it goes, unless
# KEEP is set in the environment.
stop_peers() {
	say_a quit
	say_b quit
	sleep 1
	kill "${PEER_A}" "${PEER_B}" 2> /dev/null
	wait 2> /dev/null
	exec 3>&- 4>&-
	if [[ -n "${1:-}" ]]; then return; fi
	if [[ -n "${KEEP:-}" ]]; then
		echo "  logs: ${WORK}"
	else
		rm -r "${WORK}"
	fi
}

# point_a_at_b
#
# Tells alpha where beta listens, once the two are paired. `connect` gives beta
# alpha's address, but there is no mDNS here to give alpha beta's: without this
# alpha's own link stays down, and its pushes and `sync` reach nobody.
point_a_at_b() {
	say_a "address ${B_DEVICE} 127.0.0.1 ${B_SYNC}"
	sleep 2
}

say_a() { printf '%s\n' "$*" >&3; }
say_b() { printf '%s\n' "$*" >&4; }

# expect <name> <file> <pattern>
expect() {
	if grep -q -- "$3" "${WORK}/$2"; then pass "$1"; else fail "$1 (no /$3/ in $2)"; fi
}

# refute <name> <file> <pattern>
refute() {
	if grep -q -- "$3" "${WORK}/$2"; then fail "$1 (found /$3/ in $2)"; else pass "$1"; fi
}

# latest_list <file>
#
# The newest `list` a peer printed, header included. `expect` searches the whole
# log, which cannot tell "pinned" now from "pinned" three commands ago — and an
# unpin is exactly the case where the old answer is still in the file.
latest_list() {
	local start
	start=$(grep -n '^syncable: ' "${WORK}/$1" | tail -1 | cut -d: -f1)
	[[ -n "${start}" ]] && tail -n "+${start}" "${WORK}/$1"
}

# poll_for <name> <a|b> <command> <file> <pattern> [seconds]
#
# Asks a peer `command` until `pattern` shows up in its output, or gives up.
#
# For an assertion whose subject is a peer's own retry loop rather than a command
# this script sent. Two things make a fixed sleep wrong here. The delay is not
# fixed — `PeerLink.retryDelays` grows 2 → 5 → 15 → 60, so any single number
# either lands in a bucket and fails or is padded to the worst case and slows
# every clean run. And the probe only *prints* a link's state when asked: it is
# `peers` that renders the link, so waiting without asking again watches a
# file nothing is writing to.
poll_for() {
	local name="$1" peer="$2" command="$3" file="$4" pattern="$5"
	local deadline=$((SECONDS + ${6:-40}))
	while ((SECONDS < deadline)); do
		"say_${peer}" "${command}"
		sleep 2
		if grep -q -- "${pattern}" "${WORK}/${file}"; then
			pass "${name}"
			return
		fi
	done
	fail "${name} (no /${pattern}/ in ${file} within ${6:-40}s)"
}

# MARK: - Cross-platform: the pair live push exists for

# scenario_cross
#
# Drives a Linux and a macOS peer through pairing, history, live push, pins, a
# deletion and a relaunch. Takes no arguments. Each check prints its result, and
# one that fails adds to FAILED; the scenario itself always runs to the end.
#
# Steps 6 and 7 look for a row that has to stay as well as for what has to go:
# an entry lost altogether, or a list that could not be read, would otherwise
# pass as an unpin or a deletion that worked.
#
# The relaunch runs against the same two stores, so it is about what survived
# being written down: the device identity, the pin and the history. It truncates
# the logs, so an equal `device` line means the certificate came back off disk,
# and a different one that every peer which pinned it now meets a stranger.
#
# The platform arrives in `hello`, which a pairing connection may not carry, so
# beta knows it only once the first handshake has replaced what pairing recorded.
scenario_cross() {
	bold "cross-platform pair — linux ↔ macos"
	start_peers linux macos

	say_b "connect 127.0.0.1 ${A_PAIR} ${A_SYNC} ${A_DEVICE}"
	sleep 3
	expect "step 1 — both ends derive the same code" a.out "pairing request"
	CODE=$(grep -o 'code    [0-9A-F-]*' "${WORK}/a.out" | head -1 | awk '{print $2}')
	say_a accept
	sleep 4
	expect "step 1 — the code the initiator saw is the same one" b.out "code was ${CODE}"
	expect "step 1 — the initiator pinned the peer" b.out "paired with"
	point_a_at_b
	say_b peers
	sleep 2
	expect "the handshake replaces the unknown platform pairing recorded" b.out "alpha (linux)"

	say_a "add hello from alpha"
	sleep 3
	expect "step 4 — a live push lands on the cross-platform peer" b.out "^live push  "
	say_b "add hello from beta"
	sleep 3
	say_a sync
	say_b sync
	sleep 4
	say_a list
	say_b list
	sleep 2
	expect "step 3 — history reaches alpha" a.out "hello from beta"
	expect "step 3 — history reaches beta" b.out "hello from alpha"

	say_b "pin b4b7"
	sleep 1
	say_a sync
	sleep 4
	say_a list
	sleep 2
	expect "step 6 — a pin propagates" a.out "pinned"

	say_b "unpin b4b7"
	sleep 1
	say_a sync
	sleep 4
	say_a list
	sleep 2
	if ! latest_list a.out | grep '^  b4b7[0-9a-f]\{8\}  ' > /dev/null; then
		fail "step 6 — an unpin propagates (alpha no longer lists b4b7)"
	elif latest_list a.out | grep '^  [0-9a-f]\{12\}  pinned' > /dev/null; then
		fail "step 6 — an unpin propagates (alpha still shows a pin)"
	else
		pass "step 6 — an unpin propagates"
	fi

	say_a "delete a3a3"
	sleep 1
	say_a sync
	say_b sync
	sleep 5
	say_b sync
	sleep 4
	say_b list
	sleep 2
	if ! latest_list b.out | grep '^  b4b7[0-9a-f]\{8\}  ' > /dev/null; then
		fail "step 7 — a deletion is not resurrected by a later sync (beta no longer lists b4b7)"
	elif latest_list b.out | grep '^  a3a3[0-9a-f]\{8\}  ' > /dev/null; then
		fail "step 7 — the deleted item came back"
	else
		pass "step 7 — a deletion is not resurrected by a later sync"
	fi

	local kept="${WORK}"
	local identity
	identity=$(grep -o '^device   [0-9a-f]*' "${WORK}/a.out" | head -1 | awk '{print $2}')
	stop_peers keep
	start_peers linux macos "${kept}"
	sleep 3
	say_a peers
	say_b peers
	say_a list
	sleep 3
	expect "step 1 — the identity survives a relaunch" a.out "^device   ${identity}"
	expect "step 1 — the pin survives, and no sheet is raised again" b.out "^  paired  "
	refute "step 1 — nothing asked to pair a second time" b.out "pairing request"
	expect "history survives a relaunch" a.out "hello from beta"

	stop_peers
}

# MARK: - Two Apple devices: the pair live push must stay out of

# scenario_apple
#
# Drives two macOS peers through a refused pairing, an accepted one, history
# without live push, and unpairing. Takes no arguments. Each check prints its
# result, and one that fails adds to FAILED; the scenario itself always runs to
# the end.
#
# `peers` prints a `paired` row only once a pairing is accepted, which is what
# the refutes of step 2 rely on. After the unpair, the ex-peer's handshake is
# refused at TLS at a moment of its own choosing, so that check asks until it
# has happened.
scenario_apple() {
	bold "two Apple devices — macos ↔ macos"
	start_peers macos macos

	say_b "connect 127.0.0.1 ${A_PAIR} ${A_SYNC} ${A_DEVICE}"
	sleep 3
	say_a reject
	sleep 3
	say_a peers
	say_b peers
	sleep 2
	expect "step 2 — the refusal reaches the initiator" b.out "declined the pairing"
	refute "step 2 — nothing is paired on the refusing end" a.out "^  paired  "
	refute "step 2 — nothing is paired on the asking end" b.out "^  paired  "

	say_b "connect 127.0.0.1 ${A_PAIR} ${A_SYNC} ${A_DEVICE}"
	sleep 3
	say_a accept
	sleep 4
	point_a_at_b
	say_b "add hello from beta"
	sleep 3
	say_a sync
	sleep 4
	say_a list
	sleep 2
	expect "step 11 — history still crosses between two Macs" a.out "hello from beta"
	refute "step 11 — live push does not, because Universal Clipboard does" a.out "^live push  "

	say_a peers
	sleep 2
	expect "step 11 — the row says the default is being followed" a.out "live push: followsPlatformDefault"
	PEER=$(grep -o '^  paired  [0-9a-f]*' "${WORK}/a.out" | head -1 | awk '{print $2}')
	say_a "unpair ${PEER}"
	sleep 3
	expect "step 12 — the pin is forgotten" a.out "forgot "
	say_b sync
	poll_for "step 12 — the ex-peer's certificate is no longer accepted" \
		b peers b.out "sslError\|handshakeIncomplete\|closed before the TLS handshake completed"

	stop_peers
}

case "${SCENARIO}" in
	cross) scenario_cross ;;
	apple) scenario_apple ;;
	all)
		scenario_cross
		scenario_apple
		;;
	*)
		echo "usage: scripts/probe-runbook.sh [cross|apple|all]"
		exit 2
		;;
esac

printf '\n'
if ((FAILED)); then
	printf '\033[31m✗ %d check(s) failed\033[0m\n' "${FAILED}"
	exit 1
fi
printf '\033[32m✓ probe runbook clean\033[0m\n'
