#!/bin/bash
# Kotlin compiler .pins.kotlin.version (SHA-256 checked) into /usr/share/kotlinc,
# commands linked into /usr/bin (upstream: install-kotlin.sh, latest release).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.kotlin.version')
archive=$(download_with_retry "https://github.com/JetBrains/kotlin/releases/download/v${version}/kotlin-compiler-${version}.zip")
verify_sha256 "${archive}" "$(get_toolset_value '.pins.kotlin.sha256')"
unzip -qq -o "${archive}" -d /usr/share
rm -f /usr/share/kotlinc/bin/*.bat "${archive}"
ln -sf /usr/share/kotlinc/bin/* /usr/bin
kotlin -version
