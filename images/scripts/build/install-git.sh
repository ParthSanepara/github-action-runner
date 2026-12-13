#!/bin/bash
# Git from the Git maintainers' stable PPA (ppa:git-core/ppa), as on hosted
# runners, plus git-ftp (upstream: install-git.sh). The PPA's signing key is
# checked against the fingerprint in toolset.json, and the PPA is removed
# after the install, so jobs' `apt-get update` doesn't use it.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

fingerprint=$(get_toolset_value '.pins.git_core_ppa.fingerprint')
keyring=/etc/apt/keyrings/git-core-ppa.gpg
list=/etc/apt/sources.list.d/git-core-ppa.list

install -m 0755 -d /etc/apt/keyrings
download_with_retry "https://keyserver.ubuntu.com/pks/lookup?op=get&options=mr&search=0x${fingerprint}" /tmp/git-core-ppa.asc >/dev/null
check_gpg_fingerprint /tmp/git-core-ppa.asc "${fingerprint}"
gpg --dearmor < /tmp/git-core-ppa.asc > "${keyring}"
echo "deb [signed-by=${keyring}] https://ppa.launchpadcontent.net/git-core/ppa/ubuntu noble main" > "${list}"

apt-get update
apt-get install -y --no-install-recommends git git-ftp

rm -f "${list}" "${keyring}" /tmp/git-core-ppa.asc
apt-get update

# actions/checkout works in directories owned by another user (container
# jobs, mounted workspaces), as on hosted runners.
git config --system --add safe.directory '*'

# github.com's SSH host keys, pinned in toolset.json (from GitHub's published
# list, https://api.github.com/meta, checked against the fingerprints in
# GitHub's docs) rather than ssh-keyscan at build time, so
# `git clone git@github.com:...` works without a prompt.
get_toolset_value '.pins.github_ssh_host_keys[] | "github.com " + .' >> /etc/ssh/ssh_known_hosts

git --version
