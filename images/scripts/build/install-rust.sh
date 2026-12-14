#!/bin/bash
# Rust .pins.rust.version (the toolchain hosted ships) with rustfmt and
# clippy, installed by rustup-init .pins.rustup.version (SHA-256 checked;
# rustup checks every toolchain component against the channel manifest).
# RUSTUP_HOME / CARGO_HOME (/usr/share/rust/.rustup, .cargo) come from the
# Dockerfile and are owned by runner, so jobs can add toolchains and crates
# (not on root's PATH). Upstream: install-rust.sh (curl | sh, stable, into
# /etc/skel, copied to every new user).
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

rustup_version=$(get_toolset_value '.pins.rustup.version')
init=$(download_with_retry "https://static.rust-lang.org/rustup/archive/${rustup_version}/x86_64-unknown-linux-gnu/rustup-init")
verify_sha256 "${init}" "$(get_toolset_value '.pins.rustup.sha256')"
chmod +x "${init}"
"${init}" -y --no-modify-path --profile minimal \
    --default-toolchain "$(get_toolset_value '.pins.rust.version')" --component rustfmt,clippy
rm -f "${init}"
rm -rf "${CARGO_HOME:?}/registry/"*
chown -R runner:runner /usr/share/rust

rustup --version
rustc --version
cargo --version
cargo fmt --version
cargo clippy --version
