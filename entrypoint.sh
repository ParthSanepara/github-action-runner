#!/usr/bin/env bash
# Container entrypoint. Runs as root under tini (PID 1), mints a registration
# token, then starts the runner as the unprivileged `runner` user with the
# secrets stripped from its environment.
#
# Auth, exactly one of:
#   GITHUB_PAT            Personal access token. A fresh registration token is
#                         minted on every start. Scopes: repo→`repo`, org→`admin:org`.
#   GITHUB_PAT_FILE       Path to a file holding the PAT (Docker secrets).
#   RUNNER_TOKEN          One-shot registration token from
#                         Settings → Actions → Runners → New runner (~1h).
# Scope, exactly one of:
#   GITHUB_REPOSITORY     "owner/repo" — repository runner.
#   GITHUB_ORG            "my-org"     — organization runner.
# Optional:
#   RUNNER_NAME           Defaults to the container hostname.
#   RUNNER_LABELS         Comma-separated labels (e.g. "self-hosted,linux,gpu").
#   RUNNER_GROUP          Runner group (org scope only; ignored for repo scope).
#   RUNNER_WORKDIR        Job work directory. Default: _work.
#   RUNNER_SUDO           1 (default) = passwordless sudo for jobs.
#                         0 = no sudo; jobs can then not read the PAT.
#   RUNNER_EPHEMERAL      1 (default) = one job per registration (clean state).
#                         0 = persistent runner; keeps tool caches between jobs.
#   RUNNER_DISABLE_UPDATE 1 = pass --disableupdate (no self-update at runtime).
#   DOCKER_MODE           none (default) | socket = use the host's Docker daemon
#                         through a mounted /var/run/docker.sock | dind = use a
#                         docker:dind sidecar at DOCKER_HOST (tcp://host:port).
#   DOCKER_CERT_PATH      dind: the sidecar's client TLS certificates
#                         (default /certs/client; no directory = no TLS).
#   DOCKER_WAIT_TIMEOUT   dind: seconds to wait for the sidecar (default 60).
#   DOCKER_PRUNE_AFTER_JOB 1 = after each job, remove the containers, networks
#                         and volumes it created (socket mode: one runner per
#                         host; dind: one runner per sidecar).
set -euo pipefail

readonly RUNNER_USER=runner
readonly RUNNER_HOME=/home/runner
readonly API_BASE=https://api.github.com
readonly AUTH_FAILURE_DELAY=60   # seconds to wait before exiting on a permanent auth error

log() { echo "[entrypoint] $*"; }
warn() { echo "[entrypoint] WARNING: $*" >&2; }
die() { echo "[entrypoint] ERROR: $*" >&2; exit 1; }
# set -e exits silently; say where it happened.
trap 'echo "[entrypoint] ERROR: unexpected failure (exit $?) at line ${LINENO}: ${BASH_COMMAND}" >&2' ERR

cd "${RUNNER_HOME}"

is_root=0
[[ "$(id -u)" == "0" ]] && is_root=1

# Run a command as the runner user, without the auth secrets in its environment.
as_runner() {
    if (( is_root )); then
        env -u GITHUB_PAT -u GITHUB_PAT_FILE -u RUNNER_TOKEN \
            HOME="${RUNNER_HOME}" USER="${RUNNER_USER}" LOGNAME="${RUNNER_USER}" \
            setpriv --reuid="${RUNNER_USER}" --regid="${RUNNER_USER}" --init-groups -- "$@"
    else
        env -u GITHUB_PAT -u GITHUB_PAT_FILE -u RUNNER_TOKEN "$@"
    fi
}

# ---------------------------------------------------------------------------
# Validate configuration
# ---------------------------------------------------------------------------

pat=""
if [[ -n "${GITHUB_PAT_FILE:-}" ]]; then
    [[ -n "${GITHUB_PAT:-}" ]] && die "Set GITHUB_PAT or GITHUB_PAT_FILE, not both."
    [[ -r "${GITHUB_PAT_FILE}" ]] || die "GITHUB_PAT_FILE (${GITHUB_PAT_FILE}) does not exist or is not readable."
    pat="$(tr -d '[:space:]' < "${GITHUB_PAT_FILE}")"
    [[ -n "${pat}" ]] || die "GITHUB_PAT_FILE (${GITHUB_PAT_FILE}) is empty."
    if (( is_root )) && as_runner test -r "${GITHUB_PAT_FILE}"; then
        warn "GITHUB_PAT_FILE is readable by the '${RUNNER_USER}' user, so jobs can read it. Make it readable by root only (chmod 600) on the host."
    fi
