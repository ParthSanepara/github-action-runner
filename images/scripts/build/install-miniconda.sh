#!/bin/bash
# Miniconda .pins.miniconda.version (the software report's) into
# /usr/share/miniconda (CONDA), conda linked as /usr/bin/conda (upstream:
# install-miniconda.sh, Miniconda3-latest). The installer is the build that
# was "latest" when the hosted image was made (.pins.miniconda.installer),
# checked against the SHA-256 Anaconda publishes, and run in batch mode.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

installer=$(download_with_retry "https://repo.anaconda.com/miniconda/$(get_toolset_value '.pins.miniconda.installer')")
verify_sha256 "${installer}" "$(get_toolset_value '.pins.miniconda.sha256')"
bash "${installer}" -b -p /usr/share/miniconda
rm -f "${installer}"
/usr/share/miniconda/bin/conda clean -afy >/dev/null
ln -sf /usr/share/miniconda/bin/conda /usr/bin/conda
conda --version
