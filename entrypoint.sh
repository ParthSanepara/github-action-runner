#!/usr/bin/env bash
# Container entrypoint. Runs as root under tini (PID 1), mints a registration
# token, then starts the runner as the unprivileged `runner` user with the
# secrets stripped from its environment.
#
# Auth, exactly one of:
#   GITHUB_PAT            Personal access token. A fresh registration token is
#                         minted on every start. Scopes: repo→`repo`, org→`admin:org`.
#   GITHUB_PAT_FILE       Path to a file holding the PAT (Docker secrets).
#   GITHUB_APP_ID +       GitHub App: numeric App ID (or Client ID) and the path
#   GITHUB_APP_PRIVATE_KEY_FILE  to its private key (.pem). A short-lived
#                         installation token is minted for each registration
#                         and removal token. GITHUB_APP_INSTALLATION_ID is
#                         optional (looked up from the repo/org). App permission:
#                         repo→Administration (write), org→Self-hosted runners (write).
#   RUNNER_TOKEN          One-shot registration token from
#                         Settings → Actions → Runners → New runner (~1h).
# Scope, exactly one of:
#   GITHUB_REPOSITORY     "owner/repo" — repository runner.
#   GITHUB_ORG            "my-org"     — organization runner.
# Optional:
#   GITHUB_URL            GitHub server, default https://github.com. Set it for
#                         GitHub Enterprise Server (https://ghes.example.com)
#                         or GHE.com (https://my-company.ghe.com).
#   GITHUB_API_URL        API base; worked out from GITHUB_URL when unset:
#                         api.github.com, api.<name>.ghe.com, or <GITHUB_URL>/api/v3.
#   RUNNER_NAME           Defaults to the container hostname.
#   RUNNER_LABELS         Extra comma-separated labels (e.g. "gpu,large"); the
#                         runner always has ubuntu-24.04 (+ self-hosted, Linux, X64).
#   RUNNER_GROUP          Runner group (org scope only; ignored for repo scope).
#   RUNNER_WORKDIR        Job work directory. Default: _work.
#   RUNNER_SUDO           1 (default) = passwordless sudo for jobs.
#                         0 = no sudo; jobs can then not read the PAT.
#   RUNNER_EPHEMERAL      1 (default) = one job per registration (clean state).
#                         0 = persistent runner; keeps tool caches between jobs.
#   RUNNER_DISABLE_UPDATE 1 = pass --disableupdate (no self-update at runtime).
#   DOCKER_MODE
#                         none (default) | socket = use the host's Docker daemon
#                         through a mounted /var/run/docker.sock | dind = use a
#                         docker:dind sidecar at DOCKER_HOST (tcp://host:port).
#   DOCKER_CERT_PATH      dind: the sidecar's client TLS certificates
#                         (default /certs/client; no directory = no TLS).
#   DOCKER_WAIT_TIMEOUT   dind: seconds to wait for the sidecar (default 60).
#   DOCKER_PRUNE_AFTER_JOB 1 = after each job, remove the containers, networks
#                         and volumes it created (socket mode: one runner per
#                         host; dind: one runner per sidecar).
set -euo pipefail

# The image puts ~/.local/bin (writable by the runner user, so by jobs) first
# on PATH for jobs. This script runs as root and must never run a job's file,
# so it uses a root-only PATH; as_runner restores the image's PATH.
readonly RUNNER_PATH="${PATH}"
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

readonly RUNNER_USER=runner
readonly RUNNER_HOME=/home/runner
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
        env -u GITHUB_PAT -u GITHUB_PAT_FILE -u GITHUB_APP_PRIVATE_KEY_FILE -u RUNNER_TOKEN \
            HOME="${RUNNER_HOME}" USER="${RUNNER_USER}" LOGNAME="${RUNNER_USER}" PATH="${RUNNER_PATH}" \
            /usr/bin/setpriv --reuid="${RUNNER_USER}" --regid="${RUNNER_USER}" --init-groups -- "$@"
    else
        env -u GITHUB_PAT -u GITHUB_PAT_FILE -u GITHUB_APP_PRIVATE_KEY_FILE -u RUNNER_TOKEN PATH="${RUNNER_PATH}" "$@"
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

