#!/usr/bin/env bash
#
# Hermetic checks for how scripts/publish-pacstall.sh reaches the fork: the URL
# it pushes to, and when it asks for the workflow scope.
#
# It runs the real script in a scratch checkout. gh, curl and docker are fakes.
# git is real, but every GitHub URL is rewritten to a bare repository on disk,
# one for each protocol, so where a push lands says which URL was used. git is
# allowed no protocol but file, so nothing here can contact GitHub.
#
# git exports GIT_DIR, GIT_INDEX_FILE and the like to hooks and aliases, and
# they outrank git -C. Unset here, or a run from a hook would commit the scratch
# files to the repository the hook belongs to.

set -euo pipefail

cd "$(dirname "$0")/.."

# shellcheck disable=SC2046 # one variable name per word
unset $(git rev-parse --local-env-vars)

ROOT="$(mktemp -d)"
trap 'rm -rf "${ROOT}"' EXIT

VERSION="1.2.3"
BRANCH="skrepka-deb-${VERSION}"
TITLE="upd(skrepka-deb): \`1.2.2\` -> \`${VERSION}\`"
CHECKOUT="${ROOT}/checkout"
UPSTREAM="${ROOT}/https/pacstall/pacstall-programs.git"
HTTPS_FORK="${ROOT}/https/tester/pacstall-programs.git"
SSH_FORK="${ROOT}/ssh/tester/pacstall-programs.git"
OUTPUT="${ROOT}/output.log"
STATUS=0

export FAKE_CALLS="${ROOT}/calls.log"
export FAKE_PULL_REQUEST="${ROOT}/pull-request.log"
export FAKE_DEB="${ROOT}/release.deb"
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="${ROOT}/gitconfig"
export GIT_ALLOW_PROTOCOL=file
export PATH="${ROOT}/bin:${PATH}"
unset SKREPKA_PACSTALL_PR_NOTE SKREPKA_PACSTALL_TRAILERS

# shellcheck source=scripts/lib/shell.sh
source scripts/lib/shell.sh

# write_fakes — puts gh, curl and docker in ROOT/bin. Each logs its call to
# FAKE_CALLS. gh answers https without a host and FAKE_PROTOCOL for github.com,
# as a machine does whose gh auth login chose SSH; an unknown call fails.
write_fakes() {
	mkdir -p "${ROOT}/bin"
	cat > "${ROOT}/bin/gh" << 'EOF'
#!/usr/bin/env bash
echo "gh $1 ${2:-}" >> "${FAKE_CALLS}"
case "$*" in
	"auth status") ;;
	'auth status --active --hostname github.com --json hosts --jq .hosts["github.com"][0].scopes // empty')
		printf '%s' "${FAKE_SCOPES}"
		;;
	"config get git_protocol") echo https ;;
	"config get git_protocol -h github.com") echo "${FAKE_PROTOCOL}" ;;
	"api user --jq .login") echo tester ;;
	"repo view tester/pacstall-programs") ;;
	"pr list "*) ;;
	"pr create "*)
		printf '%s\n' "$@" > "${FAKE_PULL_REQUEST}"
		echo https://github.com/pacstall/pacstall-programs/pull/1
		;;
	*)
		echo "fake gh: unexpected call: $*" >&2
		exit 2
		;;
esac
EOF
	cat > "${ROOT}/bin/curl" << 'EOF'
#!/usr/bin/env bash
echo "curl" >> "${FAKE_CALLS}"
case "$1" in
	-fL) cp "${FAKE_DEB}" "$4" ;;
	-fsSL) cat "${FAKE_DEB}.sha256" ;;
	*) exit 2 ;;
esac
EOF
	cat > "${ROOT}/bin/docker" << 'EOF'
