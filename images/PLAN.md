# Golden image plan: progress and next steps

Working notes for [#38](https://github.com/ParthSanepara/github-action-runner/issues/38) (one amd64 `ubuntu-24.04` image with GitHub-hosted parity), so work can continue from any machine. The issue holds the full plan and the decisions; this file records where we are and what was learned.

## Done

| Step | PR | Notes |
|---|---|---|
| Drop arm64, `ubuntu-24.04` naming, remove slim | #39, #40, #41 | |
| Phase 1: `images/` scripts, toolset, G1 (apt, git, git-lfs, zstd, yq, locales) | #42 | |
| Hosted env basics: `ImageOS`, `ImageVersion`, tool cache, PATH | #43 | |
| G2: g++/gfortran 12–14, Clang 16–18, CMake, Ninja | #44 | Bazel moved to G3a (installed with npm) |
| G3a: Node 22 + npm tools + Bazelisk, nvm, Python 3.12 + pipx (yamllint, ansible), Ruby 3.2 + fastlane | #45 | See "G3a lessons" |
| Pin tool versions to the official image's software report; Dependabot ignores `images/locks/` | #47 | See "Version policy"; Dependabot's #46 closed |
| G3b: Temurin 8/11/17/21/25 (+ tool cache), Ant 1.10.14, Maven 3.10.2, Gradle 9.9.3, Kotlin 2.4.21 | #48 | CI build-and-test ~13 min |
| CI: docs-only PRs skip the image build; one shared image cache (CI writes, edge/release read); `cache-cleanup.yml` | this PR | See "CI cache" |
| G3c: PHP 8.3 + Composer 2.11.3 + PHPUnit 8.5.57, Rust 1.100.1 (rustup 1.29.3), PowerShell 7.6.10 + Pester/PSScriptAnalyzer/Microsoft.Graph; runner created before G3a; CI frees runner disk | #52 | Az module moved to G5 (cloud); CI 20 min (G3a+ rebuilt), 126 smoke tests |
| Release **v1.1.0** (G1–G3c) to Docker Hub + GHCR; flavour branch `ubuntu-24.04` (moves to each stable release); SSH host keys removed from the image, releases scan for secrets | #54, #55, #56 | A release dry run found the keys; old `:sha-*` edge images with them to be deleted from GHCR (needs `gh auth refresh -s read:packages,delete:packages`) |
| G3d: .NET SDKs 8.0.134/206/319/428, 9.0.124/205/321, 10.0.115/204/303/404, 11.0.100 (SHA-512 from releases.json) + nbgv 3.10.94 (nupkg SHA-512, local feed) | #58 | 6.3 GB unpacked; one tarball per SDK instead of `dotnet-install.sh` |
| CI: per-group layer inputs (`groups` stage, `images/groups.json`, `check-groups.sh`); layer cache on GHCR (`:buildcache`, written by develop only) | #59 | Before: every group mounted all of `images/`, so any `toolset.json` change rebuilt from G1 (20–26 min per PR) |
| G3e: Swift 6.4.3, Julia 1.13.4, GHCup 0.2.6.2 + GHC 9.14.1 + Cabal 3.18.2.0 + Stack 3.11.1, Miniconda 26.9.4 (py314 build) | #60 | +9.1 GB unpacked; first PR on the GHCR cache: G1–G3d cached, 14 min. Stack is in `~ghcup/bin`, not `/usr/local/bin` (root's PATH must not reach runner-owned files) |

## Next

1. Release **v1.2.0** (runtimes complete: G3a–G3e). Dry run first.
2. G4 tool cache (Go, Node, Python, PyPy, Ruby in `/opt/hostedtoolcache`), G5 cloud CLIs, G6 browsers, G7 services, G8 Android.
3. Phases 3–7 of #38 (env parity, clean container per job, Pester tests, CI/release on a builder, docs).

**CI capacity (measured in #52, 2026-12-14):** the hosted `ubuntu-24.04` runner has a **145 GB disk, 85 GB free** (118 GB after the "Free disk space" step), not ~14 GB as #38 assumed. A build of G1–G3c used ~33 GB of it. So hosted CI can take G3d and most later groups; the builder decision is no longer urgent for disk. The limits to watch instead:
- the **10 GB Actions cache**: once the compressed image is bigger, layers get evicted and builds slow down (then: registry cache on GHCR, `type=registry`);
- **build time** (20 min after G3c from a cold G3a) and the 6 h job limit;
- the GHCR layer limit (10 GB per layer).

## Version policy

The image ships the **same versions as the official hosted image** at `_source.tag` (today `ubuntu24/20261129.29`, the newest x64 release), not the newest upstream releases. The source of truth is that tag's software report, [`images/ubuntu/Ubuntu2404-Readme.md`](https://github.com/actions/runner-images/blob/main/images/ubuntu/Ubuntu2404-Readme.md) (identical on `main` while no newer x64 release exists).

- A tool the report lists: its exact version goes in `toolset.json` `pins` (with a SHA-256 / fingerprint / commit).
- A package the report doesn't list (npm tools such as typescript, the ansible collections, dependencies): resolved as of `_source.date` (the tag's commit date) by `images/locks/update.sh` (`npm --before`, `uv --exclude-newer`). Gems can't be date-filtered: only fastlane is pinned, its dependencies are the newest compatible ones.
- apt packages from vendor repos (Temurin, git-core PPA, LLVM) follow the repo, as on hosted.
- Dependabot ignores `images/locks/` (version and security updates); bumping means moving `_source.tag`, then updating `pins` from the new report and running `update.sh`. That is the Phase 6 "toolset sync" workflow, still to be written.

## CI cache

- **Layer inputs per group:** the Dockerfile's `groups` stage builds `/groups/<g>` from `images/groups.json` (scripts in run order, helpers, a `toolset.json` slice with only the group's keys, its lock files); each group's RUN mounts only its directory. BuildKit keys a mount by content, so a change rebuilds only its group and the later ones. A new script, key or lock file must be listed in `groups.json`; `images/scripts/check-groups.sh` (CI lint) fails otherwise. (Before this, every group mounted all of `images/`, and any `toolset.json` edit rebuilt from G1.)
- **Layer cache on GHCR:** `ghcr.io/parthsanepara/github-action-runner:buildcache` (`type=registry`, `mode=max`, in the public package, whose storage is free; a private cache package would count against the 500 MB private quota). Only CI on pushes to `develop` writes it; PRs, edge and release read it, so a PR branch can't put layers into a release. Forks' PRs build without it.
- Each develop build re-tags `:buildcache`, leaving the old cache manifest untagged in the package; deleting untagged versions periodically is still to do (needs `delete:packages`).
- The Actions cache (10 GB) is no longer used for layers; `cache-cleanup.yml` still removes PR/branch leftovers.
- PRs that change only `*.md`, `LICENSE` or `.env.example` skip `build-and-test` (it reports as skipped, which satisfies the required check).

