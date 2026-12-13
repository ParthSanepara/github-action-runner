#!/bin/bash
# Configure apt as on GitHub-hosted runners (upstream: configure-apt.sh).
# Container version: no systemd timers to stop, no apt mirror list.
set -euo pipefail

# Fail over quickly on a stalled mirror. The leaf name sorts after every NN-*
# file, so these values win.
cat > /etc/apt/apt.conf.d/zz-retries <<'EOF'
Acquire::Retries "3";
Acquire::http::Timeout "30";
Acquire::https::Timeout "30";
EOF

# Jobs may run `sudo apt-get install foo` without -y, as on hosted runners.
echo 'APT::Get::Assume-Yes "true";' > /etc/apt/apt.conf.d/90assumeyes

# Take phased updates at once, so every build gets the same package versions.
echo 'APT::Get::Always-Include-Phased-Updates "true";' > /etc/apt/apt.conf.d/99-phased-updates

# AppStream (desktop catalogue) metadata has no CI use; skip it in apt-get update.
echo 'Acquire::IndexTargets::deb::DEP-11::DefaultEnabled "false";' > /etc/apt/apt.conf.d/90-index-targets

# Work around proxies that break pipelining or cache headers.
cat > /etc/apt/apt.conf.d/99bad_proxy <<'EOF'
Acquire::http::Pipeline-Depth 0;
Acquire::http::No-Cache true;
Acquire::https::Pipeline-Depth 0;
Acquire::https::No-Cache true;
Acquire::BrokenProxy    true;
EOF

apt-get update
