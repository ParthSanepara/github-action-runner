#!/bin/bash
# System Python 3.12 (noble's python3, -dev, pip, venv) and pipx
# (upstream: install-python.sh). pip may install into the system Python
# (break-system-packages, as on hosted). pipx and its dependencies come from
# images/locks/pip/pipx.txt with SHA-256 hashes.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

apt-get install -y --no-install-recommends python3 python3-dev python3-pip python3-venv

cat > /etc/pip.conf <<'CONF'
[global]
break-system-packages = true
CONF

python3 -m pip install --no-cache-dir --require-hashes --no-deps --ignore-installed \
    -r "${IMAGE_FOLDER:-/imagegeneration}/locks/pip/pipx.txt"
# PIPX_HOME / PIPX_BIN_DIR (/opt/pipx, /opt/pipx_bin) are set in the Dockerfile.
install -d -o runner -g runner "${PIPX_HOME:?}" "${PIPX_BIN_DIR:?}"
pipx --version
