# images/: the ubuntu-24.04 golden image's install scripts

The image is built to match GitHub's hosted `ubuntu-24.04` image ([#38](https://github.com/ParthSanepara/github-action-runner/issues/38)). Its tools are installed by the scripts here, adapted from [actions/runner-images](https://github.com/actions/runner-images) (MIT, see [`LICENSE.runner-images`](./LICENSE.runner-images)).

- `toolset.json`: what to install. The upstream keys (`apt`, …) are copied unchanged from `images/ubuntu/toolsets/toolset-2404.json` at the tag in `_source.tag`. `pins` is ours: for every tool upstream resolves as "latest" at build time, the exact version the **official image at that tag ships**, as listed in its software report ([`Ubuntu2404-Readme.md`](https://github.com/actions/runner-images/blob/main/images/ubuntu/Ubuntu2404-Readme.md) at `_source.tag`), with a SHA-256, signing-key fingerprint or commit. Never "the newest release": the image matches hosted, not upstream projects.
- `scripts/helpers/install.sh`: `get_toolset_value`, `download_with_retry`, `verify_sha256`, `check_gpg_fingerprint`.
- `locks/`: lock files for package managers that resolve dependencies at install time: `npm/package-lock.json` (npm tools), `pip/*.txt` (hashed requirements for pipx and each pipx package), `gems.txt` (gems with SHA-256). `locks/update.sh` regenerates them from `toolset.json` (needs npm, uv and docker): versions the report lists are pinned in `pins`, everything else is resolved as of `_source.date` (the tag's date). Dependabot ignores these files; they change only with `_source.tag`.
- `scripts/build/*.sh`: one script per tool. They run as root during `docker build`, with their group's inputs bind-mounted at `/imagegeneration`, so nothing here ends up in the image.
- `groups.json`: which scripts each layer group runs (in order), and which `toolset.json` keys and files it gets. `scripts/make-groups.sh` builds the per-group inputs in the Dockerfile's `groups` stage; `scripts/check-groups.sh` (CI lint) fails if a script reads a key or file its group doesn't list.

## Layer groups

The Dockerfile runs the scripts in groups, one `RUN` each. Each group mounts only its own inputs (from `groups.json`), so a change, even a new pin in `toolset.json`, rebuilds only its group and the ones after it.

| Group | Scripts | Contents |
|---|---|---|
| G1 | `configure-apt`, `install-apt-packages`, `install-git`, `install-git-lfs`, `install-zstd`, `install-yq`, `configure-system` | The hosted image's ~75 apt packages, Git from the git-core PPA + git-ftp, Git LFS, zstd, yq, apt settings (assume yes, retries), `en_US.UTF-8` |
| G2 | `install-compilers`, `install-clang`, `install-cmake`, `install-ninja` | g++ and gfortran 12/13/14, Clang/LLVM 16/17/18 (clang, lld, clang-format, clang-tidy; 18 is the default and the only lldb, as on hosted: the lldb packages conflict), CMake (`.cmake.version`, Kitware installer), Ninja |
| G3a | `install-nodejs`, `install-nvm`, `install-python`, `install-pipx-packages`, `install-ruby` | Node.js 22 (nodejs.org tarball) + the `.node_modules` tools and Bazelisk from `locks/npm` (in `/usr/local/lib/npm-tools`, linked into `/usr/local/bin`), nvm in `~/.nvm`, Python 3.12 + pipx with `.pipx` packages (yamllint, ansible) in `/opt/pipx`, Ruby 3.2 + `.rubygems` (fastlane, multi_json) from `locks/gems.txt` |
| G3b | `install-java-tools`, `install-kotlin` | Temurin JDK 8/11/17/21/25 from Adoptium's apt repo (key fingerprint checked; default 17, `JAVA_HOME_<v>_X64`, linked into the tool cache as `Java_Temurin-Hotspot_jdk/<version>/x64` for setup-java), Ant (noble), Maven, Gradle, Kotlin (pinned, SHA-256) |
| G3c | `install-php`, `install-rust`, `install-powershell` | PHP 8.3 (noble) + the hosted extensions (Xdebug on, pcov off), Composer, PHPUnit; Rust (rustup-init pinned, toolchain = the report's, rustfmt + clippy) in `/usr/share/rust` (`RUSTUP_HOME`/`CARGO_HOME`, owned by runner); PowerShell (.deb, SHA-256) + Pester, PSScriptAnalyzer, Microsoft.Graph at exact versions |
| G3d | `install-dotnetcore-sdk` | .NET SDKs of the report's feature bands for 8, 9, 10, 11 (tarballs, SHA-512 from Microsoft's `releases.json`) in `/usr/share/dotnet`; .NET tools (`nbgv`) from a local feed of SHA-512-checked `.nupkg`s into `~runner/.dotnet/tools` |
| G3e | `install-swift`, `install-julia`, `install-haskell`, `install-miniconda` | Swift (SHA-256, signature checked when pinned) in `/usr/share/swift`; Julia in `/usr/local/julia<v>`; GHCup + GHC + Cabal + Stack in `/usr/local/.ghcup` (owned by runner; ghcup reads its metadata at a pinned commit and checks every download against it, no `curl \| sh`); Miniconda (the build that was `latest`, SHA-256) in `/usr/share/miniconda` |

## Rules for a new script

- Start with `set -euo pipefail` and source the helpers.
- Versions come from `toolset.json`, never from "latest" at build time. Every download is checked against a SHA-256 or a signing-key fingerprint stored there, or in a lock file in `locks/` (npm integrity hashes, pip `--require-hashes`, gem SHA-256s).
- Directories jobs may write (tool cache, pipx, rustup, nvm) are handed to `runner` (uid 1001, created before G3a) **in the layer that installs them**: a `chown -R` in a later layer copies every file again.
- Nothing a job can write may end up on root's `PATH` (`/usr/local/bin` included): where hosted makes a directory world-writable (npm's global prefix), redirect the job's writes instead (`NPM_CONFIG_PREFIX=~/.local`).
- No `curl | bash` installers, no systemd, no snap: this is a container build.
- Add a smoke test in `tests/smoke.sh` that checks the tool runs as `runner` at the pinned version.
- When upstream changes, update `_source.tag`, copy the changed keys, and update `pins`.
