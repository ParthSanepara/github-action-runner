#!/bin/bash
# Stand-in for actions/runner's config.sh: records how it was called.
echo "[stub config.sh] uid=$(id -u) args: $*"
echo "[stub config.sh] secrets in env: $(env | grep -cE '^(GITHUB_PAT|GITHUB_PAT_FILE|GITHUB_APP_PRIVATE_KEY_FILE|RUNNER_TOKEN)=')"
if [[ "${1:-}" == remove ]]; then rm -f .runner; else touch .runner; fi
