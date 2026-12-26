# shellcheck shell=bash
#
# The lifecycle of the long-lived headless desktop container scripts/gnome.sh
# and scripts/kde.sh drive. Sourced, never run. The sourcing script sets
# SESSION_NAME (for messages), IMAGE, CONTAINER, SESSION_COMMAND (the
# container's main process), READY_FILE (written inside once the session is
# up), OUT_DIR (the host folder mounted at /out) and LOG_TAIL (log lines shown
# on a failed start).

# Seconds to wait for READY_FILE.
READY_TIMEOUT=180

# running — succeeds while the container runs.
running() { [[ "$(docker inspect -f '{{.State.Running}}' "${CONTAINER}" 2> /dev/null)" == "true" ]]; }

# down — stops and removes the container, if there is one.
down() { docker rm -f "${CONTAINER}" > /dev/null 2>&1 || true; }

# wait_until_ready — blocks until READY_FILE exists, then prints the last log
# line. Exits 1 when the container stops or READY_TIMEOUT passes.
wait_until_ready() {
	local waited=0
	until docker exec "${CONTAINER}" test -f "${READY_FILE}" 2> /dev/null; do
		if ! running; then
			echo "${SESSION_NAME} session exited while starting:" >&2
			docker logs "${CONTAINER}" 2>&1 | tail -"${LOG_TAIL}" >&2
			exit 1
		fi
		if ((waited >= READY_TIMEOUT)); then
			echo "${SESSION_NAME} session was not ready after ${READY_TIMEOUT}s" >&2
			docker logs "${CONTAINER}" 2>&1 | tail -"${LOG_TAIL}" >&2
			exit 1
		fi
		sleep 2
		waited=$((waited + 2))
	done
	docker logs "${CONTAINER}" 2>&1 | tail -1
}

# up — starts the session and waits for it, unless it already runs.
#
# --cap-add SYS_NICE: kwin_wayland carries the file capability cap_sys_nice=ep,
# and Docker's default bounding set does not include it, so without this the
# kernel refuses to exec it at all. --shm-size: Qt and GTK clients exchange
# wl_shm buffers through /dev/shm, and Docker's 64 MB default runs out with a
# few 1280x800 surfaces.
up() {
	if running; then
		return 0
	fi
	down
	mkdir -p "${OUT_DIR}"
	docker run -d --name "${CONTAINER}" --platform linux/amd64 \
		--cap-add SYS_NICE --shm-size 512m \
		-v "${OUT_DIR}:/out" \
		"${IMAGE}" "${SESSION_COMMAND}" > /dev/null
	wait_until_ready
}
