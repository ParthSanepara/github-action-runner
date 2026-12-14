#!/bin/bash
# Node.js .node.default (pinned to .pins.node.version, SHA-256 checked) from
# nodejs.org into /usr/local, then the npm tools of .node_modules plus
# Bazelisk (upstream: install-nodejs.sh, install-bazel.sh).
#
# Differences from upstream:
# - Node comes from the official tarball, not the `n` script from master.
# - The npm tools are installed from images/locks/npm (package-lock.json:
#   every package pinned with its integrity hash) with `npm ci` into
#   /usr/local/lib/npm-tools, and their commands are linked into
#   /usr/local/bin. Upstream runs `npm install -g` with floating versions.
# - /usr/local is not made world-writable (upstream: chmod 777): root's PATH
#   contains /usr/local/bin. Jobs' `npm install -g` goes to ~/.local instead
#   (NPM_CONFIG_PREFIX in the Dockerfile).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

major=$(get_toolset_value '.node.default')
version=$(get_toolset_value '.pins.node.version')
sha256=$(get_toolset_value '.pins.node.sha256')
if [[ "${version%%.*}" != "${major}" ]]; then
    echo "pins.node.version ${version} is not Node ${major} (.node.default)" >&2
    exit 1
fi

archive=$(download_with_retry "https://nodejs.org/dist/v${version}/node-v${version}-linux-x64.tar.xz")
verify_sha256 "${archive}" "${sha256}"
tar -xJf "${archive}" -C /usr/local --strip-components=1 --no-same-owner \
    "node-v${version}-linux-x64/bin" "node-v${version}-linux-x64/include" \
    "node-v${version}-linux-x64/lib" "node-v${version}-linux-x64/share"
rm -f "${archive}"
node --version
npm --version

tools=/usr/local/lib/npm-tools
install -d "${tools}"
cp "${IMAGE_FOLDER:-/imagegeneration}/locks/npm/package.json" "${IMAGE_FOLDER:-/imagegeneration}/locks/npm/package-lock.json" "${tools}/"
npm ci --prefix "${tools}" --no-audit --no-fund --omit=dev
npm cache clean --force

# Every command of the toolset's modules, plus bazel/bazelisk.
for cmd in $(get_toolset_value '.node_modules[].command') bazel bazelisk; do
    if [[ ! -e "${tools}/node_modules/.bin/${cmd}" ]]; then
        echo "npm tools: no command ${cmd}" >&2
        exit 1
    fi
    ln -sf "../lib/npm-tools/node_modules/.bin/${cmd}" "/usr/local/bin/${cmd}"
done
