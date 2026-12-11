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

ENV DEBIAN_FRONTEND=noninteractive \
    RUNNER_ALLOW_RUNASROOT=0 \
    RUNNER_VERSION=${RUNNER_VERSION}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

# Base tools the runner and most workflows need. libicu74 is installed here
# explicitly (Ubuntu 24.04's ICU) rather than relying on installdependencies.sh
# to pick the right version.
# `apt-get upgrade` pulls in security fixes released after the base image
# was built (the release scan fails on fixable OS vulnerabilities).
# hadolint ignore=DL3008
RUN apt-get update && apt-get upgrade -y --no-install-recommends \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        git \
        jq \
        libicu74 \
        sudo \
        tar \
        tini \
        unzip \
        zip \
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
ENTRYPOINT ["/usr/bin/tini", "-s", "--", "/usr/local/bin/entrypoint.sh"]
