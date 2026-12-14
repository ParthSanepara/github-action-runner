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
echo "Testing ${IMAGE}"
HERE="$(cd "$(dirname "$0")" && pwd)"
PREFIX="gha-smoke-$$"
FAKE_PAT="ghp_SMOKETESTFAKETOKEN0000000000000000000"

passed=0
failed=0
pass() { echo "  ok   $1"; passed=$((passed + 1)); }
fail() { echo "  FAIL $1"; failed=$((failed + 1)); }
check() { local name="$1"; shift; if "$@"; then pass "${name}"; else fail "${name}"; fi; }
# quiet <command...>: run a check's command without its output (the check's
# own ok/FAIL line must stay visible, so do not redirect `check` itself).
quiet() { "$@" >/dev/null 2>&1; }

cleanup() {
    docker ps -aq --filter "name=${PREFIX}" | xargs -r docker rm -f >/dev/null 2>&1
    docker network ls -q --filter "name=${PREFIX}" | xargs -r docker network rm >/dev/null 2>&1
    docker volume ls -q --filter "name=${PREFIX}" | xargs -r docker volume rm >/dev/null 2>&1
}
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
expect_error "PAT and RUNNER_TOKEN" "Set only one auth method (got GITHUB_PAT and RUNNER_TOKEN)" -e GITHUB_PAT=x -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b
expect_error "app ID without key file" "needs both GITHUB_APP_ID and GITHUB_APP_PRIVATE_KEY_FILE" -e GITHUB_APP_ID=1 -e GITHUB_REPOSITORY=a/b
expect_error "invalid app ID" "GITHUB_APP_ID must be the app's numeric App ID or its Client ID" -e GITHUB_APP_ID=my-app -e GITHUB_APP_PRIVATE_KEY_FILE=/etc/hostname -e GITHUB_REPOSITORY=a/b
expect_error "invalid installation ID" "GITHUB_APP_INSTALLATION_ID must be numeric" -e GITHUB_APP_ID=1 -e GITHUB_APP_INSTALLATION_ID=x -e GITHUB_APP_PRIVATE_KEY_FILE=/etc/hostname -e GITHUB_REPOSITORY=a/b
expect_error "missing app key file" "does not exist or is not readable" -e GITHUB_APP_ID=1 -e GITHUB_APP_PRIVATE_KEY_FILE=/nope -e GITHUB_REPOSITORY=a/b
expect_error "app key file is not a key" "is not a valid private key" -e GITHUB_APP_ID=1 -e GITHUB_APP_PRIVATE_KEY_FILE=/etc/hostname -e GITHUB_REPOSITORY=a/b
expect_error "GITHUB_PAT and GITHUB_PAT_FILE" "GITHUB_PAT or GITHUB_PAT_FILE, not both" -e GITHUB_PAT=x -e GITHUB_PAT_FILE=/etc/hostname -e GITHUB_REPOSITORY=a/b
expect_error "missing GITHUB_PAT_FILE" "does not exist or is not readable" -e GITHUB_PAT_FILE=/nope -e GITHUB_REPOSITORY=a/b
expect_error "no scope" "Set either GITHUB_REPOSITORY or GITHUB_ORG" -e RUNNER_TOKEN=y
expect_error "repo and org" "Set GITHUB_REPOSITORY OR GITHUB_ORG, not both" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e GITHUB_ORG=c
expect_error "repo given as URL" "must be 'owner/repo'" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=https://github.com/a/b
expect_error "invalid org" "must be an organization name" -e RUNNER_TOKEN=y -e GITHUB_ORG=-bad
expect_error "GITHUB_URL with a path" "GITHUB_URL must be the server's base URL" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e GITHUB_URL=https://ghes.example.com/a/b
expect_error "GITHUB_URL without scheme" "GITHUB_URL must be the server's base URL" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e GITHUB_URL=ghes.example.com
expect_error "invalid GITHUB_API_URL" "GITHUB_API_URL must be a URL" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e GITHUB_API_URL=ftp://x
expect_error "invalid RUNNER_SUDO" "RUNNER_SUDO must be 0 or 1" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e RUNNER_SUDO=yes
expect_error "invalid RUNNER_EPHEMERAL" "RUNNER_EPHEMERAL must be 0 or 1" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e RUNNER_EPHEMERAL=no
expect_error "invalid DOCKER_MODE" "DOCKER_MODE must be 'none', 'socket' or 'dind'" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e DOCKER_MODE=podman
expect_error "dind mode without DOCKER_HOST" "DOCKER_MODE=dind needs DOCKER_HOST" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e DOCKER_MODE=dind
expect_error "dind mode with a unix DOCKER_HOST" "DOCKER_HOST must be tcp://host:port" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e DOCKER_MODE=dind -e DOCKER_HOST=unix:///var/run/docker.sock
expect_error "dind mode, invalid DOCKER_WAIT_TIMEOUT" "DOCKER_WAIT_TIMEOUT must be a number" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e DOCKER_MODE=dind -e DOCKER_HOST=tcp://docker:2376 -e DOCKER_WAIT_TIMEOUT=soon
expect_error "dind mode, no daemon" "did not answer within 2s" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e DOCKER_MODE=dind -e DOCKER_HOST=tcp://127.0.0.1:2376 -e DOCKER_WAIT_TIMEOUT=2
expect_error "socket mode without socket" "/var/run/docker.sock is not mounted" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e DOCKER_MODE=socket
expect_error "prune without socket mode" "DOCKER_PRUNE_AFTER_JOB=1 needs DOCKER_MODE=socket" -e RUNNER_TOKEN=y -e GITHUB_REPOSITORY=a/b -e DOCKER_PRUNE_AFTER_JOB=1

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
check "tools: gh, python3 (pip, venv), openssl, xz, gpg" \
    quiet run_in -u runner "${IMAGE}" sh -c 'gh --version && python3 -m pip --version && python3 -m venv --help && openssl version && xz --version && gpg --version'
