#!/bin/bash
# The toolset's .pipx packages, each in its own pipx venv, from the hashed
# requirement files in images/locks/pip/<package>.txt (upstream:
# install-pipx-packages.sh, which also injects ansible into ansible-core).
# The lock of ansible-core includes ansible for that.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

locks="${IMAGE_FOLDER:-/imagegeneration}/locks/pip"

# pipx's shared venv (pip for every app venv). pipx would create it and
# reinstall pip from PyPI unpinned ("pip >= 26.1"); build it here from
# locks/pip/pipx-shared.txt instead, and keep pipx from touching it during
# the build. Jobs keep pipx's default (refresh after 30 days), as on hosted.
export PIPX_DISABLE_SHARED_LIBS_AUTO_UPGRADE=1
python3 -m venv --clear "${PIPX_HOME:?}/shared"
"${PIPX_HOME}/shared/bin/python" -m pip install --no-cache-dir --disable-pip-version-check --require-hashes --no-deps \
    -r "${locks}/pipx-shared.txt"
# Each package: download its lock (every dependency, hash-checked) into a
# local directory, then let pipx install offline from it.
version_in() { awk -F'==' -v p="$1" '$1 == p { sub(/ .*/, "", $2); print $2 }' "$2"; }
for package in $(get_toolset_value '.pipx[].package'); do
    lock="${locks}/${package}.txt"
    version=$(version_in "${package}" "${lock}")
    wheels=$(mktemp -d)
    "${PIPX_HOME}/shared/bin/python" -m pip download --no-cache-dir --disable-pip-version-check --require-hashes --no-deps \
        -d "${wheels}" -r "${lock}"
    offline="--no-index --find-links ${wheels}"
    echo "=== pipx install ${package}==${version}"
    pipx install --pip-args="${offline}" "${package}==${version}"
    # As upstream: the ansible collections go into ansible-core's venv.
    if [[ "${package}" == ansible-core ]]; then
        pipx inject --pip-args="${offline}" ansible-core "ansible==$(version_in ansible "${lock}")"
    fi
    rm -rf "${wheels}"
done
pipx list --short
# Jobs may `pipx install` (neither directory is on root's PATH).
chown -R runner:runner "${PIPX_HOME}" "${PIPX_BIN_DIR}"
