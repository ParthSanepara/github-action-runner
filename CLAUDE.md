# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this repo is

A Docker image that runs as a **self-hosted GitHub Actions runner** on Linux. Not a GitHub Action — the container *is* the runner. Image is built from `actions/runner` releases on top of Ubuntu 24.04, registers itself on start, and is **ephemeral**: the runner exits after one job, the container restarts, and re-registers.

## Architecture

Three files form a startup contract — most changes touch more than one:

- `Dockerfile` — Ubuntu 24.04 LTS + base tooling from the Ubuntu archive (git, curl, jq, sudo, tini, python3/pip/venv, build-essential, openssl, xz, gnupg) + Docker CLI with compose/buildx plugins and `gh` from the vendors' stable `noble` apt channels (signing-key fingerprints checked at build) + the `actions/runner` tarball pinned via `RUNNER_VERSION` (build arg). `libicu74` is installed explicitly (installdependencies.sh adds the rest); if you bump the base image, recheck that ICU package name. `tini -s` is PID 1 and runs the root-owned `/usr/local/bin/entrypoint.sh`. There is no Docker *daemon*: `DOCKER_MODE=socket` uses the host's through a mounted socket, and the entrypoint gives `runner` the socket's GID at start (it differs per host); `DOCKER_MODE=dind` uses a privileged `docker:dind` sidecar at `DOCKER_HOST` (`docker-compose.dind.yml` override: shared `/certs` and `/runner-work` volumes; the entrypoint waits for the daemon and copies the client certs to `~runner/.docker/certs`). `HEALTHCHECK` = `Runner.Listener` is running. One image, no variants (the slim variant was removed in #38; don't re-add variants). CI builds and tests it on amd64 (`build-and-test (amd64)` is a required check); releases push `X.Y.Z`/`ubuntu-24.04` (+ `latest`, a deprecated alias).
- `images/` — the golden image's install scripts (#38), adapted from actions/runner-images (MIT): `toolset.json` (upstream keys copied unchanged from `toolset-2404.json` at `_source.tag`, plus our `pins`: version + SHA-256/fingerprint for anything upstream resolves as "latest"), `scripts/helpers/install.sh`, `scripts/build/*.sh`. The Dockerfile runs them in layer groups (one `RUN --mount=type=bind,source=images,...` per group: G1 = apt packages, git/git-lfs/zstd/yq, locales; G2 = g++/gfortran 12–14, Clang 16–18, CMake, Ninja); nothing in `images/` is copied into the image. Rules in `images/README.md`: pinned + checksummed downloads only, no `curl | bash`, no systemd, a smoke test per tool.
- `docker-job-hook.sh` — job hook for `DOCKER_PRUNE_AFTER_JOB=1` (socket or dind), called through the symlinks `docker-job-started.sh` / `docker-job-completed.sh` (the runner passes no arguments). Snapshots containers/networks/volumes at job start and removes only what was created during the job; unsafe with several runners on one Docker daemon (documented).
- `entrypoint.sh` — runs as **root**: validates env, sets up sudo per `RUNNER_SUDO`, exchanges the PAT (`GITHUB_PAT` or `GITHUB_PAT_FILE`) or a GitHub App installation token (`GITHUB_APP_ID` + `GITHUB_APP_PRIVATE_KEY_FILE`: RS256 JWT signed with `openssl`, then `/app/installations/<id>/access_tokens`, minted anew for each registration/removal token) for a **registration token** (retries 5xx/429/network errors; on 4xx it waits 60s before exiting to slow the restart loop), then runs `config.sh --ephemeral --replace --unattended` and `run.sh` as `runner` via `as_runner` (setpriv + secrets stripped from env). On SIGTERM/SIGINT: if a job runs (`Runner.Worker`) it lets it finish, otherwise sends INT to run.sh's process group; then mints a **remove token** and calls `config.sh remove`. `--ephemeral` makes `run.sh` exit after one job; `restart: always` in compose causes re-registration.
- `docker-compose.yml` — runtime wiring. Interpolates variables from `.env` (every variable must be listed under `environment:`), uses `restart: always` to make the ephemeral loop work and `stop_grace_period` to let a running job finish.

The PAT is used to mint the registration and removal tokens. It is never written to disk by the image, and never reaches the `runner` user's environment or a process command line. With `RUNNER_SUDO=1` (default) jobs can still become root and read it from `/proc/1/environ`; only `RUNNER_SUDO=0` keeps it out of reach of jobs.

## Common commands

```bash
# First-time setup
cp .env.example .env  # then fill in GITHUB_PAT and GITHUB_REPOSITORY or GITHUB_ORG

# Build + run
docker compose up -d --build
docker compose logs -f runner

# Scale to N parallel runners (each registers with its own container hostname)
docker compose up -d --scale runner=4

# Rebuild after Dockerfile/entrypoint changes
docker compose build --no-cache && docker compose up -d

# Lint + smoke tests (what CI runs; no GitHub credentials needed)
shellcheck -x entrypoint.sh docker-job-hook.sh tests/smoke.sh tests/stub/*.sh images/scripts/*/*.sh
docker build -t github-action-runner:ci . && tests/smoke.sh github-action-runner:ci

# Quick build sanity check without compose
docker build --build-arg RUNNER_VERSION=2.334.0 -t github-action-runner .
```

## Branches

Gitflow-style: feature branches → PR into `develop` → when stable, PR `develop` into `main` → release by pushing a `vX.Y.Z` tag on `main` (or dispatching the Release workflow on `main`; it refuses tags not on `main` and other branches) → the workflow opens a `main` → `develop` back-merge PR (merge commit, not squash). Hotfixes: `hotfix/*` from `main`, PR into `main`, release, back-merge. `edge.yml` publishes `ghcr.io/…:ubuntu-24.04-edge` (+ `:edge`, deprecated alias) and `:sha-<short>` after CI passes on a push to `develop`; never `:latest`. Never commit to `main` directly.

