#!/usr/bin/env bash
# Drive a live headless Ubuntu GNOME session.
#   scripts/gnome.sh up [--fresh] | restart | down | shot NAME | key MOD+KEY
#   scripts/gnome.sh type TEXT | click X Y | eval JAVASCRIPT | windows
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=$(pwd)
IMAGE=${SKREPKA_GNOME_IMAGE:-skrepka-gnome:26.04}
CONTAINER=${SKREPKA_GNOME_CONTAINER:-skrepka-gnome}
SESSION_NAME=GNOME
SESSION_COMMAND=skrepka-gnome-session
READY_FILE=/tmp/gnome/ready
OUT_DIR=${REPO}/build/gnome
LOG_TAIL=40
# shellcheck source=scripts/lib/desktop-session.sh
source scripts/lib/desktop-session.sh

if ! docker info >/dev/null 2>&1; then
    echo "docker is not reachable (Linux: is the daemon running and are you in the docker group? macOS: OrbStack socket ~/.orbstack/run/docker.sock)." >&2
    exit 1
fi
if ! docker image inspect "${IMAGE}" >/dev/null 2>&1; then
    echo "${IMAGE} is not built; run scripts/gnome-image.sh" >&2
    exit 1
fi
# restart — restarts the running container and waits until it is ready again.
restart() {
    running || { echo "${CONTAINER} is not running" >&2; exit 1; }
    docker exec "${CONTAINER}" rm -f /tmp/gnome/ready
    docker restart "${CONTAINER}" >/dev/null
    wait_until_ready
}
TTY_ARGS=(-i)
[[ -t 0 && -t 1 ]] && TTY_ARGS=(-it)
in_session() {
    docker exec "${TTY_ARGS[@]}" -u ubuntu "${CONTAINER}" \
        bash -c 'source /tmp/gnome/env && exec "$@"' bash "$@"
}

case ${1:-} in
    up) [[ ${2:-} == --fresh ]] && down; up ;;
    restart) restart ;;
    down) down ;;
    shot)
        [[ -n ${2:-} ]] || { echo "usage: scripts/gnome.sh shot NAME" >&2; exit 64; }
        up; in_session skrepka-gnome-screenshot "/out/${2%.png}.png" >/dev/null
        echo "build/gnome/${2%.png}.png"
        ;;
    key) [[ $# -eq 2 ]] || exit 64; up; in_session skrepka-gnome-input key "$2" ;;
    type) [[ $# -eq 2 ]] || exit 64; up; in_session skrepka-gnome-input type "$2" ;;
    click) [[ $# -eq 3 ]] || exit 64; up; in_session skrepka-gnome-input click "$2" "$3" ;;
    right-click) [[ $# -eq 3 ]] || exit 64; up; in_session skrepka-gnome-input click "$2" "$3" secondary ;;
    eval) [[ $# -eq 2 ]] || exit 64; up; in_session skrepka-gnome-eval "$2" ;;
    windows) up; in_session skrepka-gnome-windows ;;
    "") up; in_session bash ;;
    *) up; in_session "$@" ;;
esac
