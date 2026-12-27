#!/usr/bin/env bash
#
# Installs packaging/pacstall/skrepka-deb.pacscript with Pacstall in a clean
# container of each Ubuntu and Debian it supports, the way pacstall-programs'
# own CI does, and checks what it installed.
#
#   scripts/test-pacstall.sh     the release the pacscript's pkgver names
#   SKREPKA_DEB=build/deck/skrepka-linux-x86_64.deb scripts/test-pacstall.sh
#                                an unreleased build, before it is published
#
# Publishes nothing. First it runs shfmt and shellcheck as pacstall-programs'
# pre-commit hook does. Then, in each image, it installs Pacstall through its
# own installer, runs `pacstall -PI` on the pacscript and checks that apt
# resolved every dependency, that the three binaries run and find every
# library — libgtk4-layer-shell from the .deb's private copy — and that the
# unit and the D-Bus file point at /usr/bin. `pacstall -PR` must then remove it
# all.
#
# Last, in Ubuntu 22.04, whose glibc and GTK are older than the build's, apt
# must refuse the .deb on its own `libc6 (>= 2.38)` and `libgtk-4-1 (>= 4.12)`:
# the pacscript sets no `incompatible`, because Pacstall's reviewers want a
# dependency floor stated as a dependency. That container never gets Pacstall.
# Under 22.04's bash 5.1, Pacstall 7.0.0's lock check takes the process that
# started it for another instance, and waits for it forever.
#
# SKREPKA_DEB swaps the pacscript's source for a file:// one, and its hash for
# that file's; everything else is the committed pacscript. Ubuntu 22.04 gets the
# same file, or else the published .deb, checked against the pacscript's hash.
#
# Where Pacstall's sandbox, bubblewrap, cannot run at all, the install goes
# without it, and that image's result line says so. That is Debian 13 under
# OrbStack's Rosetta translation of amd64, its default on Apple silicon:
# bubblewrap 0.12 cannot mount anything there ("Can't open source /: Function
# not implemented"), where Ubuntu's 0.11 can. A real x86_64 machine has no such
# gap.
#
# SKREPKA_PACSTALL_TEST_IMAGES overrides the images, space-separated, and
# SKREPKA_PACSTALL_REFUSE_IMAGE the one that must refuse; empty skips it.
# SKREPKA_PACSTALL_TIMEOUT is how long each image's container may run, 15m
# unless set, in the form `timeout` takes: 90s, 30m, or 0 for no limit. One that
# runs longer is stopped, and the test fails with the end of the log it wrote
# last.

set -euo pipefail

