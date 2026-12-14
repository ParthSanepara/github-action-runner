# github-action-runner

[![Docker Pulls](https://img.shields.io/docker/pulls/parthsanepara/github-action-runner.svg)](https://hub.docker.com/r/parthsanepara/github-action-runner)
[![Docker Image Size](https://img.shields.io/docker/image-size/parthsanepara/github-action-runner/ubuntu-24.04)](https://hub.docker.com/r/parthsanepara/github-action-runner)
[![Docker Image Version](https://img.shields.io/docker/v/parthsanepara/github-action-runner?sort=semver)](https://hub.docker.com/r/parthsanepara/github-action-runner/tags)
[![GHCR](https://img.shields.io/badge/ghcr.io-parthsanepara%2Fgithub--action--runner-blue?logo=github)](https://github.com/parthsanepara/github-action-runner/pkgs/container/github-action-runner)
[![Platforms](https://img.shields.io/badge/platform-linux%2Famd64-lightgrey)](https://hub.docker.com/r/parthsanepara/github-action-runner/tags)

A Docker image that runs as a self-hosted [GitHub Actions runner](https://docs.github.com/en/actions/hosting-your-own-runners) on Linux. Ephemeral by default — the runner picks up one job, exits, and is re-registered on container restart.

Published to:

- **Docker Hub** — [`parthsanepara/github-action-runner`](https://hub.docker.com/r/parthsanepara/github-action-runner)
- **GitHub Container Registry** — `ghcr.io/parthsanepara/github-action-runner`

Platform: `linux/amd64` only. arm64 images are no longer built (#38); tags published before this change keep their arm64 images.

## Quick start (pull from a registry)

You don't need to build anything — just pull the published image.

### 1. Get an auth token

Use one of:

- **GitHub PAT (recommended)** — classic PAT with `repo` scope (repo runner) or `admin:org` (org runner). Auto-renews on every container restart.
- **GitHub App** — an app you own, installed on the repo or org, with repository permission **Administration: read & write** (repo runner) or organization permission **Self-hosted runners: read & write** (org runner). Not tied to a person's account; each token the container uses lasts 1 hour. See [GitHub App auth](#github-app-auth).
- **Registration token** — one-shot, from your repo/org → **Settings → Actions → Runners → New runner**. Expires in ~1 hour.

### 2. Run it

**Docker Hub:**

```bash
docker run -d --restart=always \
  --name gha-runner \
  -e GITHUB_PAT=ghp_yourtokenhere \
  -e GITHUB_REPOSITORY=owner/repo \
  parthsanepara/github-action-runner:ubuntu-24.04
```

**GitHub Container Registry:**

```bash
docker run -d --restart=always \
  --name gha-runner \
  -e GITHUB_PAT=ghp_yourtokenhere \
  -e GITHUB_REPOSITORY=owner/repo \
  ghcr.io/parthsanepara/github-action-runner:ubuntu-24.04
```

For org-wide runners, replace `GITHUB_REPOSITORY` with `GITHUB_ORG=my-org`.

### 3. Verify

```bash
docker logs -f gha-runner
```

Then check **GitHub → Settings → Actions → Runners** — the runner should appear as **Idle**.

### 4. Use it in a workflow

Every runner has the label `ubuntu-24.04`: this image is the **ubuntu-24.04 golden image**. Target it together with `self-hosted`:

```yaml
jobs:
  build:
    runs-on: [self-hosted, ubuntu-24.04]
```

A bare `runs-on: ubuntu-24.04` goes to GitHub-hosted runners, not to this one. Don't use `ubuntu-latest`: it moves to a new Ubuntu release without notice.

## docker-compose example

Create `.env`:

```
GITHUB_PAT=ghp_yourtokenhere
GITHUB_REPOSITORY=owner/repo
```

Create `compose.yml`:

```yaml
services:
  runner:
    image: parthsanepara/github-action-runner:ubuntu-24.04   # or ghcr.io/parthsanepara/...
    restart: always
    env_file: .env
```

Start:

```bash
docker compose up -d
docker compose logs -f runner
```

## Pulling a specific version

```bash
docker pull parthsanepara/github-action-runner:1.0.0
docker pull ghcr.io/parthsanepara/github-action-runner:1.0.0
```

One image is published, the **ubuntu-24.04 golden image**, tagged `X.Y.Z` and `ubuntu-24.04`. It has everything in [Tools in the image](#tools-in-the-image), including the Docker CLI and build-essential.

The slim variant was removed ([#38](https://github.com/ParthSanepara/github-action-runner/issues/38)): no new `-slim` tags are published, and existing ones stay as they are.

`latest` still points to the same image as `ubuntu-24.04` but is deprecated and will stop being updated in a later release; switch to `ubuntu-24.04`.

Tags follow the **image release version**, not the underlying actions/runner version. Each [GitHub Release](https://github.com/parthsanepara/github-action-runner/releases) lists the bundled actions/runner version and the image digest; inside an image, it is in the `RUNNER_VERSION` environment variable.

**Development builds:** `ghcr.io/parthsanepara/github-action-runner:ubuntu-24.04-edge` follows `develop` (rebuilt after CI passes on each push; `:edge` is a deprecated alias), and `:sha-<short>` pins one of those builds. They are for trying changes before a release; use a version tag in production.

## Verifying images

Released images are signed with [cosign](https://github.com/sigstore/cosign) (keyless, from the Release workflow, run on `main` or on a release tag) and carry an SBOM and SLSA provenance attestation. Signatures use cosign v3's bundle format, so verify with **cosign v3 or newer**:

```bash
cosign verify ghcr.io/parthsanepara/github-action-runner:1.0.0 \
  --certificate-identity-regexp '^https://github.com/ParthSanepara/github-action-runner/\.github/workflows/release\.yml@refs/(heads/main|tags/v[0-9].*)$' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# :ubuntu-24.04-edge images are signed by the Edge workflow on develop
cosign verify ghcr.io/parthsanepara/github-action-runner:ubuntu-24.04-edge \
  --certificate-identity https://github.com/ParthSanepara/github-action-runner/.github/workflows/edge.yml@refs/heads/develop \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com

# SBOM (SPDX) of the amd64 image
docker buildx imagetools inspect ghcr.io/parthsanepara/github-action-runner:1.0.0 \
  --format '{{ json (index .SBOM "linux/amd64").SPDX }}'
```

## Pulling from GHCR (private repos)

The image is public, no auth needed. If you fork and publish a private version, you'd authenticate first:

```bash
echo $CR_PAT | docker login ghcr.io -u <your-github-user> --password-stdin
```

Where `CR_PAT` is a GitHub PAT with `read:packages` scope.

## Configuration

All settings are environment variables.

| Variable | Required | Default | Notes |
|----------|----------|---------|-------|
| `GITHUB_PAT` | one of | — | PAT — auto-renews registration token each restart. |
| `GITHUB_PAT_FILE` | one of | — | Path to a file holding the PAT (Docker secret). Make it readable by root only. |
| `GITHUB_APP_ID` | one of | — | GitHub App ID (or Client ID). Needs `GITHUB_APP_PRIVATE_KEY_FILE`. See [GitHub App auth](#github-app-auth). |
| `GITHUB_APP_PRIVATE_KEY_FILE` | with app | — | Path to the app's private key (`.pem`). Make it readable by root only. |
| `GITHUB_APP_INSTALLATION_ID` | no | looked up | The app's installation ID on the repo/org. Looked up from `GITHUB_REPOSITORY` / `GITHUB_ORG` when not set. |
| `RUNNER_TOKEN` | one of | — | One-shot registration token from GitHub UI. |
| `GITHUB_REPOSITORY` | one of | — | `owner/repo` for a repo-scoped runner. |
| `GITHUB_ORG` | one of | — | Org slug for an org-scoped runner. |
| `GITHUB_URL` | no | `https://github.com` | Server base URL for [GitHub Enterprise Server or GHE.com](#github-enterprise-server-and-ghecom). |
| `GITHUB_API_URL` | no | worked out | API base. Default: `https://api.github.com`, `https://api.<name>.ghe.com` for GHE.com, `<GITHUB_URL>/api/v3` for GHES. |
| `RUNNER_NAME` | no | container hostname | Display name in GitHub Runners UI. |
| `RUNNER_LABELS` | no | — | Comma-separated extra labels, e.g. `gpu,large`. The runner always has `ubuntu-24.04` (and GitHub adds `self-hosted`, `Linux`, `X64`). |
| `RUNNER_GROUP` | no | — | Org runner group (org scope only). |
| `RUNNER_WORKDIR` | no | `_work` | Job checkout directory inside the container. Absolute paths are created for you. |
| `RUNNER_SUDO` | no | `1` | `1`: jobs get passwordless sudo. `0`: no sudo, and jobs cannot read the PAT or app key (see [Security](#security)). |
| `RUNNER_EPHEMERAL` | no | `1` | `1`: one job per registration, clean state every job. `0`: persistent runner that keeps its work directory and tool caches (uv, Node, npm) between jobs. |
| `RUNNER_DISABLE_UPDATE` | no | `0` | `1`: pass `--disableupdate`, so the runner never downloads a newer version at runtime. GitHub refuses jobs once the bundled version is too old; keep the image current. |
| `DOCKER_MODE` | no | `none` | `socket`: jobs use the host's Docker daemon through a mounted `/var/run/docker.sock`. `dind`: jobs use a `docker:dind` sidecar at `DOCKER_HOST` (see [Docker in workflows](#docker-in-workflows)). |
| `DOCKER_HOST` | dind | — | The sidecar's address, `tcp://host:port` (e.g. `tcp://docker:2376`). |
| `DOCKER_CERT_PATH` | no | `/certs/client` | dind: the sidecar's client TLS certificates (a shared volume). If the directory does not exist, the connection is made without TLS. |
| `DOCKER_WAIT_TIMEOUT` | no | `60` | dind: seconds to wait for the sidecar's daemon at start. |
| `DOCKER_PRUNE_AFTER_JOB` | no | `0` | `1` (socket or dind mode): after each job, remove the containers, networks and volumes it created, and dangling images. Socket mode: one runner per Docker host only. dind: one runner per sidecar. |

### Tools in the image

The image is being built up to match GitHub's hosted `ubuntu-24.04` image ([#38](https://github.com/ParthSanepara/github-action-runner/issues/38)). So far it has:

- **Base:** `python3` (+ `pip`, `venv`), `build-essential` (gcc, make), `openssl`, `gnupg`, `sudo`, from Ubuntu 24.04 LTS. Docker CLI with the `compose` and `buildx` plugins, and GitHub CLI (`gh`), from the vendors' stable channels.
- **From the hosted image ([images/](./images/README.md), group G1):**
  - all of its apt packages, e.g. `wget`, `rsync`, `ssh`, `aria2`, `pigz`, `lz4`, `p7zip`, `sqlite3`, `shellcheck`, `parallel`, `xvfb`, `autoconf`/`automake`/`libtool`/`pkg-config`, `libssl-dev`, `python` (= python3)
  - Git from the git-core PPA, `git-ftp`, Git LFS, zstd and yq at the hosted versions
- **Compilers (group G2):** g++ and gfortran 12, 13 and 14; Clang/LLVM 16, 17 and 18 with lld, clang-format and clang-tidy (`clang` = 18, plus `lldb-18`); CMake 3.31 and Ninja, as on the hosted image
  - `LANG=C.UTF-8` plus `en_US.UTF-8`; apt assumes `-y`; `safe.directory=*`; github.com's SSH host keys
- **Environment as on hosted runners:** `ImageOS=ubuntu24`, `ImageVersion` (the image's release version), the tool cache at `/opt/hostedtoolcache` (`RUNNER_TOOL_CACHE`, `AGENT_TOOLSDIRECTORY`; owned by `runner`, so `setup-*` actions can add versions; `ruby/setup-ruby`'s prebuilt Rubies only work at that path), and `~/.local/bin` first on `PATH`.

### GitHub App auth

A GitHub App replaces the long-lived PAT tied to one person's account. The container signs a JWT with the app's private key, exchanges it for an installation token (valid 1 hour, limited to runner administration and, for a repo runner, to that one repository), and mints the registration and removal tokens with it.

1. **Settings → Developer settings → GitHub Apps → New GitHub App** (under the org for org runners). No webhook or callback URL is needed.
2. Permissions: repository **Administration: Read and write** (repo runner) or organization **Self-hosted runners: Read and write** (org runner).
3. Generate a private key (`.pem`) and note the **App ID**.
4. **Install App** on the repository or organization.

```yaml
services:
  runner:
    image: ghcr.io/parthsanepara/github-action-runner:ubuntu-24.04
    restart: always
    environment:
      GITHUB_APP_ID: "123456"
      GITHUB_APP_PRIVATE_KEY_FILE: /run/secrets/gh_app_key
      GITHUB_ORG: my-org
    secrets: [gh_app_key]
secrets:
  gh_app_key:
    file: ./gh_app_key.pem   # sudo chown root:root gh_app_key.pem && sudo chmod 600 gh_app_key.pem
```

### GitHub Enterprise Server and GHE.com

Set `GITHUB_URL` to the server's base URL; everything else stays the same (PAT, GitHub App or `RUNNER_TOKEN`, repo or org scope):

| Server | `GITHUB_URL` | API used |
|--------|--------------|----------|
| github.com | *(unset)* | `https://api.github.com` |
| GHE.com (data residency) | `https://my-company.ghe.com` | `https://api.my-company.ghe.com` |
| GitHub Enterprise Server | `https://ghes.example.com` | `https://ghes.example.com/api/v3` |

Set `GITHUB_API_URL` only if the API is elsewhere. On GHES, the actions/runner version in the image (see the GitHub Release, or `RUNNER_VERSION` in the image) must be one your GHES version supports; check your GHES release notes and use an older image tag if needed.

## Security

The container starts as root under [tini](https://github.com/krallin/tini), mints a registration token with the PAT or GitHub App, and then runs the runner and every job as the unprivileged `runner` user with `GITHUB_PAT`, `GITHUB_PAT_FILE`, `GITHUB_APP_PRIVATE_KEY_FILE` and `RUNNER_TOKEN` removed from its environment. Credentials are passed to `curl` on stdin, never on a command line.

- **`RUNNER_SUDO=1` (default):** jobs can `sudo`, which makes them root in the container, and root can read the PAT (for example from `/proc/1/environ`). Use this only where you trust every workflow that can run on the runner.
- **`RUNNER_SUDO=0`:** jobs cannot read the PAT. Recommended for public repositories, where pull requests from forks can run code on your runner.
- With `GITHUB_PAT_FILE` or `GITHUB_APP_PRIVATE_KEY_FILE`, keep the file on the host owned by root with mode `600`; the container warns at start if the `runner` user can read it. With `RUNNER_SUDO=1`, jobs can still read it as root.
- A GitHub App limits what a leaked credential exposes: the private key can only act as the app (runner administration on the repos or org it is installed on), and the installation tokens the container mints expire after an hour.
- A one-shot `RUNNER_TOKEN` stays in the entrypoint's memory for deregistration; it expires after about an hour.

## Docker in workflows

The image has the Docker CLI but no daemon. Jobs can use either:

- **`DOCKER_MODE=socket`:** the **host's** Docker daemon through its socket (Docker-outside-of-Docker). Simple and fast; jobs share the host's images and containers.
- **`DOCKER_MODE=dind`:** a daemon of their own in a privileged `docker:dind` sidecar. Jobs cannot see the host's containers or `docker inspect` the runner, and cleanup after each job is safe with several runners on one host (one sidecar each). See [Docker-in-Docker](#docker-in-docker-dind).

In both modes `docker build`, `docker compose up`, `docker/build-push-action` and multi-arch builds with `docker/setup-qemu-action` work.

### Host socket

```yaml
services:
  runner:
    image: ghcr.io/parthsanepara/github-action-runner:ubuntu-24.04
    restart: always
    stop_grace_period: 2m
    network_mode: host                 # jobs reach `docker compose` stacks on 127.0.0.1
    environment:
      GITHUB_REPOSITORY: owner/repo
      GITHUB_PAT_FILE: /run/secrets/gh_pat
      RUNNER_LABELS: docker
      RUNNER_WORKDIR: /runner-work     # same path on the host, see below
      DOCKER_MODE: socket
      DOCKER_PRUNE_AFTER_JOB: "1"      # one runner per host
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - /runner-work:/runner-work
    secrets: [gh_pat]
secrets:
  gh_pat:
    file: ./gh_pat.txt                 # sudo chown root:root gh_pat.txt && sudo chmod 600 gh_pat.txt
```

- **Tool cache in container jobs.** A job with `container:` gets the runner's tool cache mounted at `/__t`. In socket and dind mode the daemon resolves that mount on its own side, where `/opt/hostedtoolcache` is empty, so `setup-*` actions inside such a job download what they need. Jobs that run directly on the runner use the image's tool cache as usual.
- **Same-path work directory.** The host's daemon resolves bind mounts (`docker run -v ./config:/config`, relative paths in `docker compose`) on the **host**. Mount the work directory at the same path on both sides (`-v /runner-work:/runner-work` with `RUNNER_WORKDIR=/runner-work`); otherwise containers silently get empty directories.
- **Host networking.** Containers a job starts run next to the runner, not inside it. With `network_mode: host`, ports they publish are reachable from the job on `127.0.0.1`.
- **Socket permissions.** The socket's group ID differs between hosts; the entrypoint reads it at start and adds the `runner` user to a matching group.
- **Cleanup.** With `DOCKER_PRUNE_AFTER_JOB=1`, the containers, networks and volumes a job created are removed after it, and dangling images are pruned. What existed before the job is left alone. With several runners on one host, one runner's cleanup can remove what another runner's job just created, so use it with one runner per Docker host.
- **Security.** Access to the Docker socket is root on the host. A job can start a privileged container, mount the host filesystem, or `docker inspect` the runner container and read its environment, including `GITHUB_PAT`. `RUNNER_SUDO=0` does not help here. Use socket mode only for workflows you trust, never for public repositories that run fork PRs.

### Docker-in-Docker (dind)

[`docker-compose.dind.yml`](./docker-compose.dind.yml) adds a `docker:dind` sidecar to the runner:

```bash
docker compose -f docker-compose.yml -f docker-compose.dind.yml up -d
```

- **TLS.** The sidecar creates TLS certificates in a shared volume (`DOCKER_TLS_CERTDIR=/certs`). The entrypoint waits for them and for the daemon (`DOCKER_WAIT_TIMEOUT`), copies the client key so that only the `runner` user can read it, and sets `DOCKER_HOST`, `DOCKER_TLS_VERIFY` and `DOCKER_CERT_PATH` for jobs.
- **Same-path work directory.** The sidecar resolves bind mounts, so the work directory is a volume mounted at `/runner-work` in both containers (`RUNNER_WORKDIR=/runner-work`, set by the override).
- **Networking.** Containers a job starts run inside the sidecar. Ports they publish are reachable from the job at `docker:<port>`, not `127.0.0.1`.
- **Cleanup.** The override turns on `DOCKER_PRUNE_AFTER_JOB`. The daemon belongs to one runner, so this is safe. Images stay cached in the `dind-data` volume.
- **Several runners.** `--scale runner=N` would share one sidecar. For a daemon per runner, start one compose project per runner: `docker compose -p runner-1 -f docker-compose.yml -f docker-compose.dind.yml up -d`, then `-p runner-2`, and so on.
- **Security.** The sidecar is privileged, and a job that controls its daemon can start privileged containers in it, which can get root on the host. dind keeps jobs away from the host's daemon and from the runner container's environment (and so from `GITHUB_PAT` via `docker inspect`), but it is **not a security boundary**: trusted workflows only.

## Shutdown

On `docker stop` / `docker compose down`:

- **Idle runner:** stops at once and deregisters from GitHub (with a PAT, a fresh removal token is requested, so this works however long the runner was idle).
- **Job in progress:** the job is allowed to finish, then the runner deregisters. Docker kills the container after its stop timeout: the compose file sets `stop_grace_period: 2m`; with `docker run`, pass `--stop-timeout <seconds>`.

## Scaling

Run N parallel runners with compose:

```bash
docker compose up -d --scale runner=4
```

Each container registers with its own unique name (defaults to container hostname).

Or with plain `docker run`, give each container a unique `--name`:

```bash
for i in 1 2 3 4; do
  docker run -d --restart=always \
    --name gha-runner-$i \
    -e GITHUB_PAT=$GITHUB_PAT \
    -e GITHUB_REPOSITORY=owner/repo \
    parthsanepara/github-action-runner:ubuntu-24.04
done
```

## Building locally

Only needed if you're modifying the image.

```bash
docker build -t github-action-runner .
```

On an arm64 machine (e.g. Apple silicon), build the amd64 image explicitly:

```bash
docker buildx build --platform linux/amd64 -t github-action-runner .
```

See [DEPLOYMENT.md](./DEPLOYMENT.md) for the full local-dev workflow and [`.env.example`](./.env.example) for every supported setting.

## Releasing

Releases are cut from `main` only. Merge `develop` into `main` with a PR, then either:

- **push a tag** on `main`: `git checkout main && git pull && git tag v1.2.0 && git push origin v1.2.0`. The version comes from the tag; both registries, `linux/amd64`; `:ubuntu-24.04` (+ the deprecated `:latest`) moves only for a final release, never for a pre-release (`v1.2.0-rc1`). A tag on a commit that is not on `main` fails the run; or
- go to **Actions → Release → Run workflow**, choose `main` and supply a semver version (this also lets you pick registries and whether `:ubuntu-24.04` moves).

The workflow:

1. scans the image with Trivy, and fails on fixable CRITICAL/HIGH vulnerabilities in OS packages (vulnerabilities in libraries bundled with actions/runner are reported in the run summary; only a runner bump fixes them),
2. builds and pushes the `linux/amd64` image (`X.Y.Z`/`ubuntu-24.04`) to both registries with SBOM and provenance attestations,
3. signs the images with cosign,
4. syncs this README to Docker Hub,
5. creates the GitHub Release (and the `v<version>` tag, when run by hand),
6. for a final release that moves `:ubuntu-24.04`, fast-forwards the **`ubuntu-24.04` branch** to the release commit (created on the first one). That branch always holds the newest stable release of this flavour (the Ubuntu 24.04 golden image), so `git checkout ubuntu-24.04` gives you exactly what `:ubuntu-24.04` was built from,
7. opens a PR that merges `main` back into `develop`, so release-time changes and hotfixes are not lost. Merge it with a merge commit.

Run by hand, it refuses any branch other than `main`, except with **dry run** checked: that builds and scans on any branch and publishes nothing.

### Keeping dependencies current

- **actions/runner:** the *Runner bump* workflow checks weekly (Mondays) for a new release and opens a PR against `develop` that updates `RUNNER_VERSION` and both checksums (cross-checked against the release notes).
- **Base image and actions:** Dependabot opens weekly PRs against `develop` for the pinned `ubuntu:24.04` digest and the SHA-pinned actions (grouped into one PR).

## Contributing

Contributions are welcome! A few ground rules:

**Branches**

| Branch | Purpose |
|--------|---------|
| `main` | Released code only. Every release is cut from `main`. |
| `develop` | Integration branch. All feature and fix PRs target `develop`. |
| `fix/…`, `feat/…`, `docs/…` | Your work, branched from `develop`. |
| `hotfix/…` | Urgent fix for a release, branched from `main`. |

When `develop` is stable, it is merged into `main` with a PR, and a release is cut from `main` (see [Releasing](#releasing)).

**Hotfixes:** branch `hotfix/…` from `main`, open the PR against `main`, release from `main` (e.g. `v1.2.1`), then merge the back-merge PR the Release workflow opens, so the fix reaches `develop`.

1. **Open an issue first** for anything non-trivial (new feature, behavior change, base-image bump) — saves rework if the approach needs discussion.
2. **Branch from `develop` and open the PR against `develop`.** Keep diffs focused; refactors belong in their own PR. CI (lint, amd64 build, smoke tests) must pass.
3. **Local sanity check** before pushing — the same checks CI runs:
   ```bash
   shellcheck -x entrypoint.sh docker-job-hook.sh tests/smoke.sh tests/stub/*.sh images/scripts/*/*.sh   # v0.12.0 in CI
   docker build -t github-action-runner:ci .
   tests/smoke.sh github-action-runner:ci
   ```
4. **Update docs** when changing user-visible behavior — `README.md`, `DEPLOYMENT.md`, and `.env.example` should stay in sync.
5. **Bumping the actions/runner version?** Update `RUNNER_VERSION` *and* `RUNNER_SHA256_AMD64` in `Dockerfile`. See [Updating the runner version](./DEPLOYMENT.md#updating-the-runner-version) for a one-liner that prints the checksum.

For bug reports, please include: image tag, `docker version`, host OS, and the full `docker logs` output (redact tokens).