check "tools: docker CLI with compose and buildx plugins" \
    quiet run_in -u runner "${IMAGE}" sh -c 'docker --version && docker compose version && docker buildx version'
check "tools: gcc, make" \
    quiet run_in -u runner "${IMAGE}" sh -c 'gcc --version && make --version'

# Golden image group G1 (images/toolset.json, #38).
toolset="${HERE}/../images/toolset.json"
# shellcheck disable=SC2016  # jq variables, not shell
read -r -a apt_pkgs <<<"$(jq -r '(.pins.apt_substitutes // {}) as $sub | (.apt.vital_packages[], .apt.common_packages[], .apt.cmd_packages[]) | $sub[.] // .' "${toolset}" | tr '\n' ' ')"
check "G1: all ${#apt_pkgs[@]} apt packages of the hosted image are installed" \
    quiet run_in "${IMAGE}" dpkg-query -W "${apt_pkgs[@]}"
lfs_v="$(jq -r .pins.git_lfs.version "${toolset}")"
zstd_v="$(jq -r .pins.zstd.version "${toolset}")"
yq_v="$(jq -r .pins.yq.version "${toolset}")"
check "G1: git-lfs ${lfs_v}, zstd ${zstd_v}, yq ${yq_v} (pinned)" \
    quiet run_in -u runner "${IMAGE}" sh -c "git lfs version | grep -F 'git-lfs/${lfs_v} ' && zstd --version | grep -F 'v${zstd_v},' && yq --version | grep -F 'v${yq_v}'"
# shellcheck disable=SC2016  # expands inside the container
check "G1: git from the git-core PPA (newer than the archive's 2.43), PPA source removed" \
    quiet run_in -u runner "${IMAGE}" sh -c 'v="$(git --version | cut -d" " -f3)"; [ "$(printf "%s\n" 2.44 "$v" | sort -V | head -1)" = 2.44 ] && [ ! -e /etc/apt/sources.list.d/git-core-ppa.list ]'
check "G1: git LFS filters, safe.directory and github.com host keys are configured" \
    quiet run_in -u runner "${IMAGE}" sh -c 'git config --system filter.lfs.process && git config --system --get-all safe.directory | grep -qx "*" && grep -q "^github.com ssh-ed25519 " /etc/ssh/ssh_known_hosts'
# shellcheck disable=SC2016  # expands inside the container
check "G1: LANG=C.UTF-8, en_US.UTF-8 generated, python is python3" \
    quiet run_in -u runner "${IMAGE}" sh -c '[ "$LANG" = C.UTF-8 ] && locale -a | grep -qix "en_US.utf8" && python --version | grep -q "^Python 3"'
check "G1: no SSH host keys baked into the image (sshd creates them when started)" \
    run_in "${IMAGE}" sh -c '! ls /etc/ssh/ssh_host_* 2>/dev/null'
check "G1: apt assumes yes, as on hosted runners" \
    quiet run_in "${IMAGE}" sh -c 'apt-config dump APT::Get::Assume-Yes | grep -q true'

