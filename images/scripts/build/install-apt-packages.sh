#!/bin/bash
# Install the hosted image's apt packages: .apt.vital_packages,
# .apt.common_packages and .apt.cmd_packages from toolset.json
# (upstream: install-apt-vital.sh and install-apt-common.sh). Names that are
# virtual on noble are replaced by .pins.apt_substitutes.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

# shellcheck disable=SC2016  # jq variables, not shell
mapfile -t packages < <(get_toolset_value '(.pins.apt_substitutes // {}) as $sub | (.apt.vital_packages[], .apt.common_packages[], .apt.cmd_packages[]) | $sub[.] // .')
echo "Installing ${#packages[@]} packages: ${packages[*]}"
apt-get install -y --no-install-recommends "${packages[@]}"