app_id="${GITHUB_APP_ID:-}"
app_installation_id="${GITHUB_APP_INSTALLATION_ID:-}"
app_key_file="${GITHUB_APP_PRIVATE_KEY_FILE:-}"
use_app=0
if [[ -n "${app_id}${app_installation_id}${app_key_file}" ]]; then
    use_app=1
    [[ -n "${app_id}" && -n "${app_key_file}" ]] \
        || die "GitHub App auth needs both GITHUB_APP_ID and GITHUB_APP_PRIVATE_KEY_FILE (GITHUB_APP_INSTALLATION_ID is optional)."
    [[ "${app_id}" =~ ^[0-9]+$ || "${app_id}" =~ ^Iv[0-9A-Za-z._-]+$ ]] \
        || die "GITHUB_APP_ID must be the app's numeric App ID or its Client ID (got '${app_id}')."
    [[ -z "${app_installation_id}" || "${app_installation_id}" =~ ^[0-9]+$ ]] \
        || die "GITHUB_APP_INSTALLATION_ID must be numeric (got '${app_installation_id}')."
    [[ -r "${app_key_file}" ]] || die "GITHUB_APP_PRIVATE_KEY_FILE (${app_key_file}) does not exist or is not readable."
    openssl pkey -noout -in "${app_key_file}" 2>/dev/null \
        || die "GITHUB_APP_PRIVATE_KEY_FILE (${app_key_file}) is not a valid private key (expected the app's .pem file)."
    if (( is_root )) && as_runner test -r "${app_key_file}"; then
        warn "GITHUB_APP_PRIVATE_KEY_FILE is readable by the '${RUNNER_USER}' user, so jobs can read it. Make it readable by root only (chmod 600) on the host."
    fi
fi

