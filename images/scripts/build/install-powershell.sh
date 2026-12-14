#!/bin/bash
# PowerShell .pins.powershell.version (the .deb from its GitHub release,
# SHA-256 checked; hosted installs the same package from Microsoft's apt repo)
# and the toolset's .powershellModules at exact versions (.versions, else
# .pins.powershell_modules) for all users (upstream: install-powershell.sh,
# Install-PowerShellModules.ps1). PowerShellGet checks the modules' catalog
# signatures; their versions, and Microsoft.Graph's submodules, are exact.
set -euo pipefail
# shellcheck source=../helpers/install.sh
source "${IMAGE_FOLDER:-/imagegeneration}/scripts/helpers/install.sh"

version=$(get_toolset_value '.pins.powershell.version')
if [[ "${version}" != "$(get_toolset_value '.pwsh.version')".* ]]; then
    echo "pins.powershell.version ${version} is not PowerShell $(get_toolset_value '.pwsh.version') (.pwsh.version)" >&2
    exit 1
fi
deb=$(download_with_retry "https://github.com/PowerShell/PowerShell/releases/download/v${version}/powershell_${version}-1.deb_amd64.deb")
verify_sha256 "${deb}" "$(get_toolset_value '.pins.powershell.sha256')"
apt-get install -y --no-install-recommends "${deb}"
rm -f "${deb}"
pwsh --version

# name<TAB>version for every module.
modules=$(jq -r '.pins.powershell_modules as $p | .powershellModules[]
    | "\(.name)\t\((.versions // [])[0] // $p[.name] // error("no version for \(.name)"))"' "${TOOLSET}")
while IFS=$'\t' read -r name module_version; do
    echo "=== ${name} ${module_version}"
    pwsh -NoProfile -NonInteractive -Command "
        \$ErrorActionPreference = 'Stop'; \$ProgressPreference = 'SilentlyContinue'
        Set-PSRepository -Name PSGallery -InstallationPolicy Trusted
        Install-Module -Name '${name}' -RequiredVersion '${module_version}' -Scope AllUsers -Force
        Get-Module -ListAvailable -Name '${name}' | Select-Object -First 1 Name, Version | Format-Table -HideTableHeaders"
done <<<"${modules}"
