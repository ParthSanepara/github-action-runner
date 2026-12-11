#!/usr/bin/env bash
# Job hook for DOCKER_PRUNE_AFTER_JOB=1 (DOCKER_MODE=socket or dind).
#
# The runner calls hooks without arguments, through ACTIONS_RUNNER_HOOK_JOB_STARTED
# and ACTIONS_RUNNER_HOOK_JOB_COMPLETED (set by entrypoint.sh), as the runner
# user. They point at the symlinks docker-job-started.sh and
# docker-job-completed.sh, so the action comes from the name it is called by.
# It can also be called directly with `start` or `end`.
#
#   start  record the containers, networks and volumes that exist now
#   end    remove the containers, networks and volumes created since `start`,
#          then dangling images
#
# Only what was created during the job is removed, so containers that were
# already running on the host are left alone. With several runners sharing
# one Docker daemon, a job's cleanup can also remove what another runner's
# job created at the same time: use one runner per Docker host with this
# (with dind: one runner per sidecar).
#
# A hook failure would fail the job, so this script always exits 0.
set -uo pipefail

readonly SNAPSHOT_DIR="${HOME:-/home/runner}/.docker-job-snapshot"

log() { echo "[docker-job-hook] $*"; }

snapshot() {
    docker ps -aq --no-trunc > "${SNAPSHOT_DIR}/containers"
    docker network ls -q --no-trunc > "${SNAPSHOT_DIR}/networks"
    docker volume ls -q > "${SNAPSHOT_DIR}/volumes"
}

# new_since <kind> <current list command...>: IDs not in the snapshot
new_since() {
    local kind="$1"
    shift
    comm -13 <(sort "${SNAPSHOT_DIR}/${kind}") <("$@" | sort)
}

action="${1:-}"
if [[ -z "${action}" ]]; then
    case "$(basename "$0")" in
        docker-job-started.sh)   action=start ;;
        docker-job-completed.sh) action=end ;;
    esac
fi

case "${action}" in
    start)
        mkdir -p "${SNAPSHOT_DIR}"
        if snapshot; then
            log "Recorded $(wc -l < "${SNAPSHOT_DIR}/containers") containers, $(wc -l < "${SNAPSHOT_DIR}/networks") networks, $(wc -l < "${SNAPSHOT_DIR}/volumes") volumes."
        else
            log "Could not query Docker; cleanup after this job is skipped."
            rm -rf "${SNAPSHOT_DIR}"
        fi
        ;;
    end)
        if [[ ! -f "${SNAPSHOT_DIR}/volumes" ]]; then
            log "No snapshot from job start; skipping cleanup."
            exit 0
        fi
        mapfile -t containers < <(new_since containers docker ps -aq --no-trunc)
        mapfile -t networks < <(new_since networks docker network ls -q --no-trunc)
        mapfile -t volumes < <(new_since volumes docker volume ls -q)

        # Containers first (they hold networks and volumes), with their anonymous volumes.
        ((${#containers[@]})) && docker rm -f -v "${containers[@]}" >/dev/null
        ((${#networks[@]})) && docker network rm "${networks[@]}" >/dev/null 2>&1
        ((${#volumes[@]})) && docker volume rm -f "${volumes[@]}" >/dev/null 2>&1
        docker image prune -f >/dev/null 2>&1

        log "Removed ${#containers[@]} containers, ${#networks[@]} networks, ${#volumes[@]} volumes created during the job, and dangling images."
        rm -rf "${SNAPSHOT_DIR}"
        ;;
    *)
        echo "usage: $0 start|end (or call it as docker-job-started.sh / docker-job-completed.sh)" >&2
        ;;
esac
exit 0
