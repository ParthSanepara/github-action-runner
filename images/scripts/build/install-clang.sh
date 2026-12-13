#!/bin/bash
# Clang/LLVM versions from toolset.json (clang, lld, clang-format, clang-tidy),
# from the Ubuntu 24.04 archive; .clang.default_version becomes `clang`,
# `clang++`, `clang-format`, … (upstream: install-clang.sh).
#
# lldb only for the default version: python3-lldb-NN packages conflict with
# each other, so only one lldb can be installed. Upstream installs the
# versions one after another, default last, so the hosted image also ends up
# with the default's lldb only.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

mapfile -t versions < <(get_toolset_value '.clang.versions[]')
default=$(get_toolset_value '.clang.default_version')

packages=()
for v in "${versions[@]}"; do
    packages+=("clang-${v}" "lld-${v}" "clang-format-${v}" "clang-tidy-${v}")
done
packages+=("lldb-${default}")
echo "Installing ${packages[*]}"
apt-get install -y --no-install-recommends "${packages[@]}"

echo "Making Clang ${default} the default"
for tool in clang clang++ clang-format clang-tidy run-clang-tidy; do
    update-alternatives --install "/usr/bin/${tool}" "${tool}" "/usr/bin/${tool}-${default}" 100
done
clang --version
