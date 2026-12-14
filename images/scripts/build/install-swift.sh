#!/bin/bash
# Swift .pins.swift.version (the software report's) for Ubuntu 24.04 into
# /usr/share/swift, swift/swiftc linked into /usr/local/bin (upstream:
# install-swift.sh, latest release, GPG-verified at build time). The tarball
# is checked against its SHA-256, recorded when it was pinned after verifying
# its signature (.pins.swift.signed_by); no keyserver at build time.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.swift.version')
name="swift-${version}-RELEASE-ubuntu24.04"
download_dir=$(mktemp -d -p /var/tmp)
archive=$(download_with_retry \
    "https://download.swift.org/swift-${version}-release/ubuntu2404/swift-${version}-RELEASE/${name}.tar.gz" \
    "${download_dir}/${name}.tar.gz")
verify_sha256 "${archive}" "$(get_toolset_value '.pins.swift.sha256')"
tar -xzf "${archive}" -C "${download_dir}"
mv "${download_dir}/${name}" /usr/share/swift
rm -rf "${download_dir}"

ln -sf /usr/share/swift/usr/bin/swift /usr/local/bin/swift
ln -sf /usr/share/swift/usr/bin/swiftc /usr/local/bin/swiftc
mkdir -p /usr/local/lib
ln -sf /usr/share/swift/usr/lib/libsourcekitdInProc.so /usr/local/lib/libsourcekitdInProc.so
swift --version
