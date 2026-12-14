# Pinned by digest for reproducible builds; Dependabot proposes digest updates.
#
# Inputs of the golden image's layer groups: one directory per group under
# /groups (its scripts, the helpers, the toolset.json keys it reads, its lock
# files; see images/groups.json and images/scripts/make-groups.sh). Each
# group's RUN below mounts only its own directory, and BuildKit keys a mount
# by its content, so a change to one group (a new pin in toolset.json, say)
# rebuilds that group and the ones after it, not everything from G1.
FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391 AS groups
# hadolint ignore=DL3008
RUN apt-get update && apt-get install -y --no-install-recommends jq \
    && rm -rf /var/lib/apt/lists/*
RUN --mount=type=bind,source=images,target=/src \
    bash /src/scripts/make-groups.sh /src /groups

FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

ARG RUNNER_VERSION=2.339.0
# The image is amd64 (x86_64) only: arm64 was dropped (#38).
# SHA-256 of the x64 runner tarball. Update it when bumping RUNNER_VERSION —
# published on https://github.com/actions/runner/releases
ARG RUNNER_SHA256_AMD64=f0838d46be1acab720e7d01fdb60ff7b3b5b6c763c3de9d045aadfcbbb4a1599
# Set by BuildKit. No default on purpose: a default would hide a build for
# another platform, which must fail instead (#20).
ARG TARGETARCH

# Environment as on GitHub-hosted runners (#38): a UTF-8 locale, ImageOS (read
# by setup-* actions), the tool cache at /opt/hostedtoolcache (setup-ruby's
# prebuilt Rubies embed that path; the directory is created, owned by runner,
# with the user below), ~/.local/bin and pipx's /opt/pipx_bin on PATH, nvm in
# ~/.nvm, and Bazelisk's fallback Bazel version (hosted pins it at build time).
ENV DEBIAN_FRONTEND=noninteractive \
    RUNNER_ALLOW_RUNASROOT=0 \
    RUNNER_VERSION=${RUNNER_VERSION} \
    LANG=C.UTF-8 \
    ACCEPT_EULA=Y \
    ImageOS=ubuntu24 \
    AGENT_TOOLSDIRECTORY=/opt/hostedtoolcache \
    RUNNER_TOOL_CACHE=/opt/hostedtoolcache \
    PIPX_HOME=/opt/pipx \
    PIPX_BIN_DIR=/opt/pipx_bin \
    NVM_DIR=/home/runner/.nvm \
    USE_BAZEL_FALLBACK_VERSION=silent:9.3.3 \
    PATH=/home/runner/.local/bin:/opt/pipx_bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Base tools the runner and most workflows need, all from the Ubuntu 24.04
# LTS archive. libicu74 is installed explicitly (Ubuntu 24.04's ICU) rather
# than relying on installdependencies.sh to pick the right version.
# `apt-get upgrade` pulls in security fixes released after the base image
# was built (the release scan fails on fixable OS vulnerabilities).
# hadolint ignore=DL3008
RUN apt-get update && apt-get upgrade -y --no-install-recommends \
    && apt-get install -y --no-install-recommends \
        build-essential \
        ca-certificates \
        curl \
        git \
        gnupg \
        jq \
        libicu74 \
        openssl \
        python3 \
        python3-pip \
        python3-venv \
        sudo \
        tar \
        tini \
        unzip \
        xz-utils \
        zip \
    && rm -rf /var/lib/apt/lists/*

# Docker CLI (+ compose and buildx plugins) and GitHub CLI from the vendors'
# *stable* apt channels for Ubuntu 24.04 (noble). The signing keys are checked
# against their published fingerprints; a rotated key fails the build
# loudly instead of being trusted silently. There is no Docker daemon in
# the image: see DOCKER_MODE in entrypoint.sh.
ARG DOCKER_GPG_FINGERPRINT=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
ARG GH_CLI_GPG_FINGERPRINT=2C6106201985B60E6C7AC87323F3D4EA75716059
# hadolint ignore=DL3008
RUN install -m 0755 -d /etc/apt/keyrings \
    && curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc \
    && curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /etc/apt/keyrings/githubcli-archive-keyring.gpg \
    && check_key() { \
         actual="$(gpg --show-keys --with-colons "$1" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')"; \
         if [ "${actual}" != "$2" ]; then echo "Unexpected signing key in $1: ${actual} (expected $2)" >&2; exit 1; fi; \
       } \
    && check_key /etc/apt/keyrings/docker.asc "${DOCKER_GPG_FINGERPRINT}" \
    && check_key /etc/apt/keyrings/githubcli-archive-keyring.gpg "${GH_CLI_GPG_FINGERPRINT}" \
    && chmod a+r /etc/apt/keyrings/* \
    && arch="$(dpkg --print-architecture)" \
    && echo "deb [arch=${arch} signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu noble stable" \
        > /etc/apt/sources.list.d/docker.list \
    && echo "deb [arch=${arch} signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends \
        docker-ce-cli docker-buildx-plugin docker-compose-plugin gh \
    && rm -rf /var/lib/apt/lists/*

# ---------------------------------------------------------------------------
# Golden image layer groups (#38). The scripts and the tool list live in
# images/ (adapted from actions/runner-images, toolset.json pinned to an
# upstream release). Each RUN mounts its group's inputs from the `groups`
# stage (nothing is copied into the image) and runs its scripts in the order
# of images/groups.json. A change rebuilds only its group and the ones after.
# ---------------------------------------------------------------------------

# G1: the hosted image's apt packages, Git (git-core PPA) + git-ftp + Git LFS,
# zstd, yq, apt settings and locales.
RUN --mount=type=bind,from=groups,source=/groups/g1,target=/imagegeneration \
    bash /imagegeneration/scripts/helpers/run-group.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/*

# G2: compilers and build tools: g++ and gfortran 12/13/14, Clang/LLVM 16/17/18
# (18 is the default `clang`), CMake (Kitware installer), Ninja.
RUN --mount=type=bind,from=groups,source=/groups/g2,target=/imagegeneration \
    apt-get update \
    && bash /imagegeneration/scripts/helpers/run-group.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/*

# Non-root user the runner executes as (uid 1001: Ubuntu 24.04 has `ubuntu`
# at 1000). Created before the runtime groups so each one can hand its
# runner-owned directories to it in the same layer: a chown in a later layer
# would copy every file again. Passwordless sudo is granted (or not) at
# container start by entrypoint.sh, according to RUNNER_SUDO.
RUN useradd -m -s /bin/bash -u 1001 runner \
    && install -d -o runner -g runner -m 0775 /opt/hostedtoolcache /opt/pipx /opt/pipx_bin

# G3a: runtimes: Node.js 22 + the hosted npm tools and Bazelisk, nvm, Python
# 3.12 + pipx (yamllint, ansible), Ruby 3.2 + fastlane. Versions and hashes
# come from images/toolset.json and the lock files in images/locks/.
RUN --mount=type=bind,from=groups,source=/groups/g3a,target=/imagegeneration \
    apt-get update \
    && bash /imagegeneration/scripts/helpers/run-group.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /root/.npm /root/.cache

# G3b: Java: Temurin 8/11/17/21/25 (default 17; also in the tool cache for
# setup-java), Ant, Maven, Gradle, Kotlin. The variables are hosted's; the
# install script fails if GRADLE_HOME doesn't match the pinned Gradle.
ENV JAVA_HOME=/usr/lib/jvm/temurin-17-jdk-amd64 \
    JAVA_HOME_8_X64=/usr/lib/jvm/temurin-8-jdk-amd64 \
    JAVA_HOME_11_X64=/usr/lib/jvm/temurin-11-jdk-amd64 \
    JAVA_HOME_17_X64=/usr/lib/jvm/temurin-17-jdk-amd64 \
    JAVA_HOME_21_X64=/usr/lib/jvm/temurin-21-jdk-amd64 \
    JAVA_HOME_25_X64=/usr/lib/jvm/temurin-25-jdk-amd64 \
    ANT_HOME=/usr/share/ant \
    GRADLE_HOME=/usr/share/gradle-9.9.3
RUN --mount=type=bind,from=groups,source=/groups/g3b,target=/imagegeneration \
    apt-get update \
    && bash /imagegeneration/scripts/helpers/run-group.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /root/.gradle /root/.m2

# G3c: PHP 8.3 (noble) + extensions, Composer, PHPUnit; Rust (rustup, stable
# pinned, rustfmt + clippy) in /usr/share/rust, owned by runner so jobs can
# add toolchains; PowerShell 7.6 + Pester, PSScriptAnalyzer, Microsoft.Graph.
# PATH as on hosted: cargo and Composer's global bin after pipx.
ENV RUSTUP_HOME=/usr/share/rust/.rustup \
    CARGO_HOME=/usr/share/rust/.cargo \
    PATH=/home/runner/.local/bin:/opt/pipx_bin:/usr/share/rust/.cargo/bin:/home/runner/.config/composer/vendor/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN --mount=type=bind,from=groups,source=/groups/g3c,target=/imagegeneration \
    apt-get update \
    && bash /imagegeneration/scripts/helpers/run-group.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /root/.cache /root/.local/share/powershell

# G3d: .NET SDKs 8, 9, 10, 11 (the report's feature bands, SHA-512 checked)
# in /usr/share/dotnet; .NET tools (nbgv) in ~runner/.dotnet/tools, on PATH
# after Composer's bin as on hosted. Environment as hosted's /etc/environment.
ENV DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1 \
    DOTNET_NOLOGO=1 \
    DOTNET_MULTILEVEL_LOOKUP=0 \
    PATH=/home/runner/.local/bin:/opt/pipx_bin:/usr/share/rust/.cargo/bin:/home/runner/.config/composer/vendor/bin:/home/runner/.dotnet/tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN --mount=type=bind,from=groups,source=/groups/g3d,target=/imagegeneration \
    apt-get update \
    && bash /imagegeneration/scripts/helpers/run-group.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/*

# G3e: Swift (/usr/share/swift, SWIFT_PATH), Julia (/usr/local/julia<v>),
# Haskell (GHCup, GHC, Cabal, Stack in /usr/local/.ghcup, owned by runner, its
# bin on PATH before .NET tools as on hosted), Miniconda (/usr/share/miniconda,
# CONDA; not on PATH except /usr/bin/conda, as on hosted).
ENV SWIFT_PATH=/usr/share/swift/usr/bin \
    CONDA=/usr/share/miniconda \
    GHCUP_INSTALL_BASE_PREFIX=/usr/local \
    BOOTSTRAP_HASKELL_NONINTERACTIVE=1 \
    PATH=/home/runner/.local/bin:/opt/pipx_bin:/usr/share/rust/.cargo/bin:/home/runner/.config/composer/vendor/bin:/usr/local/.ghcup/bin:/home/runner/.dotnet/tools:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
RUN --mount=type=bind,from=groups,source=/groups/g3e,target=/imagegeneration \
    apt-get update \
    && bash /imagegeneration/scripts/helpers/run-group.sh \
    && apt-get clean && rm -rf /var/lib/apt/lists/* /tmp/* /var/tmp/*

# Jobs' `npm install -g` goes to ~/.local (lib/node_modules, bin on PATH):
# /usr/local stays root-owned because root's PATH includes /usr/local/bin
# (hosted makes it world-writable instead). Set after the build steps, which
# install into /usr/local.
ENV NPM_CONFIG_PREFIX=/home/runner/.local

# Install the GitHub Actions runner (x64). Any other TARGETARCH fails the
# build: the image is amd64 only.
WORKDIR /home/runner
RUN case "${TARGETARCH}" in \
        amd64) runner_arch="x64";   runner_sha="${RUNNER_SHA256_AMD64}" ;; \
        *)     echo "Unsupported TARGETARCH: ${TARGETARCH} (the image is amd64 only)" >&2; exit 1 ;; \
    esac \
    && curl -fsSL -o runner.tar.gz \
        "https://github.com/actions/runner/releases/download/v${RUNNER_VERSION}/actions-runner-linux-${runner_arch}-${RUNNER_VERSION}.tar.gz" \
    && echo "${runner_sha}  runner.tar.gz" | sha256sum -c - \
    && tar xzf runner.tar.gz \
    && rm runner.tar.gz \
    && ./bin/installdependencies.sh \
    && rm -rf /var/lib/apt/lists/* \
    && chown -R runner:runner /home/runner

# The entrypoint starts as root so the PAT stays out of reach of the runner
# user (see entrypoint.sh); it is root-owned so jobs cannot modify it.
# The runner itself (config.sh, run.sh, jobs) runs as `runner`.
COPY --chmod=0755 entrypoint.sh /usr/local/bin/entrypoint.sh

# tini is PID 1: it reaps zombie processes left by jobs and forwards signals.
# -s keeps it working as a subreaper when started with `docker run --init`.
# Job hook for DOCKER_PRUNE_AFTER_JOB; the runner calls hooks without
# arguments, so the action comes from the symlink name.
COPY --chmod=0755 docker-job-hook.sh /usr/local/bin/docker-job-hook.sh
RUN ln -s docker-job-hook.sh /usr/local/bin/docker-job-started.sh \
    && ln -s docker-job-hook.sh /usr/local/bin/docker-job-completed.sh

# Healthy while the runner's listener process is up. During registration
# and between ephemeral jobs (container restart) it is briefly absent.
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s --retries=3 \
    CMD pgrep -x Runner.Listener >/dev/null || exit 1

# The image's release version, as on hosted runners (set by the release and
# edge workflows; last, so a new version doesn't rebuild any layer).
ARG IMAGE_VERSION=dev
ENV ImageVersion=${IMAGE_VERSION}

ENTRYPOINT ["/usr/bin/tini", "-s", "--", "/usr/local/bin/entrypoint.sh"]