auth_set=()
[[ -n "${pat}" ]] && auth_set+=("GITHUB_PAT${GITHUB_PAT_FILE:+_FILE}")
(( use_app )) && auth_set+=(GITHUB_APP_ID)
[[ -n "${RUNNER_TOKEN:-}" ]] && auth_set+=(RUNNER_TOKEN)
if (( ${#auth_set[@]} == 0 )); then
    die "Set either GITHUB_PAT (recommended), GITHUB_PAT_FILE, GITHUB_APP_ID with GITHUB_APP_PRIVATE_KEY_FILE, or RUNNER_TOKEN."
elif (( ${#auth_set[@]} > 1 )); then
    printf -v auth_list '%s and ' "${auth_set[@]}"
    die "Set only one auth method (got ${auth_list% and })."
fi
if [[ -n "${pat}" ]]; then
    auth_method=pat
    credential="the PAT"
elif (( use_app )); then
    auth_method=app
    credential="the GitHub App's private key"
else
    auth_method=token
fi

if [[ -n "${GITHUB_REPOSITORY:-}" && -n "${GITHUB_ORG:-}" ]]; then
    die "Set GITHUB_REPOSITORY OR GITHUB_ORG, not both."
fi

# GitHub server and its API: github.com, GHE.com (<name>.ghe.com) or
# GitHub Enterprise Server.
github_url="${GITHUB_URL:-https://github.com}"
github_url="${github_url%/}"
[[ "${github_url}" =~ ^https?://([A-Za-z0-9.-]+)(:[0-9]+)?$ ]] \
    || die "GITHUB_URL must be the server's base URL, like https://github.com or https://ghes.example.com (got '${GITHUB_URL}')."
github_host="$(tr '[:upper:]' '[:lower:]' <<<"${BASH_REMATCH[1]}")"
if [[ -n "${GITHUB_API_URL:-}" ]]; then
    api_base="${GITHUB_API_URL%/}"
    [[ "${api_base}" =~ ^https?://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9._/-]*)?$ ]] \
        || die "GITHUB_API_URL must be a URL like https://ghes.example.com/api/v3 (got '${GITHUB_API_URL}')."
elif [[ "${github_host}" == github.com ]]; then
    api_base=https://api.github.com
elif [[ "${github_host}" =~ ^[a-z0-9-]+\.ghe\.com$ ]]; then
    api_base="https://api.${github_host}"
else
    api_base="${github_url}/api/v3"
fi
[[ "${github_url}" == http://* || "${api_base}" == http://* ]] \
    && warn "GITHUB_URL/GITHUB_API_URL use http://: credentials and tokens are sent unencrypted."
[[ "${github_host}" != github.com ]] && log "GitHub server: ${github_url} (API: ${api_base})"

runner_group="${RUNNER_GROUP:-}"
if [[ -n "${GITHUB_REPOSITORY:-}" ]]; then
    [[ "${GITHUB_REPOSITORY}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] \
        || die "GITHUB_REPOSITORY must be 'owner/repo' (got '${GITHUB_REPOSITORY}')."
    api_url="${api_base}/repos/${GITHUB_REPOSITORY}/actions/runners"
    config_url="${github_url}/${GITHUB_REPOSITORY}"
    app_lookup_url="${api_base}/repos/${GITHUB_REPOSITORY}/installation"
    # Least privilege: an installation token for this repository and
    # runner administration only.
    app_token_request="$(jq -cn --arg repo "${GITHUB_REPOSITORY#*/}" \
        '{repositories: [$repo], permissions: {administration: "write"}}')"
    if [[ -n "${runner_group}" ]]; then
        warn "RUNNER_GROUP is only used for organization runners; ignoring it for a repository runner."
        runner_group=""
    fi
elif [[ -n "${GITHUB_ORG:-}" ]]; then
    [[ "${GITHUB_ORG}" =~ ^[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?$ ]] \
        || die "GITHUB_ORG must be an organization name like 'my-org' (got '${GITHUB_ORG}')."
    api_url="${api_base}/orgs/${GITHUB_ORG}/actions/runners"
    config_url="${github_url}/${GITHUB_ORG}"
    app_lookup_url="${api_base}/orgs/${GITHUB_ORG}/installation"
    app_token_request='{"permissions":{"organization_self_hosted_runners":"write"}}'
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
# Every runner carries the golden image's label, so workflows target it with
# `runs-on: [self-hosted, ubuntu-24.04]` (a bare `ubuntu-24.04` goes to
# GitHub-hosted runners). RUNNER_LABELS adds to it; labels are case-insensitive.
image_label="ubuntu-24.04"
runner_labels="${RUNNER_LABELS:-}"
if [[ ",${runner_labels,,}," != *",${image_label},"* ]]; then
    runner_labels="${image_label}${runner_labels:+,${runner_labels}}"
fi
runner_workdir="${RUNNER_WORKDIR:-_work}"

# ---------------------------------------------------------------------------
# Root-only setup: sudo policy and work directory
# ---------------------------------------------------------------------------

if (( is_root )); then
    if [[ "${runner_sudo}" == "1" ]]; then
        echo "${RUNNER_USER} ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/runner
        chmod 0440 /etc/sudoers.d/runner
        [[ "${auth_method}" != token ]] && warn "RUNNER_SUDO=1: jobs can use sudo and can therefore read ${credential}. Set RUNNER_SUDO=0 to prevent this."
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

# auth_hint <status> <message>: explain a refused request for the configured auth method.
auth_hint() {
    local target="${GITHUB_REPOSITORY:-${GITHUB_ORG:-}}"
    if [[ "${auth_method}" == app ]]; then
        case "$1" in
            401) warn "Hint: GITHUB_APP_ID or the private key is wrong, the key was deleted from the app, or the host clock is off by more than a minute." ;;
            403) warn "Hint: the app lacks the permission: repository 'Administration: read & write' (repo runner) or organization 'Self-hosted runners: read & write' (org runner). After changing an app's permissions, approve them on the installation." ;;
            404)
                if [[ "$2" == "Integration not found" ]]; then
                    warn "Hint: no GitHub App has the ID '${app_id}'; check GITHUB_APP_ID (App ID or Client ID on the app's settings page)."
                else
                    warn "Hint: the app is not installed on '${target}', or GITHUB_APP_INSTALLATION_ID is wrong."
                fi
                ;;
            422) warn "Hint: the installation does not grant the needed permission, or does not include the repository '${target}'." ;;
        esac
    else
        case "$1" in
            401) warn "Hint: the PAT is invalid, expired or revoked." ;;
            403) warn "Hint: the PAT lacks the needed scope (repo runner: 'repo', org runner: 'admin:org'; fine-grained: Administration read & write), or it is not SSO-authorized for the organization." ;;
            404) warn "Hint: check that '${target}' exists and that the PAT can administer it." ;;
        esac
    fi
}

# api_call <what> <method> <url> <expected-status> <bearer> [json-body]
# Prints the response body. Returns 1 after retries are exhausted, 2 on a
# permanent error.
api_call() {
    local what="$1" method="$2" url="$3" want="$4" bearer="$5" data="${6:-}"
    local attempt=1 max_attempts=5 delay=2 resp status body message
    local -a body_args=()
    [[ -n "${data}" ]] && body_args=(-H "Content-Type: application/json" --data "${data}")
    while :; do
        # The Authorization header is passed on stdin so the credential never
        # appears in a process command line (/proc/<pid>/cmdline is world-readable).
        resp="$(printf 'Authorization: Bearer %s\n' "${bearer}" | curl -sS -X "${method}" \
            -H @- \
            -H "Accept: application/vnd.github+json" \
            -H "X-GitHub-Api-Version: 2022-11-28" \
            "${body_args[@]}" \
            --connect-timeout 10 --max-time 30 \
            -w '\n%{http_code}' \
            "${url}" 2>&1)" || resp=$'\n000'
        status="${resp##*$'\n'}"
        body="${resp%$'\n'*}"

        if [[ "${status}" == "${want}" ]]; then
            printf '%s\n' "${body}"
            return 0
        fi

        message="$(jq -r '.message // empty' <<<"${body}" 2>/dev/null || true)"
        case "${status}" in
            000|429|5??)
                if (( attempt >= max_attempts )); then
                    warn "Could not get a ${what} after ${max_attempts} attempts (last: HTTP ${status}${message:+ $message})."
                    return 1
                fi
                warn "Getting ${what} failed (HTTP ${status}${message:+ $message}); retrying in ${delay}s (${attempt}/${max_attempts})."
                sleep "${delay}"
                attempt=$(( attempt + 1 ))
                delay=$(( delay * 2 ))
                ;;
            *)
                warn "GitHub refused the ${what} request: HTTP ${status}${message:+ - $message}"
                auth_hint "${status}" "${message}"
                return 2
                ;;
        esac
    done
}

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# app_jwt: prints a JWT signed with the app's private key, valid for 10 minutes
# (backdated 60s for clock drift).
app_jwt() {
    local now header payload sig
    now="$(date +%s)"
    header="$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | b64url)"
    payload="$(jq -jcn --arg iss "${app_id}" --argjson iat "$(( now - 60 ))" --argjson exp "$(( now + 540 ))" \
        '{iat: $iat, exp: $exp, iss: ($iss | tonumber? // $iss)}' | b64url)"
    sig="$(printf '%s' "${header}.${payload}" | openssl dgst -sha256 -binary -sign "${app_key_file}" | b64url)"
    [[ -n "${sig}" ]] || { warn "Could not sign the GitHub App JWT with ${app_key_file}."; return 2; }
    printf '%s.%s.%s\n' "${header}" "${payload}" "${sig}"
}

# app_installation_token: prints a fresh installation token (valid 1 hour).
app_installation_token() {
    local jwt id body
    jwt="$(app_jwt)" || return $?
    id="${app_installation_id}"
    if [[ -z "${id}" ]]; then
        body="$(api_call "app installation lookup" GET "${app_lookup_url}" 200 "${jwt}")" || return $?
        id="$(jq -er '.id // empty' <<<"${body}")" || { warn "GitHub returned no installation ID."; return 1; }
    fi
    body="$(api_call "installation-token" POST "${api_base}/app/installations/${id}/access_tokens" 201 "${jwt}" "${app_token_request}")" || return $?
    jq -er '.token // empty' <<<"${body}" || { warn "GitHub returned 201 without an installation token."; return 1; }
}

# mint_token <registration-token|remove-token>
# Prints the token. Returns 1 after retries are exhausted, 2 on a permanent error.
mint_token() {
    local kind="$1" bearer body
    if [[ "${auth_method}" == app ]]; then
        bearer="$(app_installation_token)" || return $?
    else
        bearer="${pat}"
    fi
    body="$(api_call "${kind}" POST "${api_url}/${kind}" 201 "${bearer}")" || return $?
    jq -er '.token // empty' <<<"${body}" && return 0
    warn "GitHub returned 201 without a token."
    return 1
}

if [[ "${auth_method}" != token ]]; then
    [[ "${auth_method}" == app ]] && log "GitHub App ${app_id}: requesting an installation token${app_installation_id:+ for installation ${app_installation_id}}"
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
config_args+=(--labels "${runner_labels}")
log "Labels: ${runner_labels} (the runner adds self-hosted, Linux, X64)"
[[ -n "${runner_group}" ]]  && config_args+=(--runnergroup "${runner_group}")

as_runner ./config.sh "${config_args[@]}"

# With a PAT or an app, a fresh removal token is minted at shutdown; drop the
# registration token now. With RUNNER_TOKEN, it is the only token we have.
[[ "${auth_method}" != token ]] && unset reg_token

deregister() {
    [[ -f .runner ]] || return 0
    local token rc=0
    if [[ "${auth_method}" != token ]]; then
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
