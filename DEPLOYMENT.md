# Deployment Guide

Get a self-hosted GitHub Actions runner up in ~5 minutes.

## Prerequisites

- Docker + Docker Compose installed (`docker --version`, `docker compose version`)
- A GitHub repo or org where you can add a self-hosted runner
- One of:
  - A **Personal Access Token** (recommended) — auto-renews, runner can restart forever
  - A **GitHub App** — not tied to a person's account, short-lived tokens
  - A **registration token** — one-shot, expires in ~1 hour

## 1. Get your auth token

### Option A — PAT (recommended)

1. Go to https://github.com/settings/tokens
2. **Generate new token (classic)** with scope:
   - Repo runner: `repo`
   - Org runner: `admin:org`
3. Copy the `ghp_...` value.

### Option A2 — GitHub App

1. Create a GitHub App (your account's or the org's **Settings → Developer settings → GitHub Apps**) with repository permission **Administration: Read and write** (repo runner) or organization permission **Self-hosted runners: Read and write** (org runner).
2. Generate a private key, save it as `gh_app_key.pem` next to `docker-compose.yml`, then `sudo chown root:root gh_app_key.pem && sudo chmod 600 gh_app_key.pem`.
3. Install the app on the repo or org, and note the **App ID**.
4. In `.env`, set `GITHUB_APP_ID` and `GITHUB_APP_PRIVATE_KEY_FILE=/run/secrets/gh_app_key`, and uncomment the `gh_app_key` secret in `docker-compose.yml`.

### Option B — Registration token (one-shot)

1. Go to your repo → **Settings → Actions → Runners → New self-hosted runner**.
2. Copy the token from the `./config.sh --token <TOKEN>` line (starts with `A...`).
3. Use it within 1 hour.

## 2. Configure

```bash
cp .env.example .env
nano .env   # or your editor of choice
```

Fill in **one** of `GITHUB_PAT`, the `GITHUB_APP_*` settings or `RUNNER_TOKEN`, and confirm `GITHUB_REPOSITORY` (or switch to `GITHUB_ORG`).

Verify it's there:

```bash
ls -la .env
```

## 3. Build & start

```bash
docker compose up -d --build
```

## 4. Watch the logs

```bash
docker compose logs -f runner
```

You should see:

```
√ Connected to GitHub
√ Runner successfully added
Listening for Jobs
```

Then check **github.com/<owner>/<repo> → Settings → Actions → Runners** — your runner should appear as **Idle**.

## 5. Run more runners in parallel

```bash
docker compose up -d --scale runner=4
```

Each container registers with its own name (container hostname).

## Day-to-day commands

| Goal | Command |
|------|---------|
| Tail logs | `docker compose logs -f runner` |
| Restart | `docker compose restart runner` |
| Stop | `docker compose down` |
| Stop and remove image | `docker compose down --rmi local` |
| Rebuild after Dockerfile change | `docker compose up -d --build` |
| Shell into container | `docker compose exec runner bash` |
| See container status | `docker compose ps` |

## Updating the runner version

The *Runner bump* workflow does this automatically: it opens a PR against `develop` when actions/runner publishes a new release. To do it by hand, edit `Dockerfile`:

```dockerfile
ARG RUNNER_VERSION=2.334.0
ARG RUNNER_SHA256_AMD64=<sha256 of actions-runner-linux-x64-<version>.tar.gz>
ARG RUNNER_SHA256_ARM64=<sha256 of actions-runner-linux-arm64-<version>.tar.gz>
```

Both checksums are listed on https://github.com/actions/runner/releases, or compute them:

```bash
V=2.334.0; for a in x64 arm64; do
  printf '%s  ' "$a"
  curl -fsSL "https://github.com/actions/runner/releases/download/v$V/actions-runner-linux-$a-$V.tar.gz" | sha256sum
done
```

Check the release notes for new system dependencies, then rebuild:

```bash
docker compose up -d --build
```

## Troubleshooting

| Symptom | Fix |
|---------|-----|
| `Set either GITHUB_PAT (recommended), GITHUB_PAT_FILE, GITHUB_APP_ID with GITHUB_APP_PRIVATE_KEY_FILE, or RUNNER_TOKEN` | `.env` is missing or all of them are blank |
| `Set only one auth method (got ...)` | More than one of the PAT, app and `RUNNER_TOKEN` settings is filled in; keep one |
| `refused the app installation lookup request: HTTP 401` / `installation-token ... HTTP 401` | Wrong `GITHUB_APP_ID` or private key, the key was deleted from the app, or the host clock is off |
| `... HTTP 404 - Integration not found` | `GITHUB_APP_ID` does not match any GitHub App |
| `refused the app installation lookup request: HTTP 404` (other message) | The app is not installed on the repo/org |
| `refused the installation-token request: HTTP 422` | The installation lacks the runner permission (approve changed permissions on the installation), or does not include the repo |
| `GitHub refused the registration-token request: HTTP 401` | PAT is invalid, expired or revoked |
| `... HTTP 403` | PAT lacks scope (`repo` / `admin:org`), or is not SSO-authorized for the org |
| `... HTTP 404` | `GITHUB_REPOSITORY` / `GITHUB_ORG` is wrong, or the PAT cannot administer it (on GHES / GHE.com, also check `GITHUB_URL`) |
| `GITHUB_URL must be the server's base URL` | Use only scheme and host, e.g. `https://ghes.example.com`, without `/owner/repo` |
| Container restarts about once a minute | A permanent auth error: the entrypoint waits 60s before exiting so `restart: always` does not hammer the GitHub API. Check `docker compose logs runner` |
| `DOCKER_MODE=socket, but /var/run/docker.sock is not mounted` | Add the `/var/run/docker.sock:/var/run/docker.sock` volume (see `docker-compose.yml`) |
| `the runner user cannot use /var/run/docker.sock` | Rootless Docker or a socket at another path: mount the daemon's actual socket at `/var/run/docker.sock` |
| `DOCKER_MODE=dind needs DOCKER_HOST` | Use the override: `docker compose -f docker-compose.yml -f docker-compose.dind.yml up -d` (it sets `DOCKER_HOST=tcp://docker:2376`) |
| `the Docker daemon at tcp://docker:2376 did not answer within 60s` | The dind sidecar is not running, not privileged, or does not share the `dind-certs` volume. Check `docker compose logs docker` |
| Job containers see empty bind mounts | Mount the work directory at the same path on host and container, and set `RUNNER_WORKDIR` to it (README, "Docker in workflows") |
| Runner registers then disappears immediately | Expected with `--ephemeral` after a job finishes; container will restart and re-register |
| `unauthorized` from GitHub API | Regenerate PAT, make sure it has `repo` (or `admin:org`) |
| Runner doesn't appear in GitHub UI | Check `docker compose logs runner` for errors; confirm `GITHUB_REPOSITORY` matches `owner/repo` exactly |

## Uninstalling

```bash
docker compose down --rmi local --volumes
rm .env
```

The entrypoint deregisters the runner on graceful shutdown. After a force kill (`docker kill`, host crash) it stays listed as offline in **GitHub → Settings → Actions → Runners**; GitHub removes offline ephemeral runners after a day, or remove it there by hand.
