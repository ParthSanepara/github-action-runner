#!/bin/bash
# Git LFS from its GitHub release, pinned by version and SHA-256 in toolset.json
# (upstream uses packagecloud's `curl | bash` installer instead).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.git_lfs.version')
sha256=$(get_toolset_value '.pins.git_lfs.sha256')
name="git-lfs-linux-amd64-v${version}.tar.gz"

archive=$(download_with_retry "https://github.com/git-lfs/git-lfs/releases/download/v${version}/${name}")
verify_sha256 "${archive}" "${sha256}"
mkdir -p /tmp/git-lfs
tar -xzf "${archive}" -C /tmp/git-lfs --strip-components=1
install -m 0755 /tmp/git-lfs/git-lfs /usr/local/bin/git-lfs
rm -rf /tmp/git-lfs "${archive}"

# Install the LFS filters system-wide, as the hosted image's package does.
git lfs install --system --skip-repo
git lfs version