# Relative to where this was run, before the cd below moves that.
DEB="${SKREPKA_DEB:-}"
[[ -z "${DEB}" || "${DEB}" == /* ]] || DEB="$(pwd)/${DEB}"

cd "$(dirname "$0")/.."

REPO="$(pwd)"
# shellcheck source=scripts/lib/pacstall.sh
source scripts/lib/pacstall.sh

read -r -a TEST_IMAGES <<< "${SKREPKA_PACSTALL_TEST_IMAGES:-ubuntu:26.04 debian:13}"
REFUSE_IMAGE="${SKREPKA_PACSTALL_REFUSE_IMAGE-ubuntu:22.04}"
TIME_LIMIT="${SKREPKA_PACSTALL_TIMEOUT:-15m}"
STAGE="${PACSTALL_BUILD}/test"

require_docker

VERSION="$(pacscript_version)"

# --------------------------------------------------------------------------
# Lint, as pacstall-programs' pre-commit hook does
# --------------------------------------------------------------------------

bold "Linting ${PACSTALL_SCRIPT} in ${PACSTALL_TOOLS_IMAGE}"
lint_pacscript
echo "  shfmt and shellcheck are clean"

# --------------------------------------------------------------------------
# Stage the pacscript the containers install
# --------------------------------------------------------------------------

mkdir -p "${STAGE}"
rm -f "${STAGE}/${PACSTALL_PKG}.pacscript" "${STAGE}/${PACSTALL_ASSET}"
if [[ -n "${DEB}" ]]; then
	[[ -s "${DEB}" ]] || fail "${DEB} is missing or empty."
	pacscript_sha256 > /dev/null
	cp "${DEB}" "${STAGE}/${PACSTALL_ASSET}"
	DEB_SHA="$(sha256_of "${DEB}")"
	SOURCE="file:///work/${PACSTALL_ASSET}"
	# One line each, as pacscript_version and pacscript_sha256 have checked,
	# so the rewrite cannot miss or double up.
	SOURCE="${SOURCE}" DEB_SHA="${DEB_SHA}" awk '
		/^source=\(/ { print "source=(\"" ENVIRON["SOURCE"] "\")"; next }
		/^sha256sums=\(/ { print "sha256sums=(\"" ENVIRON["DEB_SHA"] "\")"; next }
		{ print }' "${PACSTALL_SCRIPT}" > "${STAGE}/${PACSTALL_PKG}.pacscript"
	echo "Testing ${DEB} (${DEB_SHA:0:12}…) under the pinned pkgver ${VERSION}."
else
	cp "${PACSTALL_SCRIPT}" "${STAGE}/${PACSTALL_PKG}.pacscript"
	echo "Testing the published v${VERSION} .deb the pacscript names."
	[[ -z "${REFUSE_IMAGE}" ]] || fetch_release_deb "${VERSION}" "${STAGE}/${PACSTALL_ASSET}"
fi

# run_in IMAGE MODE — runs MODE in a fresh IMAGE. `install` adds a sudo user and
# Pacstall, installed as pacstall-programs' tests.yml installs it, then
# installs, checks and removes the pacscript. `refuse` adds nothing, and
# expects apt to refuse the staged .deb. Pacstall refuses to run as root, and
# its build sandbox wants --privileged, as there.
#
# A package index that does not download fails either mode: apt-get update calls
# that a success by default, and apt would then refuse any .deb for a dependency
# it has never heard of.
#
# The checks run under `timeout` inside the container, which therefore ends with
# them. The shell around them outlives a timeout to print the newest log. Exits
# 1 on a timeout, and returns the container's status otherwise.
run_in() {
	local image="$1" mode="$2" status=0
	docker run -i --rm --platform linux/amd64 --privileged \
		-e TERM=xterm -e USER=tester -e LOGNAME=tester -e SUDO_USER=tester \
		-v "${REPO}/${STAGE}:/work:ro" \
		-v "${REPO}/scripts/lib/installed-check.sh:/installed-check.sh:ro" \
		"${image}" bash -c '
			limit="$1" status=0
			shift
			timeout "${limit}" bash -s -- "$@" || status=$?
			if [[ "${status}" == 124 ]]; then
				log="$(ls -t /tmp/*.log 2> /dev/null | sed -n 1p)"
				[[ -z "${log}" ]] || tail -40 "${log}" >&2
			fi
			exit "${status}"' limited \
		"${TIME_LIMIT}" "${VERSION}" "${PACSTALL_PKG}" "${PACSTALL_ASSET}" "${mode}" \
		<< 'CHECK' || status=$?
set -euo pipefail
version="$1" pkg="$2" deb="$3" mode="$4"
distro="$(. /etc/os-release && echo "${PRETTY_NAME}")"
fail() {
	echo "error: ${distro}: $1" >&2
	exit 1
}
trap 'echo "error: ${distro}: line ${LINENO} exited $?" >&2' ERR
# as_tester COMMAND — runs it as the sudo user. Its stdin is not this script's:
# bash reads the script from stdin, so a command reading stdin would eat the
# lines after it.
as_tester() {
	sudo -E -u tester bash -c "$1" < /dev/null
}

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq -o APT::Update::Error-Mode=any > /dev/null

if [[ "${mode}" == refuse ]]; then
	if apt-get install -y --no-install-recommends "/work/${deb}" > /tmp/apt.log 2>&1 < /dev/null; then
		fail "apt installed ${deb}, whose libc6 (>= 2.38) and libgtk-4-1 (>= 4.12) it should not satisfy."
	fi
	for floor in 'libc6 (>= 2.38)' 'libgtk-4-1 (>= 4.12)'; do
		grep -Fq "Depends: ${floor}" /tmp/apt.log || {
			tail -30 /tmp/apt.log >&2
			fail "apt failed, but not because it refused the .deb's ${floor}."
		}
	done
	! dpkg-query -W skrepka > /dev/null 2>&1 || fail "skrepka is installed after a refusal."
	echo "✓ ${distro}: refused by apt on libc6 (>= 2.38) and libgtk-4-1 (>= 4.12)"
	exit 0
fi

apt-get install -y -qq --no-install-recommends \
	apt-utils bash ca-certificates curl desktop-file-utils git lsb-release sudo wget \
	> /tmp/apt.log 2>&1 || { tail -30 /tmp/apt.log >&2; fail "apt could not install Pacstall's prerequisites."; }
useradd --create-home --home-dir /home/tester --shell /bin/bash --groups sudo tester
echo 'tester ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/tester
chmod -R 777 /tmp

as_tester "cd /tmp && curl -fsSL 'https://pacstall.dev/q/install?dnt' -o pacstall-install.sh \
	&& chmod +x pacstall-install.sh && printf 'N\n' | sudo ./pacstall-install.sh" \
	> /tmp/pacstall-install.log 2>&1 \
	|| { tail -30 /tmp/pacstall-install.log >&2; fail "Pacstall's installer failed."; }
pacstall_version="$(as_tester 'pacstall -V' 2> /dev/null)"
pacstall_version="$(sed -n '1s/\x1b\[[0-9;]*m//g; 1s/ *$//p' <<< "${pacstall_version}")"
# listed — whether Pacstall lists the package. It takes the whole output, then
# matches, as pacstall_version does: under pipefail, a reader that stops early
# (head, grep -q) would fail the writer with SIGPIPE. Pacstall warns on stderr
# whenever stdin is not a terminal, so both leave stderr out.
listed() {
	grep -Fxq "${pkg}" <<< "$(as_tester 'pacstall -L' 2> /dev/null)"
}

install="pacstall -PI"
sandbox=""
if ! bwrap --ro-bind / / --proc /proc --dev /dev true 2> /tmp/bwrap.log; then
	grep -q 'Function not implemented' /tmp/bwrap.log || {
		cat /tmp/bwrap.log >&2
		fail "bwrap, Pacstall's sandbox, cannot run here."
	}
	install="pacstall -P -Ns -I"
	sandbox=", without Pacstall's sandbox, which cannot run under this CPU translation"
fi

as_tester "${install} /work/${pkg}.pacscript" > /tmp/pacstall.log 2>&1 \
	|| { tail -40 /tmp/pacstall.log >&2; fail "${install} ${pkg}.pacscript failed."; }
listed || fail "pacstall -L does not list ${pkg}."
installed="$(dpkg-query -W -f='${Version}' skrepka)"
[[ "${installed}" == "${version}-"* ]] || fail "dpkg says skrepka ${installed}, not ${version}."

source /installed-check.sh
check_skrepka_install "${version}" /usr/share/doc/skrepka/copyright
layer_shell="$(ldd /usr/bin/skrepka-gui | awk '$1 == "libgtk4-layer-shell.so.0" { print $3 }')"
[[ "$(readlink -f "${layer_shell}")" == /usr/lib/skrepka/libgtk4-layer-shell.so.0 ]] \
	|| fail "skrepka-gui loads libgtk4-layer-shell from '${layer_shell}', not the .deb's /usr/lib/skrepka."

desktop-file-validate /usr/share/applications/dev.soldunov.Skrepka.App.desktop \
	|| fail "the launcher entry does not validate."
dpkg --verify skrepka || fail "dpkg --verify skrepka reports modified files."

as_tester "pacstall -PR ${pkg}" > /tmp/pacstall-remove.log 2>&1 \
	|| { tail -30 /tmp/pacstall-remove.log >&2; fail "pacstall -PR ${pkg} failed."; }
[[ ! -e /usr/bin/skrepkad ]] || fail "pacstall -PR ${pkg} left /usr/bin/skrepkad behind."
! listed || fail "pacstall -L still lists ${pkg} after removal."

echo "✓ ${distro}: skrepka ${installed}, skrepkad ${version}, installed and removed by Pacstall ${pacstall_version}${sandbox}"
CHECK
	[[ "${status}" -ne 124 ]] \
		|| fail "${image} timed out after ${TIME_LIMIT} and was stopped; SKREPKA_PACSTALL_TIMEOUT sets the limit."
	return "${status}"
}

for image in "${TEST_IMAGES[@]}"; do
	bold "Installing ${PACSTALL_PKG} with Pacstall in ${image}"
	run_in "${image}" install
done

if [[ -n "${REFUSE_IMAGE}" ]]; then
	bold "Expecting ${REFUSE_IMAGE} to refuse ${PACSTALL_PKG}"
	run_in "${REFUSE_IMAGE}" refuse
fi

green "✓ ${PACSTALL_PKG} ${VERSION} installs, runs and removes with Pacstall on ${TEST_IMAGES[*]}"
