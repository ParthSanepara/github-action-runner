#!/bin/bash
# GCC (g++) and gfortran versions from toolset.json, from the Ubuntu 24.04
# archive (upstream: install-gcc-compilers.sh, install-gfortran.sh). The
# unversioned gcc/g++ (13) come from G1's vital packages.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

mapfile -t packages < <(get_toolset_value '.gcc.versions[], .gfortran.versions[]')
echo "Installing ${packages[*]} gfortran"
apt-get install -y --no-install-recommends "${packages[@]}" gfortran
