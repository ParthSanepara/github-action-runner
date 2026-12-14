#!/bin/bash
# .NET SDKs into /usr/share/dotnet and .NET tools for the runner
# (upstream: install-dotnetcore-sdk.sh).
#
# Upstream asks dotnet-install.sh for the newest SDK of every feature band of
# .dotnet.versions at build time. We install exactly the SDKs of the software
# report (.pins.dotnet_sdks), each tarball checked against the SHA-512 that
# Microsoft publishes in the channel's releases.json. The tools
# (.dotnet.tools) are NuGet packages pinned in .pins.dotnet_tools (version +
# SHA-512 of the .nupkg, as in nuget.org's catalog) and installed from a local
# folder, never from nuget.org directly.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_SKIP_FIRST_TIME_EXPERIENCE=1

# Runtime dependencies (libicu74 is in the base image already).
# https://learn.microsoft.com/en-us/dotnet/core/install/linux-ubuntu-decision#dependencies
apt-get install -y --no-install-recommends \
    ca-certificates libc6 libgcc-s1 libgssapi-krb5-2 liblttng-ust1 libssl3 libstdc++6 zlib1g

verify_sha512() {
    local actual
    actual=$(sha512sum "$1" | cut -d' ' -f1)
    if [[ "${actual}" != "$2" ]]; then
        echo "Checksum mismatch for $1: got ${actual}, expected $2" >&2
        return 1
    fi
    echo "Checksum OK: $(basename "$1")"
}

# Every pinned SDK must belong to a channel upstream installs, and every
# channel needs at least one SDK.
channels=$(get_toolset_value '.dotnet.versions[]')
sdks=$(get_toolset_value '.pins.dotnet_sdks | keys[]' | sort -V)
for sdk in ${sdks}; do
    grep -qx "${sdk%.*}" <<<"${channels}" || { echo "SDK ${sdk} is not in .dotnet.versions" >&2; exit 1; }
done
for channel in ${channels}; do
    grep -q "^${channel//./\\.}\." <<<"${sdks}" || { echo "No SDK pinned for .NET ${channel}" >&2; exit 1; }
done

# Oldest first: the SDKs share the dotnet host, so the newest one's
# `dotnet` command is the one left in place.
mkdir -p /usr/share/dotnet
for sdk in ${sdks}; do
    echo "Installing .NET SDK ${sdk}"
    archive=$(download_with_retry "https://builds.dotnet.microsoft.com/dotnet/Sdk/${sdk}/dotnet-sdk-${sdk}-linux-x64.tar.gz")
    verify_sha512 "${archive}" "$(get_toolset_value ".pins.dotnet_sdks[\"${sdk}\"].sha512")"
    tar -xzf "${archive}" -C /usr/share/dotnet
    rm -f "${archive}"
done
ln -sf /usr/share/dotnet/dotnet /usr/bin/dotnet

installed=$(dotnet --list-sdks | cut -d' ' -f1 | sort -V)
if [[ "${installed}" != "${sdks}" ]]; then
    echo "Installed SDKs differ from the pins:" >&2
    diff <(echo "${sdks}") <(echo "${installed}") >&2 || true
    exit 1
fi

# .NET tools into ~runner/.dotnet/tools (on PATH, as on hosted), from a
# local feed holding only the verified packages.
tool_path=/home/runner/.dotnet/tools
feed=$(mktemp -d)
cat >"${feed}/nuget.config" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources>
    <clear />
    <add key="local" value="${feed}/packages" />
  </packageSources>
</configuration>
EOF
mkdir -p "${feed}/packages"
for tool in $(get_toolset_value '.dotnet.tools[].name'); do
    version=$(get_toolset_value ".pins.dotnet_tools[\"${tool}\"].version")
    package="${feed}/packages/${tool}.${version}.nupkg"
    download_with_retry "https://api.nuget.org/v3-flatcontainer/${tool}/${version}/${tool}.${version}.nupkg" "${package}" >/dev/null
    verify_sha512 "${package}" "$(get_toolset_value ".pins.dotnet_tools[\"${tool}\"].sha512")"
    echo "Installing dotnet tool ${tool} ${version}"
    dotnet tool install "${tool}" --version "${version}" --tool-path "${tool_path}" \
        --configfile "${feed}/nuget.config"
done
chown -R runner:runner /home/runner/.dotnet
rm -rf "${feed}" /root/.dotnet /root/.nuget /root/.local/share/NuGet /tmp/NuGetScratch*

dotnet --list-sdks
"${tool_path}/nbgv" --version
