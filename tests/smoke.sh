#!/usr/bin/env bash
# Smoke tests for the runner image. Needs Docker; does not need GitHub
# credentials (the PAT tests use a fake token, which GitHub rejects with 401).
#
#   tests/smoke.sh [image]        default image: github-action-runner:ci
#
# Exits non-zero if any test fails.
set -uo pipefail

IMAGE="${1:-github-action-runner:ci}"
STUB_IMAGE="${IMAGE}-stub"
HERE="$(cd "$(dirname "$0")" && pwd)"
PREFIX="gha-smoke-$$"
FAKE_PAT="ghp_SMOKETESTFAKETOKEN0000000000000000000"

passed=0
failed=0
pass() { echo "  ok   $1"; passed=$((passed + 1)); }
fail() { echo "  FAIL $1"; failed=$((failed + 1)); }
check() { local name="$1"; shift; if "$@"; then pass "${name}"; else fail "${name}"; fi; }

cleanup() { docker ps -aq --filter "name=${PREFIX}" | xargs -r docker rm -f >/dev/null 2>&1; }
trap cleanup EXIT

# wait_for_log <container> <pattern> <seconds>
wait_for_log() {
    local i
    for ((i = 0; i < $3 * 2; i++)); do
        grep -q -- "$2" < <(docker logs "$1" 2>&1) && return 0
        sleep 0.5
    done
    echo "    (timed out waiting for '$2'; logs follow)"
    docker logs "$1" 2>&1 | indent
    return 1
}

indent() { sed 's/^/    | /'; }
# lacks <pattern> <text>: true if text does not contain pattern
lacks() { ! grep -q -- "$1" <<<"$2"; }
# before <pattern-a> <pattern-b> <text>: both occur and a comes first
before() {
    local a b
    a="$(grep -n -m1 -- "$1" <<<"$3" | cut -d: -f1)"
    b="$(grep -n -m1 -- "$2" <<<"$3" | cut -d: -f1)"
    [[ -n "${a}" && -n "${b}" && "${a}" -lt "${b}" ]]
}
exit_code() { docker inspect -f '{{.State.ExitCode}}' "$1"; }

# ---------------------------------------------------------------------------
echo "== Configuration errors"
# expect_error <name> <message> [docker run args...]
expect_error() {
    local name="$1" message="$2" out rc
    shift 2
    out="$(timeout 30 docker run --rm "$@" "${IMAGE}" 2>&1)"
    rc=$?
    if [[ ${rc} -eq 1 ]] && grep -qF -- "${message}" <<<"${out}"; then
        pass "${name}"
    else
        fail "${name} (exit ${rc})"
        indent <<<"${out}"
    fi
}
expect_error "no auth" "Set either GITHUB_PAT" -e GITHUB_REPOSITORY=a/b
expect_error "PAT and RUNNER_TOKEN" "not both" -e GITHUB_PAT=x -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b
expect_error "GITHUB_PAT and GITHUB_PAT_FILE" "GITHUB_PAT or GITHUB_PAT_FILE, not both" -e GITHUB_PAT=x -e GITHUB_PAT_FILE=/etc/hostname -e GITHUB_REPOSITORY=a/b
expect_error "missing GITHUB_PAT_FILE" "does not exist or is not readable" -e GITHUB_PAT_FILE=/nope -e GITHUB_REPOSITORY=a/b
expect_error "no scope" "Set either GITHUB_REPOSITORY or GITHUB_ORG" -e RUNNER_TOKEN=y
expect_error "repo and org" "Set GITHUB_REPOSITORY OR GITHUB_ORG, not both" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e GITHUB_ORG=c
expect_error "repo given as URL" "must be 'owner/repo'" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=https://github.com/a/b
expect_error "invalid org" "must be an organization name" -e RUNNER_TOKEN=y -e GITHUB_ORG=-bad
expect_error "invalid RUNNER_SUDO" "RUNNER_SUDO must be 0 or 1" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e RUNNER_SUDO=yes

# ---------------------------------------------------------------------------
echo "== Image"
run_in() { docker run --rm --entrypoint "" "$@"; }
check "runner user exists, not root" \
    test "$(run_in "${IMAGE}" id -u runner)" != "0"
# shellcheck disable=SC2016  # expands inside the container
check "entrypoint is root-owned and not writable by runner" \
    run_in -u runner "${IMAGE}" sh -c '[ "$(stat -c %U /usr/local/bin/entrypoint.sh)" = root ] && [ ! -w /usr/local/bin/entrypoint.sh ]'
check "no sudoers entry baked into the image" \
    run_in "${IMAGE}" sh -c '[ ! -e /etc/sudoers.d/runner ]'
# shellcheck disable=SC2016  # expands inside the container
check "apt lists cleaned" \
    run_in "${IMAGE}" sh -c '[ -z "$(ls -A /var/lib/apt/lists | grep -v -e ^partial$ -e ^lock$)" ]'
expected_version="$(docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "${IMAGE}" | sed -n 's/^RUNNER_VERSION=//p')"
# Fails with "Exec format error" if the runner was built for another arch (#20).
version_out="$(run_in -u runner -w /home/runner "${IMAGE}" ./config.sh --version 2>&1)"
if [[ "$(tail -n1 <<<"${version_out}" | tr -d '[:space:]')" == "${expected_version}" ]]; then
    pass "config.sh --version matches RUNNER_VERSION (${expected_version})"
