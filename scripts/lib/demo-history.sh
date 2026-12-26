# shellcheck shell=bash
#
# The history both halves of the README demo show, for
# scripts/record-demo-macos.sh and scripts/record-demo-linux.sh. The story is
# one history synced between a Mac and a Deck, so both seed these entries in
# this order. Sourced, never run: it only sets HISTORY.
#
# Each entry is a kind, a tab and a value, oldest first, so the last line is the
# picker's top row. Nine is what the picker shows before it runs out of height,
# which is what keeps the operator's own clipboard out of the shot.

# shellcheck disable=SC2034 # read by the scripts that source this
HISTORY=(
	$'text\tgit rebase --onto master feature~3 feature'
	$'text\tdocs/linux-sync/phase-7-linux-gui.md'
	$'image\tradial-sky-blue.png'
	$'text\tswift test --parallel'
	$'text\tShip the Linux tarball before Friday'
	$'text\t#3A86FF'
	$'image\timac-purple.png'
	$'text\thttps://github.com/psoldunov/skrepka'
	$'file\tSonoma.heic'
)
