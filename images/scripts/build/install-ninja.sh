#!/bin/bash
# Ninja from its GitHub release, pinned by version and SHA-256 in toolset.json
# (upstream: install-ninja.sh, which takes the latest release).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.ninja.version')
sha256=$(get_toolset_value '.pins.ninja.sha256')

archive=$(download_with_retry "https://github.com/ninja-build/ninja/releases/download/v${version}/ninja-linux.zip")
verify_sha256 "${archive}" "${sha256}"
unzip -qo "${archive}" -d /usr/local/bin
chmod 0755 /usr/local/bin/ninja
rm -f "${archive}"

ninja --version
