#!/bin/bash
# nvm at .pins.nvm.version into /etc/skel/.nvm, so the runner user (created
# after this group) gets its own copy in ~/.nvm (upstream: install-nvm.sh).
# Upstream pipes nvm's install.sh from the latest release into bash; this
# clones the pinned tag and checks its commit instead.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.nvm.version')
commit=$(get_toolset_value '.pins.nvm.commit')

nvm_dir=/etc/skel/.nvm
git -c advice.detachedHead=false clone --quiet --depth 1 --branch "v${version}" https://github.com/nvm-sh/nvm.git "${nvm_dir}"
actual=$(git -C "${nvm_dir}" rev-parse HEAD)
if [[ "${actual}" != "${commit}" ]]; then
    echo "nvm v${version} is commit ${actual}, expected ${commit}" >&2
    exit 1
fi
rm -rf "${nvm_dir}/.git" "${nvm_dir}/test"

# As on hosted: login shells load nvm (NVM_DIR is set in the Dockerfile).
# shellcheck disable=SC2016  # written for the shell that reads the file
echo '[ -s "$NVM_DIR/nvm.sh" ] && \. "$NVM_DIR/nvm.sh"  # This loads nvm' >> /etc/skel/.bash_profile

# shellcheck disable=SC1091
NVM_DIR="${nvm_dir}" bash -c 'source "$NVM_DIR/nvm.sh" && nvm --version'
