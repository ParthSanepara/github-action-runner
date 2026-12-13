#!/bin/bash
# CMake .cmake.version (pinned upstream below 4.0) from Kitware's installer,
# into /usr/local, checked against .pins.cmake.sha256 (upstream: install-cmake.sh).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.cmake.version')
sha256=$(get_toolset_value '.pins.cmake.sha256')

installer=$(download_with_retry "https://github.com/Kitware/CMake/releases/download/v${version}/cmake-${version}-linux-x86_64.sh")
verify_sha256 "${installer}" "${sha256}"
sh "${installer}" --prefix=/usr/local --exclude-subdir --skip-license
rm -f "${installer}"

cmake --version