# Golden image group G2: compilers and build tools.
read -r -a cc_cmds <<<"$(jq -r '(.gcc.versions[], .gfortran.versions[]), (.clang.versions[] | "clang-\(.)", "clang++-\(.)", "clang-format-\(.)", "clang-tidy-\(.)", "ld.lld-\(.)"), "lldb-\(.clang.default_version)"' "${toolset}" | tr '\n' ' ')"
check "G2: ${#cc_cmds[@]} compilers and LLVM tools run (g++, gfortran, clang 16-18 ...)" \
    quiet run_in -u runner "${IMAGE}" bash -c 'for c in "$@"; do "$c" --version >/dev/null || { echo "missing: $c"; exit 1; }; done' _ "${cc_cmds[@]}"
clang_default="$(jq -r .clang.default_version "${toolset}")"
cmake_v="$(jq -r .cmake.version "${toolset}")"
ninja_v="$(jq -r .pins.ninja.version "${toolset}")"
check "G2: clang is Clang ${clang_default}; cmake ${cmake_v}; ninja ${ninja_v}" \
    quiet run_in -u runner "${IMAGE}" sh -c "clang --version | grep -q 'clang version ${clang_default}\.' && clang-format --version | grep -q 'version ${clang_default}\.' && cmake --version | grep -qx 'cmake version ${cmake_v}' && [ \"\$(ninja --version)\" = ${ninja_v} ] && gfortran --version"
# shellcheck disable=SC2016  # expands inside the container
check "G2: a C++ program builds with cmake + ninja + clang and runs" \
    quiet run_in -u runner "${IMAGE}" bash -c 'd=$(mktemp -d) && cd "$d" && printf "cmake_minimum_required(VERSION 3.20)\nproject(t CXX)\nadd_executable(t t.cpp)\n" > CMakeLists.txt && printf "#include <iostream>\nint main(){std::cout<<\"ok\";}\n" > t.cpp && CXX=clang++ cmake -G Ninja -S . -B b && cmake --build b && [ "$(./b/t)" = ok ]'

# Golden image group G3a: Node.js + npm tools, nvm, Python + pipx, Ruby.
node_v="$(jq -r .pins.node.version "${toolset}")"
read -r -a npm_cmds <<<"$(jq -r '.node_modules[].command' "${toolset}" | tr '\n' ' ')"
check "G3a: node ${node_v}, npm, and the ${#npm_cmds[@]} npm tools run (yarn, tsc, lerna ...)" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; [ "$(node --version)" = "v$1" ]; npm --version; shift; for c in "$@"; do "$c" --version >/dev/null 2>&1 || { echo "fails: $c"; exit 1; }; done' _ "${node_v}" "${npm_cmds[@]}"
# shellcheck disable=SC2016  # expands inside the container
check "G3a: bazel and bazelisk on PATH, fallback Bazel version pinned" \
    quiet run_in -u runner "${IMAGE}" sh -c 'command -v bazel && command -v bazelisk && case "$USE_BAZEL_FALLBACK_VERSION" in silent:[0-9]*) ;; *) exit 1 ;; esac'
# shellcheck disable=SC2016  # expands inside the container
check "G3a: npm install -g goes to ~/.local, /usr/local is not writable by runner" \
    quiet run_in -u runner "${IMAGE}" sh -c '[ "$(npm config get prefix)" = /home/runner/.local ] && [ ! -w /usr/local/bin ] && [ ! -w /usr/local/lib/node_modules ]'
nvm_v="$(jq -r .pins.nvm.version "${toolset}")"
check "G3a: nvm ${nvm_v} in ~/.nvm, loaded by login shells" \
    quiet run_in -u runner "${IMAGE}" bash -lc "[ \"\$(nvm --version)\" = ${nvm_v} ]"
pipx_v="$(jq -r .pins.pipx.version "${toolset}")"
read -r -a pipx_cmds <<<"$(jq -r '.pipx[].cmd' "${toolset}" | tr '\n' ' ')"
check "G3a: pipx ${pipx_v} and its packages run (${pipx_cmds[*]})" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; [ "$(pipx --version)" = "$1" ]; shift; for c in "$@"; do "$c" --version; done' _ "${pipx_v}" "${pipx_cmds[@]}"
check "G3a: pipx install works as runner (PIPX_HOME owned by runner)" \
    quiet run_in -u runner "${IMAGE}" sh -c '[ -w "$PIPX_HOME" ] && [ -w "$PIPX_BIN_DIR" ]'
check "G3a: ruby 3.2 with the toolset gems (fastlane, multi_json)" \
    quiet run_in -u runner -e FASTLANE_SKIP_UPDATE_CHECK=1 -e FASTLANE_HIDE_CHANGELOG=1 "${IMAGE}" sh -c 'ruby --version | grep -q "^ruby 3\.2\." && ruby -e "require %q(multi_json)" && fastlane --version'