## How a group is done (checklist)

1. Fetch the upstream script(s) and toolset keys at `_source.tag` (`gh api repos/actions/runner-images/contents/images/ubuntu/...?ref=ubuntu24/20261129.29`).
2. Copy the toolset keys unchanged into `images/toolset.json`; add `pins` for anything upstream takes as "latest", **at the version the software report lists** (see Version policy), with SHA-256 / fingerprint / commit.
3. Port the script to `images/scripts/build/`: `set -euo pipefail`, helpers, no `curl | bash`, no systemd/snap, nothing job-writable on root's PATH.
4. Package managers that resolve deps: add a lock in `images/locks/` and a step in `images/locks/update.sh`.
5. A new entry in `images/groups.json` (scripts, keys, files) and one new `RUN --mount=type=bind,from=groups,source=/groups/<g>,target=/imagegeneration` group in the Dockerfile running `scripts/helpers/run-group.sh`; check with `images/scripts/check-groups.sh`. `runner` already exists (created before G3a): install per-user content straight into `/home/runner` and `chown` it in the same layer (not `/etc/skel`).
6. Smoke tests in `tests/smoke.sh`; docs in `images/README.md` (group table) and CLAUDE.md.
7. Lint with CI's tools (`koalaman/shellcheck:v0.12.0`, `hadolint/hadolint:v2.12.0`), build locally, run `tests/smoke.sh`, then PR to `develop`.

## Releasing

- Gitflow: `develop` → PR into `main` → tag `vX.Y.Z` on `main`. The Release workflow publishes `:X.Y.Z` + `:ubuntu-24.04` (+ deprecated `:latest`), signs, creates the GitHub Release, fast-forwards the **`ubuntu-24.04` branch** (stable releases only) and opens the `main` → `develop` back-merge PR.
- Before tagging, run the Release workflow by hand with **dry run** on the branch: it builds and runs the blocking scans (OS vulnerabilities, secrets) without publishing. v1.1.0's dry run caught the SSH host keys.

## G3a lessons

- **npm**: global installs can't use a lockfile, so the tools live in `/usr/local/lib/npm-tools` (`npm ci` from `locks/npm/package-lock.json`) with links in `/usr/local/bin`. Hosted makes `/usr/local` world-writable; we can't (root's PATH has `/usr/local/bin`), so `NPM_CONFIG_PREFIX=/home/runner/.local` sends jobs' `npm install -g` to `~/.local`.
- **pip/pipx**: `pipx install --pip-args=--require-hashes` fails twice over: pipx reinstalls its shared `pip` unpinned, and pip won't take hashes from `-r` for the spec pipx passes. Fix: build `$PIPX_HOME/shared` ourselves from `locks/pip/pipx-shared.txt`, set `PIPX_DISABLE_SHARED_LIBS_AUTO_UPGRADE=1` for the build, `pip download --require-hashes` each lock into a temp dir and `pipx install --pip-args="--no-index --find-links <dir>"`.
- **gems**: no hash-checked resolver in noble's RubyGems/Bundler, so `locks/gems.txt` lists the full closure (name, version, SHA-256) and the script installs the `.gem` files with `--ignore-dependencies`. Query the RubyGems API with `?platform=ruby`, otherwise gems that also ship a `java` build get the wrong hash.
- **`.dockerignore`** has `*.txt`; it only matches the context root, so `images/locks/**/*.txt` still gets in.
- **Local disk:** each local test tag of the image is 7–10 GB in Docker Desktop's disk, plus build cache. Three tags plus cache filled the Mac's disk (Docker Desktop crashed, and no command could run). After testing, run `docker image rm <tag>; docker builder prune -af; docker image prune -f`, keep one test tag at a time, and rely on CI (it runs the full smoke tests) for the final check.
- Local builds: Docker Desktop on a Mac (12 CPUs, 12 GB) builds G1–G3a in ~10 min; BuildKit can die right after Docker Desktop starts, just retry. The image is 7.1 GB uncompressed after G3a.
- Local smoke tests on macOS: the image checks all pass, but the lifecycle tests need GNU `timeout` (`brew install coreutils`); without it 25 of them fail with `timeout: command not found`. macOS bash 3.2 also needs `${a[@]+"${a[@]}"}` for arrays that may be empty under `set -u`.
