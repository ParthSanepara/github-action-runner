#!/bin/bash
# Julia .pins.julia.version (the software report's) into
# /usr/local/julia<version>, linked as /usr/bin/julia (upstream:
# install-julia.sh, newest release from versions.json). SHA-256 as published
# in julialang's versions.json.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.julia.version')
archive=$(download_with_retry "https://julialang-s3.julialang.org/bin/linux/x64/${version%.*}/julia-${version}-linux-x86_64.tar.gz")
verify_sha256 "${archive}" "$(get_toolset_value '.pins.julia.sha256')"
mkdir -p "/usr/local/julia${version}"
tar -xzf "${archive}" -C "/usr/local/julia${version}" --strip-components=1
rm -f "${archive}"
ln -sf "/usr/local/julia${version}/bin/julia" /usr/bin/julia
julia --version
