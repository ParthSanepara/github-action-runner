#!/bin/bash
# zstd built from its release source, pinned by version and SHA-256 in
# toolset.json (upstream: install-zstd.sh). The hosted image ships this newer
# zstd in /usr/local/bin, ahead of the archive's on PATH.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.zstd.version')
sha256=$(get_toolset_value '.pins.zstd.sha256')
name="zstd-${version}"

archive=$(download_with_retry "https://github.com/facebook/zstd/releases/download/v${version}/${name}.tar.gz")
verify_sha256 "${archive}" "${sha256}"
apt-get install -y --no-install-recommends liblz4-dev
tar -xzf "${archive}" -C /tmp

make -C "/tmp/${name}" -j "$(nproc)" zstd-release
make -C "/tmp/${name}/contrib/pzstd" -j "$(nproc)" all
for program in zstd zstdless zstdgrep; do
    cp "/tmp/${name}/programs/${program}" /usr/local/bin/
done
cp "/tmp/${name}/contrib/pzstd/pzstd" /usr/local/bin/
for link in zstdcat zstdmt unzstd; do
    ln -sf /usr/local/bin/zstd "/usr/local/bin/${link}"
done
rm -rf "/tmp/${name}" "${archive}"

zstd --version