## Gotchas

- **GitHub server**: `GITHUB_URL` (default `https://github.com`) sets the `config.sh --url` base; the API base is derived (`api.github.com`, `api.<name>.ghe.com`, else `<GITHUB_URL>/api/v3` for GHES) unless `GITHUB_API_URL` is set. Never hard-code `github.com` / `api.github.com` in the entrypoint; use `github_url` / `api_base`.
- **Repo XOR org**: setting both `GITHUB_REPOSITORY` and `GITHUB_ORG` is a fatal error in `entrypoint.sh` — they hit different API endpoints. Don't "helpfully" support both at once.
- **Ephemeral + restart**: `--ephemeral` is what makes the runner safe (clean workspace per job). Removing `restart: always` from compose without removing `--ephemeral` will leave you with a one-shot container that disappears after the first job.
- **Runner version**: pinned by `RUNNER_VERSION` build arg. GitHub auto-updates self-hosted runners at runtime; the pinned version is just the starting point. `.github/workflows/runner-bump.yml` checks weekly (Mondays) and opens a bump PR when there is a new release (it seds the two `ARG` lines (`RUNNER_VERSION`, `RUNNER_SHA256_AMD64`); keep their `ARG NAME=value` form). When reviewing a bump, check the `actions/runner` release notes for new system deps.
- **LTS / stable only**: every component stays on an LTS or stable channel. Base image `ubuntu:24.04` (LTS; never interim releases like 24.10 — Dependabot only updates its digest), packages from the Ubuntu 24.04 archive or a vendor's *stable* apt channel for `noble` (Docker CE, GitHub CLI), never edge/test/nightly channels. Moving to the next LTS (26.04) is a deliberate, manual change: recheck package names (libicu), `installdependencies.sh`, and the vendor repos.
- **Hosted environment**: `ImageOS=ubuntu24`, `ImageVersion` (build arg `IMAGE_VERSION`, last in the Dockerfile so it busts no layer; release/edge pass it), `RUNNER_TOOL_CACHE`/`AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache` (owned by `runner`; the runner reads `RUNNER_TOOL_CACHE` first; keep this exact path, setup-ruby's prebuilt Rubies embed it), `~/.local/bin` first on `PATH`. Jobs inherit the entrypoint's environment through `as_runner`, so `ENV` is enough; jobs don't read `/etc/environment`.
- **Golden image naming**: the image is the `ubuntu-24.04` golden image (#38). Workflows run on `ubuntu-24.04`, never `ubuntu-latest` (a lint step in `ci.yml` fails on it). The entrypoint always adds the runner label `ubuntu-24.04`; `RUNNER_LABELS` only adds extras. Users target it with `runs-on: [self-hosted, ubuntu-24.04]`.
- **Action majors**: actions run on Node 24, which needs actions/runner ≥ 2.327.1 — relevant for workflows running on *this* image too, so never pin `RUNNER_VERSION` below that. Releases are signed with cosign v3 (new bundle format); `cosign verify` needs v3+.
- **Pinning**: the base image is pinned by digest and every action by commit SHA with a `# vX.Y.Z` comment; Dependabot (`.github/dependabot.yml`) updates both. Pin new actions the same way.
- **Release scan policy**: the release fails on fixable CRITICAL/HIGH vulns in **OS packages** only (`apt-get upgrade` in the Dockerfile keeps these clean). Vulns in the runner's bundled Node/.NET libraries are report-only — we can't fix them except by bumping the runner.
- **Architecture**: amd64 only (arm64 dropped in #38; don't re-add it without a plan). `TARGETARCH` (set by buildx, no default) must be `amd64`; the Dockerfile maps it to the actions/runner naming `x64` and `RUNNER_SHA256_AMD64`, and fails on anything else.
- **Root entrypoint, non-root runner**: the entrypoint must stay root (it protects the PAT and manages sudo); everything the runner runs goes through `as_runner`. The runner runs as `runner` (uid 1001 — Ubuntu 24.04 already has `ubuntu` at 1000). `RUNNER_ALLOW_RUNASROOT=0` is set deliberately — `config.sh` refuses to run as root without it.
- **`set -e` + ERR trap**: the entrypoint logs `unexpected failure ... at line N` instead of dying silently. A command whose non-zero exit is expected (e.g. `getent` not finding a group) needs `|| true` or an `if`, otherwise it kills the container.
- **Root PATH**: the image's `PATH` starts with `~runner/.local/bin`, which jobs can write. The entrypoint saves it as `RUNNER_PATH`, uses a fixed root-only `PATH` itself, and passes `RUNNER_PATH` to the runner in `as_runner` (which calls `/usr/bin/setpriv` by absolute path). Never let root resolve a command through `RUNNER_PATH`; a smoke test plants fake commands there.
- **Secrets**: never put a token on a command line (`/proc/<pid>/cmdline` is world-readable) or in an exported variable; `curl` gets the `Authorization` header on stdin. New secret env vars must be added to the `env -u` list in `as_runner`.
- **Smoke tests**: `tests/smoke.sh` checks exact log messages from `entrypoint.sh`; change both together. Lifecycle tests use `tests/stub/` stand-ins for `config.sh` / `run.sh`.
- **Build context**: `.dockerignore` keeps `.env`, `*.txt` and `*.pem` (secret files) out of the build context. Don't `COPY . .`.
