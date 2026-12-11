# Pinned by digest for reproducible builds; Dependabot proposes digest updates.
FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391

ARG RUNNER_VERSION=2.339.0
# TARGETARCH is provided automatically by `docker buildx` (values: amd64, arm64, ...).
# Per-arch SHA-256 sums for the runner tarball. Update these when bumping
# RUNNER_VERSION — published on https://github.com/actions/runner/releases
ARG RUNNER_SHA256_AMD64=f0838d46be1acab720e7d01fdb60ff7b3b5b6c763c3de9d045aadfcbbb4a1599
ARG RUNNER_SHA256_ARM64=e129f0ffb318df105d5bfe077981e1e064fda500be5e9f115574f490d0e21429
# No default on purpose: a default value overrides the one BuildKit sets per
# platform, and arm64 images would get the x64 runner (#20).
ARG TARGETARCH
# Image variant: full (default) = everything; slim = no Docker CLI and no
# build-essential (smaller and faster to pull). Released as :X.Y.Z and :X.Y.Z-slim.
ARG VARIANT=full

ENV DEBIAN_FRONTEND=noninteractive \
    RUNNER_ALLOW_RUNASROOT=0 \
    RUNNER_VERSION=${RUNNER_VERSION} \
    IMAGE_VARIANT=${VARIANT}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Base tools the runner and most workflows need, all from the Ubuntu 24.04
# LTS archive. libicu74 is installed explicitly (Ubuntu 24.04's ICU) rather
# than relying on installdependencies.sh to pick the right version.
# `apt-get upgrade` pulls in security fixes released after the base image
# was built (the release scan fails on fixable OS vulnerabilities).
# build-essential is left out of the slim variant (${extra} splits on purpose).
# hadolint ignore=DL3008,SC2086
RUN case "${VARIANT}" in \
        full) extra="build-essential" ;; \
        slim) extra="" ;; \
        *)    echo "VARIANT must be full or slim (got ${VARIANT})" >&2; exit 1 ;; \
    esac \
    && apt-get update && apt-get upgrade -y --no-install-recommends \
    && apt-get install -y --no-install-recommends \
        ${extra} \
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
# the image: see DOCKER_MODE in entrypoint.sh. The slim variant gets gh only.
ARG DOCKER_GPG_FINGERPRINT=9DC858229FC7DD38854AE2D88D81803C0EBFCD88
ARG GH_CLI_GPG_FINGERPRINT=2C6106201985B60E6C7AC87323F3D4EA75716059
# hadolint ignore=DL3008,SC2086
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
    && docker_pkgs="" \
    && if [ "${VARIANT}" = full ]; then docker_pkgs="docker-ce-cli docker-buildx-plugin docker-compose-plugin"; \
       else rm /etc/apt/sources.list.d/docker.list /etc/apt/keyrings/docker.asc; fi \
    && apt-get update \
    && apt-get install -y --no-install-recommends ${docker_pkgs} gh \
    && rm -rf /var/lib/apt/lists/*

# Non-root user the runner executes as. Passwordless sudo is granted (or not)
# at container start by entrypoint.sh, according to RUNNER_SUDO.
RUN useradd -m -s /bin/bash runner

# Install the GitHub Actions runner.
# Map Docker's TARGETARCH (amd64/arm64) → actions/runner naming (x64/arm64)
# and pick the matching checksum.
WORKDIR /home/runner
RUN case "${TARGETARCH}" in \
        amd64) runner_arch="x64";   runner_sha="${RUNNER_SHA256_AMD64}" ;; \
        arm64) runner_arch="arm64"; runner_sha="${RUNNER_SHA256_ARM64}" ;; \
        *)     echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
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

ENTRYPOINT ["/usr/bin/tini", "-s", "--", "/usr/local/bin/entrypoint.sh"]