#!/usr/bin/env bash
echo "docker $1" >> "${FAKE_CALLS}"
[[ "$1" == run ]] || exit 0
cat > /dev/null
cd build/pacstall/pacstall-programs
echo 'pkgver = 1.2.3' > packages/skrepka-deb/.SRCINFO
echo 'skrepka-deb 1.2.3' > srclist
EOF
	chmod +x "${ROOT}"/bin/*
}

# write_pacscript FILE VERSION — writes a pacscript that pins VERSION and the
# fake release's hash.
write_pacscript() {
	mkdir -p "$(dirname "$1")"
	printf 'pkgver="%s"\nsha256sums=("%s")\n' "$2" "$(sha256_of "${FAKE_DEB}")" > "$1"
}

# commit_all DIRECTORY — makes DIRECTORY a repository with one commit on master.
commit_all() {
	git -C "$1" init --quiet
	git -C "$1" add --all
	git -C "$1" commit --quiet -m "start"
}

# write_repositories — writes git's configuration, the fake release, the
# upstream repository, which carries 1.2.2, and the checkout that publishes
# VERSION.
write_repositories() {
	cat > "${GIT_CONFIG_GLOBAL}" << EOF
[user]
	name = Tester
	email = tester@example.invalid
[init]
	defaultBranch = master
[url "file://${ROOT}/https/"]
	insteadOf = https://github.com/
[url "file://${ROOT}/ssh/"]
	insteadOf = git@github.com:
EOF
	echo "a release .deb" > "${FAKE_DEB}"
	write_checksum "${FAKE_DEB}"

	local programs="${ROOT}/programs"
	write_pacscript "${programs}/packages/skrepka-deb/skrepka-deb.pacscript" 1.2.2
	echo 'skrepka-deb' > "${programs}/packagelist"
	echo 'skrepka-deb 1.2.2' > "${programs}/srclist"
	commit_all "${programs}"
	git clone --quiet --bare "${programs}" "${UPSTREAM}"

	mkdir -p "${CHECKOUT}/scripts/lib"
	cp scripts/publish-pacstall.sh "${CHECKOUT}/scripts/"
	cp scripts/lib/pacstall.sh scripts/lib/shell.sh "${CHECKOUT}/scripts/lib/"
	write_pacscript "${CHECKOUT}/packaging/pacstall/skrepka-deb.pacscript" "${VERSION}"
	echo '/build/' > "${CHECKOUT}/.gitignore"
	commit_all "${CHECKOUT}"
}

# publish PROTOCOL SCOPES [OPTION] — runs the publisher from a clean start with
# gh set to PROTOCOL for github.com and a token that has SCOPES. Leaves its exit
# code in STATUS and what it printed in OUTPUT.
publish() {
	rm -rf "${CHECKOUT}/build" "${HTTPS_FORK}" "${SSH_FORK}" "${FAKE_PULL_REQUEST}"
	git init --quiet --bare "${HTTPS_FORK}"
	git init --quiet --bare "${SSH_FORK}"
	: > "${FAKE_CALLS}"
	STATUS=0
	FAKE_PROTOCOL="$1" FAKE_SCOPES="$2" "${CHECKOUT}/scripts/publish-pacstall.sh" \
		"${VERSION}" ${3:+"$3"} > "${OUTPUT}" 2>&1 || STATUS=$?
}

# broken MESSAGE — reports a failed check with the publisher's output, and
# exits 1.
broken() {
	cat "${OUTPUT}" >&2
	fail "$1"
}

# has_branch REPOSITORY — whether the publisher's branch is in REPOSITORY.
has_branch() {
	git --git-dir="$1" rev-parse --quiet --verify "refs/heads/${BRANCH}" > /dev/null
}

# expect_published NAME FORK OTHER — the run succeeded and pushed its branch to
# FORK and not to OTHER.
expect_published() {
	[[ "${STATUS}" == 0 ]] || broken "$1: the publisher exited ${STATUS}."
	has_branch "$2" || broken "$1: nothing was pushed to ${2#"${ROOT}/"}."
	! has_branch "$3" || broken "$1: the branch was pushed to ${3#"${ROOT}/"}."
}

# expect_same_request NAME FORK — the branch in FORK is one commit on top of
# upstream's master, and the commit and the pull request read as they always
# have.
expect_same_request() {
	[[ "$(git --git-dir="$2" rev-parse "${BRANCH}^")" == "$(git --git-dir="${UPSTREAM}" rev-parse master)" ]] \
		|| broken "$1: the branch does not start from upstream's master."
	[[ "$(git --git-dir="$2" log -1 --format=%B "${BRANCH}")" == "${TITLE}" ]] \
		|| broken "$1: the commit message changed."
	diff - "${FAKE_PULL_REQUEST}" << EOF || broken "$1: the pull request changed."
pr
create
--repo
pacstall/pacstall-programs
--base
master
--head
tester:${BRANCH}
--title
${TITLE}
--body
Skrepka ${VERSION}: https://github.com/psoldunov/skrepka/releases/tag/v${VERSION}
EOF
}

write_fakes
write_repositories

publish ssh "gist, read:org, repo"
expect_published "SSH without the scope" "${SSH_FORK}" "${HTTPS_FORK}"
expect_same_request "SSH without the scope" "${SSH_FORK}"

publish https "gist, read:org, repo"
[[ "${STATUS}" == 1 ]] || broken "HTTPS without the scope: the publisher exited ${STATUS}, not 1."
grep -Fq "gh auth refresh -h github.com -s workflow" "${OUTPUT}" \
	|| broken "HTTPS without the scope: the message does not say how to add it."
[[ "$(grep -Ev '^gh ' "${FAKE_CALLS}")" == "" && ! -e "${CHECKOUT}/build" ]] \
	|| broken "HTTPS without the scope: the publisher started work before it stopped."

publish https "gist, read:org, repo" --dry-run
[[ "${STATUS}" == 0 ]] || broken "dry run without the scope: the publisher exited ${STATUS}."
grep -Eq "^note: .*gh auth refresh -h github.com -s workflow" "${OUTPUT}" \
	|| broken "dry run without the scope: no note says how to add it."
grep -Fq "Dry run: would push ${BRANCH} to tester/pacstall-programs" "${OUTPUT}" \
	|| broken "dry run without the scope: the run did not reach its end."
! has_branch "${HTTPS_FORK}" || broken "dry run without the scope: the branch was pushed."

publish https "gist, read:org, repo, workflow"
expect_published "HTTPS with the scope" "${HTTPS_FORK}" "${SSH_FORK}"
expect_same_request "HTTPS with the scope" "${HTTPS_FORK}"

publish https ""
expect_published "HTTPS with no scopes listed" "${HTTPS_FORK}" "${SSH_FORK}"

green "✓ publish-pacstall.sh reaches the fork the way gh is set up"
