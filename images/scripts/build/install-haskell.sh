#!/bin/bash
# Haskell: GHCup, GHC, Cabal and Stack at the software report's versions, in
# /usr/local/.ghcup (GHCUP_INSTALL_BASE_PREFIX=/usr/local, bin on PATH, as on
# hosted). Upstream runs get-ghcup.haskell.org and get.haskellstack.org
# (curl | sh) and takes the newest versions. Here:
#   - the ghcup binary is pinned by SHA-256 (.pins.ghcup);
#   - ghcup reads its download metadata from ghcup-metadata at a pinned
#     commit (.pins.ghcup.metadata_*, checked by SHA-256) and verifies every
#     download against the SHA-256 in it;
#   - Stack comes from ghcup too, so it is in ~ghcup/bin, not /usr/local/bin.
# Owned by runner (hosted makes it world-writable), so jobs can add versions.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

export GHCUP_INSTALL_BASE_PREFIX=/usr/local BOOTSTRAP_HASKELL_NONINTERACTIVE=1
ghcup_dir=/usr/local/.ghcup
mkdir -p "${ghcup_dir}/bin"

version=$(get_toolset_value '.pins.ghcup.version')
ghcup=$(download_with_retry "https://downloads.haskell.org/~ghcup/${version}/x86_64-linux-ghcup-${version}")
verify_sha256 "${ghcup}" "$(get_toolset_value '.pins.ghcup.sha256')"
install -m 0755 "${ghcup}" "${ghcup_dir}/bin/ghcup"
rm -f "${ghcup}"

metadata=$(download_with_retry \
    "https://raw.githubusercontent.com/haskell/ghcup-metadata/$(get_toolset_value '.pins.ghcup.metadata_commit')/ghcup-0.0.9.yaml" \
    /tmp/ghcup-0.0.9.yaml)
verify_sha256 "${metadata}" "$(get_toolset_value '.pins.ghcup.metadata_sha256')"

g() { "${ghcup_dir}/bin/ghcup" --url-source="file://${metadata}" --no-verbose "$@"; }
ghc=$(get_toolset_value '.pins.haskell.ghc')
cabal=$(get_toolset_value '.pins.haskell.cabal')
stack=$(get_toolset_value '.pins.haskell.stack')
g install ghc "${ghc}" --set
g install cabal "${cabal}" --set
g install stack "${stack}" --set
rm -f "${metadata}"
rm -rf "${ghcup_dir}/cache" "${ghcup_dir}/tmp" "${ghcup_dir}/logs" "${ghcup_dir}/trash"
chown -R runner:runner "${ghcup_dir}"

"${ghcup_dir}/bin/ghcup" --version
"${ghcup_dir}/bin/ghc" --version
"${ghcup_dir}/bin/cabal" --version
"${ghcup_dir}/bin/stack" --version
