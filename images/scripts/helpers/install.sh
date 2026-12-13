#!/bin/bash
# Helpers for the image's install scripts, adapted from actions/runner-images
# (images/ubuntu/scripts/helpers/install.sh, MIT, see images/LICENSE.runner-images).
#
# Differences from upstream: nothing is resolved as "latest" at build time.
# Every download is pinned in toolset.json (version + SHA-256) and fails the
# build on a mismatch; retries are fewer (a CI build should fail fast).
#
# Sourced by the scripts in ../build; IMAGE_FOLDER is where images/ is mounted.

IMAGE_FOLDER="${IMAGE_FOLDER:-/imagegeneration}"
TOOLSET="${IMAGE_FOLDER}/toolset.json"

# get_toolset_value <jq query>: a value (or one per line for arrays) from toolset.json.
get_toolset_value() {
    jq -r "$1" "${TOOLSET}"
}

# download_with_retry <url> [path]: downloads to path (default /tmp/<basename>),
# prints the path. Retries network errors and non-200 answers 5 times.
download_with_retry() {
    local url=$1
    local path=${2:-/tmp/$(basename "$1")}
    local code retries
    for ((retries = 5; retries > 0; retries--)); do
        if code=$(curl -sSL --proto '=https' -o "${path}" -w '%{http_code}' "${url}") && [[ "${code}" == 200 ]]; then
            echo "${path}"
            return 0
        fi
        echo "Download of ${url} failed (HTTP ${code:-none}); ${retries} attempts left" >&2
        sleep 10
    done
    echo "Giving up on ${url}" >&2
    return 1
}

# verify_sha256 <file> <expected sha256>: fails the build on a mismatch.
verify_sha256() {
    local actual
    actual=$(sha256sum "$1" | cut -d' ' -f1)
    if [[ "${actual}" != "$2" ]]; then
        echo "Checksum mismatch for $1: got ${actual}, expected $2" >&2
        return 1
    fi
    echo "Checksum OK: $(basename "$1")"
}

# check_gpg_fingerprint <key file> <expected fingerprint>: the first primary key
# in the file must have this fingerprint (a rotated key fails the build).
check_gpg_fingerprint() {
    local actual
    actual=$(gpg --show-keys --with-colons "$1" 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
    if [[ "${actual}" != "$2" ]]; then
        echo "Unexpected signing key in $1: ${actual:-none} (expected $2)" >&2
        return 1
    fi
}
