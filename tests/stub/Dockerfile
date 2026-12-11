# Test image: the real image with config.sh and run.sh replaced by stubs,
# so the entrypoint's lifecycle can be tested without talking to GitHub.
ARG IMAGE=github-action-runner:ci
# hadolint ignore=DL3006
FROM ${IMAGE}
COPY --chown=runner:runner --chmod=0755 config.sh run.sh /home/runner/
