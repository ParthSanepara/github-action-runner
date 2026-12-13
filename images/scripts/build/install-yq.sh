#!/bin/bash
# yq (mikefarah/yq), pinned by version and SHA-256 in toolset.json
# (upstream: install-yq.sh).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.yq.version')
sha256=$(get_toolset_value '.pins.yq.sha256')

binary=$(download_with_retry "https://github.com/mikefarah/yq/releases/download/v${version}/yq_linux_amd64")
verify_sha256 "${binary}" "${sha256}"
install -m 0755 "${binary}" /usr/bin/yq
rm -f "${binary}"

yq --version