else
    pat="${GITHUB_PAT:-}"
fi

if [[ -n "${pat}" && -n "${RUNNER_TOKEN:-}" ]]; then
    die "Set GITHUB_PAT (or GITHUB_PAT_FILE) OR RUNNER_TOKEN, not both."
fi
if [[ -z "${pat}" && -z "${RUNNER_TOKEN:-}" ]]; then
    die "Set either GITHUB_PAT (recommended), GITHUB_PAT_FILE or RUNNER_TOKEN."
fi

if [[ -n "${GITHUB_REPOSITORY:-}" && -n "${GITHUB_ORG:-}" ]]; then
    die "Set GITHUB_REPOSITORY OR GITHUB_ORG, not both."
fi

runner_group="${RUNNER_GROUP:-}"
if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    [[ "${GITHUB_REPOSITORY}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] \
        || die "GITHUB_REPOSITORY must be 'owner/repo' (got '${GITHUB_REPOSITORY}')."
    api_url="${API_BASE}/repos/${GITHUB_REPOSITORY}/actions/runners"
    config_url="https://github.com/${GITHUB_REPOSITORY}"
    if [[ -n "${runner_group}" ]]; then
        warn "RUNNER_GROUP is only used for organization runners; ignoring it for a repository runner."
        runner_group=""
    fi
elif [[ -n "${GITHUB_ORG:-}" ]]; then
    [[ "${GITHUB_ORG}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]] \
        || die "GITHUB_ORG must be an organization name like 'my-org' (got '${GITHUB_ORG}')."
    api_url="${API_BASE}/orgs/${GITHUB_ORG}/actions/runners"
    config_url="https://github.com/${GITHUB_ORG}"
else
    die "Set either GITHUB_REPOSITORY or GITHUB_ORG."
fi

check_bool() { [[ "$2" == "0" || "$2" == "1" ]] || die "$1 must be 0 or 1 (got '$2')."; }

runner_sudo="${RUNNER_SUDO:-1}"
check_bool RUNNER_SUDO "${runner_sudo}"
runner_ephemeral="${RUNNER_EPHEMERAL:-1}"
check_bool RUNNER_EPHEMERAL "${runner_ephemeral}"
runner_disable_update="${RUNNER_DISABLE_UPDATE:-0}"
check_bool RUNNER_DISABLE_UPDATE "${runner_disable_update}"

readonly DOCKER_SOCKET=/var/run/docker.sock
docker_mode="${DOCKER_MODE:-none}"
case "${docker_mode}" in
    none|socket|dind) ;;
    *) die "DOCKER_MODE must be 'none', 'socket' or 'dind' (got '${docker_mode}')." ;;
esac
docker_prune="${DOCKER_PRUNE_AFTER_JOB:-0}"
check_bool DOCKER_PRUNE_AFTER_JOB "${docker_prune}"
if [[ "${docker_mode}" == "socket" ]]; then
    [[ -S "${DOCKER_SOCKET}" ]] \
        || die "DOCKER_MODE=socket, but ${DOCKER_SOCKET} is not mounted. Add -v /var/run/docker.sock:/var/run/docker.sock."
elif [[ "${docker_mode}" == "dind" ]]; then
    [[ -n "${DOCKER_HOST:-}" ]] \
        || die "DOCKER_MODE=dind needs DOCKER_HOST, the dind sidecar's address (e.g. tcp://docker:2376)."
    [[ "${DOCKER_HOST}" =~ ^tcp://[A-Za-z0-9._-]+:[0-9]+$ ]] \
        || die "DOCKER_MODE=dind: DOCKER_HOST must be tcp://host:port (got '${DOCKER_HOST}')."
    docker_wait="${DOCKER_WAIT_TIMEOUT:-60}"
    [[ "${docker_wait}" =~ ^[0-9]+$ ]] || die "DOCKER_WAIT_TIMEOUT must be a number of seconds (got '${docker_wait}')."
elif [[ "${docker_prune}" == "1" ]]; then
    die "DOCKER_PRUNE_AFTER_JOB=1 needs DOCKER_MODE=socket or dind."
fi
if [[ "${docker_prune}" == "1" && -n "${ACTIONS_RUNNER_HOOK_JOB_STARTED:-}${ACTIONS_RUNNER_HOOK_JOB_COMPLETED:-}" ]]; then
    die "DOCKER_PRUNE_AFTER_JOB=1 uses the runner's job hooks, but ACTIONS_RUNNER_HOOK_JOB_STARTED/COMPLETED are already set."
fi

runner_name="${RUNNER_NAME:-$(hostname)}"
runner_labels="${RUNNER_LABELS:-}"
runner_workdir="${RUNNER_WORKDIR:-_work}"

# ---------------------------------------------------------------------------
# Root-only setup: sudo policy and work directory
# ---------------------------------------------------------------------------

if (( is_root )); then
    if [[ "${runner_sudo}" == "1" ]]; then
        echo "${RUNNER_USER} ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/runner
        chmod 0440 /etc/sudoers.d/runner
        [[ -n "${pat}" ]] && warn "RUNNER_SUDO=1: jobs can use sudo and can therefore read the PAT. Set RUNNER_SUDO=0 to prevent this."
    else
        rm -f /etc/sudoers.d/runner
        log "RUNNER_SUDO=0: jobs run without sudo."
    fi
    if [[ "${runner_workdir}" == /* ]]; then
        mkdir -p "${runner_workdir}"
        chown "${RUNNER_USER}:${RUNNER_USER}" "${runner_workdir}"
    fi
    if [[ "${docker_mode}" == "socket" ]]; then
        # Give the runner user the socket's group. Its GID differs between
        # hosts, so it is read at start, not fixed at build time.
        sock_gid="$(stat -c %g "${DOCKER_SOCKET}")"
        # getent exits 2 when no group has this GID; that is the common case.
        sock_group="$(getent group "${sock_gid}" | cut -d: -f1 || true)"
        if [[ -z "${sock_group}" ]]; then
            if getent group docker-host >/dev/null; then
                groupmod -g "${sock_gid}" docker-host
            else
                groupadd -g "${sock_gid}" docker-host
            fi
            sock_group=docker-host
        fi
        usermod -aG "${sock_group}" "${RUNNER_USER}"
        [[ "${sock_gid}" == "0" ]] && warn "${DOCKER_SOCKET} belongs to group root (GID 0); the runner user was added to group root."
    fi
else
    warn "Entrypoint is not running as root (--user was set?): RUNNER_SUDO is ignored and jobs can read the PAT from the environment of PID 1."
    [[ "${docker_mode}" == "socket" ]] && warn "Not root: cannot adjust the Docker socket group; the runner user needs access to ${DOCKER_SOCKET} already."
fi

if [[ "${docker_mode}" == "socket" ]]; then
    if ! docker_version="$(as_runner docker version --format '{{.Server.Version}}' 2>&1)"; then
        die "DOCKER_MODE=socket: the runner user cannot use ${DOCKER_SOCKET}: ${docker_version}"
    fi
    log "DOCKER_MODE=socket: using the host's Docker daemon ${docker_version}."
    warn "DOCKER_MODE=socket: jobs control the host's Docker daemon, which is root on the host, and can read the PAT (e.g. with docker inspect). Use it only for trusted workflows."
elif [[ "${docker_mode}" == "dind" ]]; then
    # The sidecar creates its TLS certificates when it starts, so they may
    # appear after this container starts. They are copied for the runner
    # user (the key is root-only in the shared volume) on every attempt
    # until the daemon answers, so a half-written set is replaced.
    dind_cert_src="${DOCKER_CERT_PATH:-/certs/client}"
    dind_cert_dir="${RUNNER_HOME}/.docker/certs"
    dind_tls=0
    if [[ -d "${dind_cert_src}" ]]; then
        dind_tls=1
        export DOCKER_TLS_VERIFY=1
        if (( is_root )); then
            export DOCKER_CERT_PATH="${dind_cert_dir}"
        else
            export DOCKER_CERT_PATH="${dind_cert_src}"
        fi
    else
        unset DOCKER_TLS_VERIFY DOCKER_CERT_PATH
        warn "DOCKER_MODE=dind: no TLS certificates at ${dind_cert_src}; connecting to ${DOCKER_HOST} without TLS. Do this only on a private network."
    fi
    dind_transport="without TLS"
    (( dind_tls )) && dind_transport="with TLS"
    log "DOCKER_MODE=dind: waiting up to ${docker_wait}s for the Docker daemon at ${DOCKER_HOST} (${dind_transport})."
    deadline=$(( SECONDS + docker_wait ))
    while :; do
        if (( dind_tls && is_root )) && [[ -s "${dind_cert_src}/ca.pem" && -s "${dind_cert_src}/cert.pem" && -s "${dind_cert_src}/key.pem" ]]; then
            install -d -m 0700 -o "${RUNNER_USER}" -g "${RUNNER_USER}" "${RUNNER_HOME}/.docker" "${dind_cert_dir}"
            install -m 0644 -o "${RUNNER_USER}" -g "${RUNNER_USER}" "${dind_cert_src}/ca.pem" "${dind_cert_src}/cert.pem" "${dind_cert_dir}/"
            install -m 0600 -o "${RUNNER_USER}" -g "${RUNNER_USER}" "${dind_cert_src}/key.pem" "${dind_cert_dir}/"
        fi
        if docker_version="$(as_runner docker version --format '{{.Server.Version}}' 2>&1)"; then
            break
        fi
        if (( SECONDS >= deadline )); then
            die "DOCKER_MODE=dind: the Docker daemon at ${DOCKER_HOST} did not answer within ${docker_wait}s: ${docker_version}"
        fi
        sleep 2
    done
    log "DOCKER_MODE=dind: using the Docker daemon ${docker_version} at ${DOCKER_HOST}."
    warn "DOCKER_MODE=dind: jobs control a privileged Docker daemon, which can give them root on the host. It keeps jobs away from the host's daemon and this container, but it is not a security boundary: use it only for trusted workflows."
fi

# ---------------------------------------------------------------------------
# GitHub API: mint registration / removal tokens
# ---------------------------------------------------------------------------

# mint_token <registration-token|remove-token>
# Prints the token. Returns 1 after retries are exhausted, 2 on a permanent error.
mint_token() {
    local kind="$1" attempt=1 max_attempts=5 delay=2 resp status body message
    while :; do
        # The Authorization header is passed on stdin so the PAT never appears
        # in a process command line (/proc/<pid>/cmdline is world-readable).
        resp="$(printf 'Authorization: Bearer %s\n' "${pat}" | curl -sS -X POST \
            -H @- \
            -H "Accept: application/vnd.github+json" \
            -H "X-GitHub-Api-Version: 2022-11-28" \
            --connect-timeout 10 --max-time 30 \
            -w '\n%{http_code}' \
            "${api_url}/${kind}" 2>&1)" || resp=$'\n000'
        status="${resp##*$'\n'}"
        body="${resp%$'\n'*}"

        if [[ "${status}" == "201" ]]; then
            jq -er '.token // empty' <<<"${body}" && return 0
            warn "GitHub returned 201 without a token."
            return 1
        fi

        message="$(jq -r '.message // empty' <<<"${body}" 2>/dev/null || true)"
        case "${status}" in
            000|429|5??)
                if (( attempt >= max_attempts )); then
                    warn "Could not get a ${kind} after ${max_attempts} attempts (last: HTTP ${status}${message:+ $message})."
                    return 1
                fi
                warn "Getting ${kind} failed (HTTP ${status}${message:+ $message}); retrying in ${delay}s (${attempt}/${max_attempts})."
                sleep "${delay}"
                attempt=$(( attempt + 1 ))
                delay=$(( delay * 2 ))
                ;;
            *)
                warn "GitHub refused the ${kind} request: HTTP ${status}${message:+ - $message}"
                case "${status}" in
                    401) warn "Hint: the PAT is invalid, expired or revoked." ;;
                    403) warn "Hint: the PAT lacks the needed scope (repo runner: 'repo', org runner: 'admin:org'; fine-grained: Administration read & write), or it is not SSO-authorized for the organization." ;;
                    404) warn "Hint: check that '${GITHUB_REPOSITORY:-${GITHUB_ORG:-}}' exists and that the PAT can administer it." ;;
                esac
                return 2
                ;;
        esac
    done
}

if [[ -n "${pat}" ]]; then
    log "Requesting a registration token from ${api_url}/registration-token"
    rc=0
    reg_token="$(mint_token registration-token)" || rc=$?
    if (( rc != 0 )); then
        if (( rc == 2 )); then
            # A permanent error will not fix itself; slow down the restart: always loop.
            warn "Waiting ${AUTH_FAILURE_DELAY}s before exiting to avoid a restart loop."
            sleep "${AUTH_FAILURE_DELAY}"
        fi
        die "Failed to obtain a registration token."
    fi
else
    log "Using the supplied RUNNER_TOKEN (one-shot; registration fails once it expires after ~1h)."
    reg_token="${RUNNER_TOKEN}"
fi

# ---------------------------------------------------------------------------
# Configure and run
# ---------------------------------------------------------------------------

# `docker restart` keeps the container filesystem. A leftover configuration
# from the previous run makes config.sh refuse to configure again.
rm -f .runner .credentials .credentials_rsaparams

config_args=(
    --url "${config_url}"
    --token "${reg_token}"
    --name "${runner_name}"
    --work "${runner_workdir}"
    --unattended
    --replace
)
if [[ "${runner_ephemeral}" == "1" ]]; then
    config_args+=(--ephemeral)
else
    log "RUNNER_EPHEMERAL=0: persistent runner; the work directory and tool caches are kept between jobs."
fi
[[ "${runner_disable_update}" == "1" ]] && config_args+=(--disableupdate)
[[ -n "${runner_labels}" ]] && config_args+=(--labels "${runner_labels}")
[[ -n "${runner_group}" ]]  && config_args+=(--runnergroup "${runner_group}")

as_runner ./config.sh "${config_args[@]}"

# With a PAT, a fresh removal token is minted at shutdown; drop the
# registration token now. With RUNNER_TOKEN, it is the only token we have.
[[ -n "${pat}" ]] && unset reg_token

deregister() {
    [[ -f .runner ]] || return 0
    local token rc=0
    if [[ -n "${pat}" ]]; then
        token="$(mint_token remove-token)" || rc=$?
        if (( rc != 0 )); then
            warn "Could not get a removal token; the runner stays listed as offline until GitHub removes it (1 day for ephemeral runners)."
            return 0
        fi
    else
        token="${reg_token}"
    fi
    log "Removing runner registration..."
    as_runner ./config.sh remove --token "${token}" \
        || warn "Removing the registration failed; the runner stays listed as offline until GitHub removes it (1 day for ephemeral runners)."
}

runner_pid=""
signal_received=""
# shellcheck disable=SC2317,SC2329  # invoked via trap
on_signal() {
    local sig="$1"
    [[ -n "${signal_received}" ]] && return 0
    signal_received="${sig}"
    if pgrep -x Runner.Worker >/dev/null 2>&1; then
        log "Received SIG${sig} during a job: letting the job finish. The ephemeral runner exits after it (until docker's stop timeout)."
    else
        log "Received SIG${sig} while idle: stopping the runner."
        if [[ -n "${runner_pid}" ]]; then
            kill -INT -- "-${runner_pid}" 2>/dev/null || true
        fi
    fi
}
trap 'on_signal TERM' TERM
trap 'on_signal INT' INT

# Job control puts run.sh in its own process group, so it can be signalled as a whole.
if [[ "${docker_prune}" == "1" ]]; then
    export ACTIONS_RUNNER_HOOK_JOB_STARTED=/usr/local/bin/docker-job-started.sh
    export ACTIONS_RUNNER_HOOK_JOB_COMPLETED=/usr/local/bin/docker-job-completed.sh
    if [[ "${docker_mode}" == "dind" ]]; then
        log "DOCKER_PRUNE_AFTER_JOB=1: containers, networks and volumes created by a job are removed after it. Give each runner its own dind sidecar."
    else
        log "DOCKER_PRUNE_AFTER_JOB=1: containers, networks and volumes created by a job are removed after it. Use one runner per Docker host with this."
    fi
fi

set -m
as_runner ./run.sh &
runner_pid=$!
set +m

set +e
while :; do
    rc=0
    wait "${runner_pid}" || rc=$?
    # wait returns early when a trapped signal arrives; keep waiting for run.sh.
    kill -0 "${runner_pid}" 2>/dev/null || break
done
set -e

if [[ -n "${signal_received}" ]]; then
    deregister
    case "${signal_received}" in
        TERM) exit 143 ;;
        INT)  exit 130 ;;
    esac
fi
exit "${rc}"