# Golden image group G3b: Java, Ant, Maven, Gradle, Kotlin.
read -r -a java_versions <<<"$(jq -r '.java.versions[]' "${toolset}" | tr '\n' ' ')"
java_default="$(jq -r .java.default "${toolset}")"
check "G3b: Temurin JDKs ${java_versions[*]} run from JAVA_HOME_<v>_X64; java is ${java_default}" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; d=$1; shift; for v in "$@"; do h="JAVA_HOME_${v}_X64"; "${!h}/bin/java" -version 2>&1 | grep -qi temurin; done; [ "$JAVA_HOME" = "/usr/lib/jvm/temurin-${d}-jdk-amd64" ]; java -version 2>&1 | grep -q "version \"${d}\."; javac -version' _ "${java_default}" "${java_versions[@]}"
# shellcheck disable=SC2016  # expands inside the container
check "G3b: JDKs are in the tool cache for setup-java (Java_Temurin-Hotspot_jdk/<version>/x64)" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; for v in "$@"; do ls -d /opt/hostedtoolcache/Java_Temurin-Hotspot_jdk/"${v}".*/x64/bin/java; ls /opt/hostedtoolcache/Java_Temurin-Hotspot_jdk/"${v}".*/x64.complete; done' _ "${java_versions[@]}"
maven_v="$(jq -r .pins.maven.version "${toolset}")"
gradle_v="$(jq -r .pins.gradle.version "${toolset}")"
kotlin_v="$(jq -r .pins.kotlin.version "${toolset}")"
check "G3b: Maven ${maven_v}, Gradle ${gradle_v}, Kotlin ${kotlin_v}, Ant" \
    quiet run_in -u runner "${IMAGE}" sh -c "mvn --version | grep -q 'Apache Maven ${maven_v} ' && gradle --version --no-daemon | grep -q '^Gradle ${gradle_v}\$' && kotlin -version 2>&1 | grep -q 'version ${kotlin_v}' && ant -version && [ -d \"\$ANT_HOME\" ] && [ -d \"\$GRADLE_HOME\" ]"

# Golden image group G3c: PHP, Rust, PowerShell.
php_v="$(jq -r '.php.versions[0]' "${toolset}")"
composer_v="$(jq -r .pins.composer.version "${toolset}")"
phpunit_v="$(jq -r .pins.phpunit.version "${toolset}")"
check "G3c: PHP ${php_v} (Xdebug on, pcov off), Composer ${composer_v}, PHPUnit ${phpunit_v}" \
    quiet run_in -u runner "${IMAGE}" sh -c "php --version | grep -q '^PHP ${php_v}\.' && php -m | grep -qx 'Xdebug' && ! php -m | grep -qx pcov && php -m | grep -qx intl && composer --version 2>/dev/null | grep -q ' ${composer_v} ' && phpunit --version | grep -q ' ${phpunit_v} '"
