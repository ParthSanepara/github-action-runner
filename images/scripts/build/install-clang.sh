#!/bin/bash
# Clang/LLVM versions from toolset.json (clang, lldb, lld, clang-format,
# clang-tidy), from the Ubuntu 24.04 archive; .clang.default_version becomes
# `clang`, `clang++`, `clang-format`, … (upstream: install-clang.sh).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

mapfile -t versions < <(get_toolset_value '.clang.versions[]')
default=$(get_toolset_value '.clang.default_version')

packages=()
for v in "${versions[@]}"; do
    packages+=("clang-${v}" "lldb-${v}" "lld-${v}" "clang-format-${v}" "clang-tidy-${v}")
done
echo "Installing ${packages[*]}"
apt-get install -y --no-install-recommends "${packages[@]}"

echo "Making Clang ${default} the default"
for tool in clang clang++ clang-format clang-tidy run-clang-tidy; do
    update-alternatives --install "/usr/bin/${tool}" "${tool}" "/usr/bin/${tool}-${default}" 100
done
clang --version
