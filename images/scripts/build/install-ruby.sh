#!/bin/bash
# Ruby (noble's ruby-full, 3.2) and the toolset's .rubygems with their
# dependencies (upstream: install-ruby.sh). Each gem is downloaded at the
# version in images/locks/gems.txt, checked against its SHA-256 and installed
# without resolving dependencies, so nothing floats.
# The tool-cache Rubies (.toolcache "Ruby") belong to group G4.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

apt-get install -y --no-install-recommends ruby-full libz-dev libssl-dev

lock="${IMAGE_FOLDER:-/imagegeneration}/locks/gems.txt"
for gem in $(get_toolset_value '.rubygems[].name'); do
    grep -q "^${gem} " "${lock}" || { echo "${gem} is not in ${lock}" >&2; exit 1; }
done

dir=$(mktemp -d)
files=()
while read -r name version sha256; do
    [[ -z "${name}" || "${name}" == \#* ]] && continue
    file=$(download_with_retry "https://rubygems.org/downloads/${name}-${version}.gem" "${dir}/${name}-${version}.gem")
    verify_sha256 "${file}" "${sha256}" >/dev/null
    files+=("${file}")
done < "${lock}"
echo "Installing ${#files[@]} gems"
gem install --local --ignore-dependencies --no-document "${files[@]}"
rm -rf "${dir}"

ruby --version
gem list multi_json fastlane
