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

# No SSH host keys in the image: installing openssh-server (the hosted `ssh`
# package) generates them, and every container of a public image would share
# the same private keys. Hosted VMs generate their own at first boot; a job
# that starts sshd creates them with `sudo ssh-keygen -A`. Removed in this
# layer: deleting them in a later one would leave them in this layer.
rm -f /etc/ssh/ssh_host_*
