#!/bin/bash
# Install the hosted image's apt packages: .apt.vital_packages,
# .apt.common_packages and .apt.cmd_packages from toolset.json
# (upstream: install-apt-vital.sh and install-apt-common.sh).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

mapfile -t packages < <(get_toolset_value '.apt.vital_packages[], .apt.common_packages[], .apt.cmd_packages[]')
echo "Installing ${#packages[@]} packages: ${packages[*]}"
apt-get install -y --no-install-recommends "${packages[@]}"