rust_v="$(jq -r .pins.rust.version "${toolset}")"
# shellcheck disable=SC2016  # expands inside the container
check "G3c: Rust ${rust_v} (rustfmt, clippy) builds a crate offline; rustup dirs owned by runner" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; rustc --version | grep -q "^rustc $1 "; cargo fmt --version; cargo clippy --version; [ -O "$RUSTUP_HOME" ] && [ -O "$CARGO_HOME" ]; d=$(mktemp -d); cd "$d"; cargo new -q --offline t; cd t; cargo build -q --offline; [ "$(./target/debug/t)" = "Hello, world!" ]' _ "${rust_v}"
pwsh_v="$(jq -r .pins.powershell.version "${toolset}")"
# shellcheck disable=SC2016  # jq variables, not shell
read -r -a ps_modules <<<"$(jq -r '.pins.powershell_modules as $p | .powershellModules[] | "\(.name)=\((.versions // [])[0] // $p[.name])"' "${toolset}" | tr '\n' ' ')"
check "G3c: PowerShell ${pwsh_v} with ${ps_modules[*]}" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; pwsh --version | grep -qx "PowerShell $1"; shift; for m in "$@"; do pwsh -NoProfile -Command "if (-not (Get-Module -ListAvailable -Name ${m%%=*} | Where-Object Version -eq ${m#*=})) { exit 1 }" || { echo "missing: $m"; exit 1; }; done' _ "${pwsh_v}" "${ps_modules[@]}"
# Golden image group G3d: .NET.
dotnet_sdks="$(jq -r '.pins.dotnet_sdks | keys[]' "${toolset}" | sort -V | tr '\n' ' ')"
nbgv_v="$(jq -r .pins.dotnet_tools.nbgv.version "${toolset}")"
# shellcheck disable=SC2016  # expands inside the container
check "G3d: .NET SDKs exactly ${dotnet_sdks}" \
    quiet run_in -u runner "${IMAGE}" bash -c '[ "$(dotnet --list-sdks | cut -d" " -f1 | sort -V | tr "\n" " ")" = "$1" ]' _ "${dotnet_sdks}"
# shellcheck disable=SC2016  # expands inside the container
check "G3d: dotnet builds and runs a console app as runner (newest SDK); DOTNET_* env as hosted" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; [ "$DOTNET_NOLOGO" = 1 ] && [ "$DOTNET_MULTILEVEL_LOOKUP" = 0 ]; export DOTNET_CLI_TELEMETRY_OPTOUT=1; d=$(mktemp -d); cd "$d"; dotnet new console -o app >/dev/null; cd app; [ "$(dotnet run)" = "Hello, World!" ]'
# shellcheck disable=SC2016  # expands inside the container
check "G3d: nbgv ${nbgv_v} on PATH from ~/.dotnet/tools, owned by runner" \
    quiet run_in -u runner "${IMAGE}" bash -c '[ "$(command -v nbgv)" = /home/runner/.dotnet/tools/nbgv ] && nbgv --version | grep -q "^$1+" && [ -O /home/runner/.dotnet/tools ]' _ "${nbgv_v}"
# Golden image group G3e: Swift, Julia, Haskell, Miniconda.
swift_v="$(jq -r .pins.swift.version "${toolset}")"
julia_v="$(jq -r .pins.julia.version "${toolset}")"
conda_v="$(jq -r .pins.miniconda.version "${toolset}")"
# shellcheck disable=SC2016  # expands inside the container
check "G3e: Swift ${swift_v} compiles and runs a program as runner; SWIFT_PATH set" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; swift --version 2>&1 | grep -q "Swift version $1 "; [ -x "$SWIFT_PATH/swift" ]; d=$(mktemp -d); cd "$d"; echo "print(\"ok\")" > m.swift; swiftc m.swift -o m; [ "$(./m)" = ok ]' _ "${swift_v}"
check "G3e: Julia ${julia_v} runs" \
    quiet run_in -u runner "${IMAGE}" bash -c '[ "$(julia --version)" = "julia version $1" ] && [ "$(julia -e "print(1+1)")" = 2 ]' _ "${julia_v}"
# shellcheck disable=SC2016  # jq variables, not shell
read -r ghcup_v ghc_v cabal_v stack_v <<<"$(jq -r '.pins | "\(.ghcup.version) \(.haskell.ghc) \(.haskell.cabal) \(.haskell.stack)"' "${toolset}")"
# shellcheck disable=SC2016  # expands inside the container
check "G3e: GHCup ${ghcup_v}, GHC ${ghc_v} compiles a program, Cabal ${cabal_v}, Stack ${stack_v}; ~/.ghcup owned by runner" \
    quiet run_in -u runner "${IMAGE}" bash -c 'set -e; ghcup --version | grep -q " v$1$"; [ "$(ghc --numeric-version)" = "$2" ]; [ "$(cabal --numeric-version)" = "$3" ]; [ "$(stack --numeric-version)" = "$4" ]; [ -O "$GHCUP_INSTALL_BASE_PREFIX/.ghcup/bin" ]; d=$(mktemp -d); cd "$d"; echo "main = putStrLn \"ok\"" > a.hs; ghc -v0 a.hs; [ "$(./a)" = ok ]' _ "${ghcup_v}" "${ghc_v}" "${cabal_v}" "${stack_v}"
# shellcheck disable=SC2016  # expands inside the container
check "G3e: Miniconda ${conda_v} in \$CONDA, conda on PATH" \
    quiet run_in -u runner "${IMAGE}" bash -c '[ "$CONDA" = /usr/share/miniconda ] && [ "$(conda --version)" = "conda $1" ] && [ "$(command -v conda)" = /usr/bin/conda ]' _ "${conda_v}"
# shellcheck disable=SC2016  # expands inside the container
check "runner owns ~/.nvm, PIPX_HOME and the tool cache (set in the install layers)" \
    quiet run_in -u runner "${IMAGE}" sh -c '[ "$(id -u)" = 1001 ] && [ -O "$NVM_DIR" ] && [ -O "$PIPX_HOME/venvs" ] && [ -O /opt/hostedtoolcache/Java_Temurin-Hotspot_jdk ]'

# Hosted-runner environment (#38).
# shellcheck disable=SC2016  # expands inside the container
check "env: ImageOS=ubuntu24, ImageVersion set" \
    quiet run_in -u runner "${IMAGE}" sh -c '[ "$ImageOS" = ubuntu24 ] && [ -n "$ImageVersion" ]'
# shellcheck disable=SC2016  # expands inside the container
check "env: tool cache at /opt/hostedtoolcache, writable by runner" \
    quiet run_in -u runner "${IMAGE}" sh -c '[ "$RUNNER_TOOL_CACHE" = /opt/hostedtoolcache ] && [ "$AGENT_TOOLSDIRECTORY" = /opt/hostedtoolcache ] && touch /opt/hostedtoolcache/.w && rm /opt/hostedtoolcache/.w'
# shellcheck disable=SC2016  # expands inside the container
check "env: ~/.local/bin is first on PATH" \
    quiet run_in -u runner "${IMAGE}" sh -c 'case "$PATH" in /home/runner/.local/bin:*) ;; *) exit 1 ;; esac'
check "health check is configured" \
    test -n "$(docker inspect -f '{{if .Config.Healthcheck}}{{.Config.Healthcheck.Test}}{{end}}' "${IMAGE}")"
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
echo "== GitHub Enterprise Server / GHE.com API addresses (fake PAT)"
# expect_api <name> <expected token URL> [docker run args...]: the token is
# requested from the right API; the request itself is not awaited.
expect_api() {
    local name="$1" url="$2" c="${PREFIX}-api"
    shift 2
    docker run -d --name "${c}" -e GITHUB_PAT="${FAKE_PAT}" "$@" "${IMAGE}" >/dev/null
    check "${name}" wait_for_log "${c}" "Requesting a registration token from ${url}" 20
    docker rm -f "${c}" >/dev/null
}
expect_api "GHES: API is <GITHUB_URL>/api/v3" \
    "https://ghes.invalid/api/v3/repos/a/b/actions/runners/registration-token" \
    -e GITHUB_URL=https://ghes.invalid -e GITHUB_REPOSITORY=a/b
expect_api "GHE.com: API is api.<name>.ghe.com" \
    "https://api.octo-corp.ghe.com/orgs/octo/actions/runners/registration-token" \
    -e GITHUB_URL=https://octo-corp.ghe.com/ -e GITHUB_ORG=octo
expect_api "GITHUB_API_URL overrides the derived address" \
    "https://api.ghes.invalid/v3/repos/a/b/actions/runners/registration-token" \
    -e GITHUB_URL=https://ghes.invalid -e GITHUB_API_URL=https://api.ghes.invalid/v3/ -e GITHUB_REPOSITORY=a/b

# ---------------------------------------------------------------------------
echo "== GitHub App auth (throwaway key, unknown app ID: GitHub answers 404)"
keydir="$(mktemp -d)"
openssl genrsa -out "${keydir}/app.pem" 2048 2>/dev/null
chmod 644 "${keydir}/app.pem"   # the container's root must read it whatever the host uid
for lookup in auto 1; do
    c="${PREFIX}-app-${lookup}"
    install_id=()   # expanded as ${a[@]+...}: bash 3.2 (macOS) treats an empty array as unset
    [[ "${lookup}" != auto ]] && install_id=(-e GITHUB_APP_INSTALLATION_ID="${lookup}")
    docker run -d --name "${c}" -v "${keydir}/app.pem:/run/secrets/app.pem:ro" \
        -e GITHUB_APP_ID=1 -e GITHUB_APP_PRIVATE_KEY_FILE=/run/secrets/app.pem ${install_id[@]+"${install_id[@]}"} \
        -e GITHUB_REPOSITORY=octocat/hello-world "${IMAGE}" >/dev/null
    if ! wait_for_log "${c}" "Waiting 60s before exiting" 60; then
        fail "app (installation ${lookup}): 404 is reported and the restart loop is slowed"
        continue
    fi
    pass "app (installation ${lookup}): 404 is reported and the restart loop is slowed"
    logs="$(docker logs "${c}" 2>&1)"
    if [[ "${lookup}" == auto ]]; then
        check "app: installation is looked up when not given" grep -q "refused the app installation lookup request: HTTP 404 - Integration not found" <<<"${logs}"
    else
        check "app: given installation ID is used directly" grep -q "refused the installation-token request: HTTP 404 - Integration not found" <<<"${logs}"
    fi
    check "app (installation ${lookup}): app-specific hint is shown" grep -q "no GitHub App has the ID '1'" <<<"${logs}"
    check "app (installation ${lookup}): sudo warning names the app key" grep -q "can therefore read the GitHub App's private key" <<<"${logs}"
    check "app (installation ${lookup}): private key not in the logs" lacks "PRIVATE KEY" "${logs}"
    check "app (installation ${lookup}): JWT not in the logs" lacks "eyJhbGciOi" "${logs}"
    docker rm -f "${c}" >/dev/null
done
rm -rf "${keydir}"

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
check "without RUNNER_LABELS the runner is labelled ubuntu-24.04" \
    grep -q -- "--labels ubuntu-24.04\( \|$\)" <<<"${logs}"
check "absolute RUNNER_WORKDIR is created and owned by runner" \
    test "$(docker exec "${c}" stat -c %U /runner-work)" = "runner"
docker stop -t 20 "${c}" >/dev/null
logs="$(docker logs "${c}" 2>&1)"
check "idle SIGTERM stops run.sh" grep -q "stub run.sh\] got INT" <<<"${logs}"
check "idle SIGTERM deregisters" grep -q "stub config.sh\] uid=[0-9]* args: remove" <<<"${logs}"
check "idle SIGTERM exits 143" test "$(exit_code "${c}")" = 143
check "no unexpected errors during start and idle stop" lacks "unexpected failure" "${logs}"

c="${PREFIX}-busy"
start_stub "${c}" -e FAKE_JOB=6
wait_for_log "${c}" "stub run.sh" 20 >/dev/null
sleep 1
docker stop -t 30 "${c}" >/dev/null
logs="$(docker logs "${c}" 2>&1)"
check "SIGTERM during a job lets the job finish first" \
    before "job done" "args: remove" "${logs}"
check "SIGTERM during a job exits 143" test "$(exit_code "${c}")" = 143
check "no unexpected errors during a stop mid-job" lacks "unexpected failure" "${logs}"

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
# Jobs can write to ~/.local/bin, which is first on the jobs' PATH. The root
# entrypoint must never run anything from there.
c="${PREFIX}-path"
plant="$(mktemp -d)"
for cmd in curl jq openssl id getent chown chmod mkdir rm setpriv env stat sed grep cat; do
    # shellcheck disable=SC2016  # expands when the planted script runs
    printf '#!/bin/sh\n/usr/bin/touch "/tmp/planted-$(/usr/bin/id -u)"\nexec /usr/bin/%s "$@"\n' "${cmd}" > "${plant}/${cmd}"
    chmod 755 "${plant}/${cmd}"
done
start_stub "${c}" -v "${plant}:/home/runner/.local/bin:ro"
wait_for_log "${c}" "stub run.sh" 20 >/dev/null
check "root never runs commands from the runner's ~/.local/bin" \
    docker exec "${c}" sh -c '[ ! -e /tmp/planted-0 ]'
docker rm -f "${c}" >/dev/null
rm -rf "${plant}"

c="${PREFIX}-ghes"
start_stub "${c}" -e GITHUB_URL=https://ghes.example.com -e RUNNER_LABELS=gpu,large
wait_for_log "${c}" "stub run.sh" 20 >/dev/null
logs="$(docker logs "${c}" 2>&1)"
check "GITHUB_URL: config.sh registers at <GITHUB_URL>/<owner>/<repo>" \
    grep -q -- "args: --url https://ghes.example.com/a/b " <<<"${logs}"
check "RUNNER_LABELS is added after ubuntu-24.04" \
    grep -q -- "--labels ubuntu-24.04,gpu,large\( \|$\)" <<<"${logs}"
docker rm -f "${c}" >/dev/null

c="${PREFIX}-persist"
start_stub "${c}" -e RUNNER_EPHEMERAL=0 -e RUNNER_DISABLE_UPDATE=1 -e RUNNER_LABELS=gpu,Ubuntu-24.04
wait_for_log "${c}" "stub run.sh" 20 >/dev/null
logs="$(docker logs "${c}" 2>&1)"
check "RUNNER_EPHEMERAL=0 registers without --ephemeral" bash -c '! grep -q -- "--ephemeral" <<<"$1"' _ "$(grep 'args: --url' <<<"${logs}")"
check "RUNNER_DISABLE_UPDATE=1 passes --disableupdate" grep -q -- "--disableupdate" <<<"${logs}"
check "ubuntu-24.04 in RUNNER_LABELS (any case) is not added twice" \
    grep -q -- "--labels gpu,Ubuntu-24.04\( \|$\)" <<<"${logs}"
docker rm -f "${c}" >/dev/null

# ---------------------------------------------------------------------------
echo "== Docker socket mode (stub runner, host Docker daemon)"
if [[ ! -S /var/run/docker.sock ]]; then
    echo "  skip /var/run/docker.sock not available"
else
    docker pull -q busybox:stable >/dev/null
    sock=(-v /var/run/docker.sock:/var/run/docker.sock -e DOCKER_MODE=socket)

    c="${PREFIX}-sock"
    start_stub "${c}" "${sock[@]}"
    wait_for_log "${c}" "stub run.sh" 30 >/dev/null
    check "socket mode: daemon detected at start" grep -q "using the host's Docker daemon" <<<"$(docker logs "${c}" 2>&1)"
    check "socket mode: runner user can use Docker (socket GID $(stat -c %g /var/run/docker.sock))" \
        quiet docker exec -u runner "${c}" docker info --format '{{.ServerVersion}}'
    docker rm -f "${c}" >/dev/null

    # A container that exists before the job must survive the cleanup.
    docker create --name "${PREFIX}-keep" busybox:stable true >/dev/null
    c="${PREFIX}-prune"
    start_stub "${c}" "${sock[@]}" -e DOCKER_PRUNE_AFTER_JOB=1 -e FAKE_JOB=1 \
        -e FAKE_JOB_SCRIPT="docker network create ${PREFIX}-net >/dev/null && docker volume create ${PREFIX}-vol >/dev/null && docker run -d --name ${PREFIX}-jobctr --network ${PREFIX}-net -v ${PREFIX}-vol:/data busybox:stable sleep 300 >/dev/null"
    wait_for_log "${c}" "job done" 60 >/dev/null
    logs="$(docker logs "${c}" 2>&1)"
    check "prune: hook reports what it removed" grep -q "Removed 1 containers, 1 networks, 1 volumes" <<<"${logs}"
    check "prune: job's container removed" bash -c "! docker inspect '${PREFIX}-jobctr' >/dev/null 2>&1"
    check "prune: job's network removed" bash -c "! docker network inspect '${PREFIX}-net' >/dev/null 2>&1"
    check "prune: job's volume removed" bash -c "! docker volume inspect '${PREFIX}-vol' >/dev/null 2>&1"
    check "prune: container from before the job is kept" quiet docker inspect "${PREFIX}-keep"
    check "socket mode: no unexpected errors" lacks "unexpected failure" "${logs}"
fi

# ---------------------------------------------------------------------------
echo "== Docker-in-Docker mode (stub runner, docker:dind sidecar)"
if [[ ! -S /var/run/docker.sock ]]; then
    echo "  skip /var/run/docker.sock not available"
else
    net="${PREFIX}-dindnet"
    docker network create "${net}" >/dev/null
    # Same volumes as docker-compose.dind.yml: TLS certificates and a work
    # directory at the same path in the runner and the sidecar.
    docker run -d --privileged --name "${PREFIX}-dind" --network "${net}" --network-alias docker \
        -e DOCKER_TLS_CERTDIR=/certs -v "${PREFIX}-certs:/certs" -v "${PREFIX}-work:/runner-work" \
        docker:dind >/dev/null
    # The job writes a file in the work directory and reads it back through a
    # bind mount in a container on the sidecar: proves the same-path setup.
    c="${PREFIX}-dindrun"
    start_stub "${c}" --network "${net}" -e DOCKER_MODE=dind -e DOCKER_HOST=tcp://docker:2376 \
        -v "${PREFIX}-certs:/certs:ro" -v "${PREFIX}-work:/runner-work" -e RUNNER_WORKDIR=/runner-work \
        -e DOCKER_PRUNE_AFTER_JOB=1 -e FAKE_JOB=1 \
        -e FAKE_JOB_SCRIPT="echo same-path-ok > /runner-work/probe && docker run --rm -v /runner-work:/w busybox:stable cat /w/probe && docker run -d --name dind-jobctr busybox:stable sleep 300 >/dev/null && echo \"certkey: \$(stat -c '%U %a' \"\${DOCKER_CERT_PATH}/key.pem\")\""
    wait_for_log "${c}" "job done" 120 >/dev/null
    logs="$(docker logs "${c}" 2>&1)"
    check "dind: daemon found over TLS" grep -q "waiting up to 60s for the Docker daemon at tcp://docker:2376 (with TLS)" <<<"${logs}"
    check "dind: runner reports the sidecar's daemon" grep -q "using the Docker daemon .* at tcp://docker:2376" <<<"${logs}"
    check "dind: bind mounts from the work directory reach job containers" grep -q "^same-path-ok" <<<"${logs}"
    check "dind: prune removes the job's container" grep -q "Removed 1 containers" <<<"${logs}"
    check "dind: job containers run on the sidecar, not the host" bash -c "! docker inspect dind-jobctr >/dev/null 2>&1"
    check "dind: client key copied for the runner user only (mode 600)" grep -q "^certkey: runner 600" <<<"${logs}"
    check "dind: no unexpected errors" lacks "unexpected failure" "${logs}"
fi

docker rmi -f "${STUB_IMAGE}" >/dev/null 2>&1

# ---------------------------------------------------------------------------
echo
echo "${passed} passed, ${failed} failed"
[[ ${failed} -eq 0 ]]
