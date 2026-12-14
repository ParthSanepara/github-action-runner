#!/bin/bash
# run-group.sh: runs the scripts of the layer group mounted at IMAGE_FOLDER
# (see images/scripts/make-groups.sh), in the order of its scripts.txt.
set -euo pipefail
IMAGE_FOLDER="${IMAGE_FOLDER:-/imagegeneration}"
while read -r script; do
    echo "=== ${script}"
    bash "${IMAGE_FOLDER}/scripts/build/${script}.sh"
done <"${IMAGE_FOLDER}/scripts.txt"