else
    fail "config.sh --version matches RUNNER_VERSION (${expected_version})"
    indent <<<"${version_out}"
fi

# ---------------------------------------------------------------------------
echo "== PAT handling (fake PAT, GitHub answers 401)"
for sudo in 1 0; do
    c="${PREFIX}-pat${sudo}"
    docker run -d --name "${c}" -e GITHUB_PAT="${FAKE_PAT}" -e GITHUB_REPOSITORY=octocat/hello-world \
        -e RUNNER_SUDO="${sudo}" -e RUNNER_GROUP=ignored "${IMAGE}" >/dev/null
    if ! wait_for_log "${c}" "Waiting 60s before exiting" 60; then
        fail "RUNNER_SUDO=${sudo}: 401 is reported and the restart loop is slowed"
        continue
    fi
    pass "RUNNER_SUDO=${sudo}: 401 is reported and the restart loop is slowed"
    logs="$(docker logs "${c}" 2>&1)"
    check "RUNNER_SUDO=${sudo}: GitHub's message and a hint are shown" \
        grep -q "HTTP 401 - Bad credentials" <<<"${logs}"
    check "RUNNER_SUDO=${sudo}: RUNNER_GROUP ignored for repo runner with a warning" \
        grep -q "RUNNER_GROUP is only used for organization runners" <<<"${logs}"
    check "RUNNER_SUDO=${sudo}: PAT never appears in the logs" \
        lacks "${FAKE_PAT}" "${logs}"
    check "RUNNER_SUDO=${sudo}: tini is PID 1" \
        test "$(docker exec "${c}" cat /proc/1/comm)" = "tini"
    check "RUNNER_SUDO=${sudo}: runner user cannot read PID 1's environment" \
        bash -c "! docker exec -u runner '${c}' cat /proc/1/environ >/dev/null 2>&1"
    if [[ "${sudo}" == 1 ]]; then
        check "RUNNER_SUDO=1: passwordless sudo works" docker exec -u runner "${c}" sudo -n true
        check "RUNNER_SUDO=1: warning about PAT exposure is logged" \
            grep -q "jobs can use sudo and can therefore read the PAT" <<<"${logs}"
    else
        check "RUNNER_SUDO=0: sudo is refused" bash -c "! docker exec -u runner '${c}' sudo -n true 2>/dev/null"
    fi
    docker rm -f "${c}" >/dev/null
done

# ---------------------------------------------------------------------------
echo "== Lifecycle (stub config.sh / run.sh)"
docker build -q --build-arg IMAGE="${IMAGE}" -t "${STUB_IMAGE}" "${HERE}/stub" >/dev/null || { fail "build stub image"; exit 1; }

start_stub() { docker run -d --name "$1" -e RUNNER_TOKEN=AFAKEREGTOKEN -e GITHUB_REPOSITORY=a/b "${@:2}" "${STUB_IMAGE}" >/dev/null; }

c="${PREFIX}-idle"
start_stub "${c}" -e RUNNER_WORKDIR=/runner-work
wait_for_log "${c}" "stub run.sh" 20 >/dev/null
logs="$(docker logs "${c}" 2>&1)"
check "config.sh and run.sh run as the runner user" lacks "uid=0 " "${logs}"
check "no secrets in config.sh's environment" lacks "secrets in env: [1-9]" "${logs}"
check "config.sh gets --ephemeral, --replace and the work directory" \
    grep -q -- "--work /runner-work --unattended --replace --ephemeral" <<<"${logs}"
check "absolute RUNNER_WORKDIR is created and owned by runner" \
    test "$(docker exec "${c}" stat -c %U /runner-work)" = "runner"
docker stop -t 20 "${c}" >/dev/null
logs="$(docker logs "${c}" 2>&1)"
check "idle SIGTERM stops run.sh" grep -q "stub run.sh\] got INT" <<<"${logs}"
check "idle SIGTERM deregisters" grep -q "stub config.sh\] uid=[0-9]* args: remove" <<<"${logs}"
check "idle SIGTERM exits 143" test "$(exit_code "${c}")" = 143

c="${PREFIX}-busy"
start_stub "${c}" -e FAKE_JOB=6
wait_for_log "${c}" "stub run.sh" 20 >/dev/null
sleep 1
docker stop -t 30 "${c}" >/dev/null
logs="$(docker logs "${c}" 2>&1)"
check "SIGTERM during a job lets the job finish first" \
    before "job done" "args: remove" "${logs}"
check "SIGTERM during a job exits 143" test "$(exit_code "${c}")" = 143

c="${PREFIX}-done"
start_stub "${c}" -e FAKE_JOB=1
wait_for_log "${c}" "job done" 20 >/dev/null
sleep 1
check "runner exits 0 after its job" test "$(exit_code "${c}")" = 0
check "no deregistration after a normal job end" lacks "args: remove" "$(docker logs "${c}" 2>&1)"
docker start "${c}" >/dev/null
sleep 3
check "docker restart reconfigures despite leftover .runner" \
    test "$(docker logs "${c}" 2>&1 | grep -c 'args: --url')" = 2
docker rmi -f "${STUB_IMAGE}" >/dev/null 2>&1

# ---------------------------------------------------------------------------
echo
echo "${passed} passed, ${failed} failed"
[[ ${failed} -eq 0 ]]
