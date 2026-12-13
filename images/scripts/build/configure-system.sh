#!/bin/bash
# System settings from the hosted image that make sense in a container
# (upstream: configure-environment.sh). The rest of that script needs systemd,
# sysctl, udev or a VM. Environment variables (LANG, ACCEPT_EULA) are set with
# ENV in the Dockerfile, because jobs don't read /etc/environment.
set -euo pipefail

# en_US.UTF-8 for tools that ask for it by name (C.UTF-8 is built in).
sed -i 's/^# *\(en_US.UTF-8 UTF-8\)/\1/' /etc/locale.gen
locale-gen
update-locale LANG=C.UTF-8
