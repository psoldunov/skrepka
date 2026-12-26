# shellcheck shell=bash
#
# The messages and checks the packaging, container and release scripts share.
# Sourced from the repository root, never run: it only defines functions.

# fail MESSAGE — prints it to stderr as an error and exits 1.
fail() {
	echo "error: $1" >&2
	exit 1
}

# bold MESSAGE — prints a step heading.
bold() { printf '\n\033[1m▸ %s\033[0m\n' "$1"; }

# green MESSAGE — prints a success line.
green() { printf '\033[32m%s\033[0m\n' "$1"; }

# require_docker — exits 1 unless the Docker daemon answers.
require_docker() {
	if ! docker info > /dev/null 2>&1; then
		fail "docker is not reachable (Linux: is the daemon running and are you in the docker group? macOS: OrbStack exposes it at ~/.orbstack/run/docker.sock)."
	fi
}

# sha256_of FILE — prints the file's SHA-256, lowercase hex, with no file name.
sha256_of() {
	if command -v sha256sum > /dev/null 2>&1; then
		sha256sum "$1" | awk '{ print $1 }'
	else
		shasum -a 256 "$1" | awk '{ print $1 }'
	fi
}

# write_checksum FILE — writes FILE.sha256 beside it, in `sha256sum` format
# with the bare file name: what install.sh downloads and verifies, and what
# `sha256sum -c` takes from the directory both files were downloaded into.
write_checksum() {
	local directory name
	directory="$(dirname "$1")"
	name="$(basename "$1")"
	if command -v sha256sum > /dev/null 2>&1; then
		(cd "${directory}" && sha256sum "${name}") > "$1.sha256"
	else
		(cd "${directory}" && shasum -a 256 "${name}") > "$1.sha256"
	fi
}
