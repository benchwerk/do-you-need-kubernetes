#!/usr/bin/env bash
# Prepare x86-vm-c, the client (after common.sh). Run as the bench user on x86-vm-c:
#   bash setup/client.sh
# Docker (only to build the images once), kubectl (pinned to the Kubernetes version under test), an SSH key for the
# machines under test, and SSH connection reuse so a command reaches a machine in milliseconds.
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env

sudo bash setup/install_compose.sh
curl -fsSLo /tmp/kubectl "https://dl.k8s.io/release/v${K8S_VERSION}/bin/linux/amd64/kubectl"
curl -fsSL "https://dl.k8s.io/release/v${K8S_VERSION}/bin/linux/amd64/kubectl.sha256" | awk '{print $1"  /tmp/kubectl"}' | sha256sum -c
sudo install -m 0755 /tmp/kubectl /usr/local/bin/kubectl

[ -f ~/.ssh/id_ed25519 ] || ssh-keygen -t ed25519 -N "" -f ~/.ssh/id_ed25519   # the cloud-init seed normally provides it
mkdir -p ~/.ssh/cm
cat > ~/.ssh/config <<EOF
Host $VM_A $VM_B
    User bench
    ControlMaster auto
    ControlPath ~/.ssh/cm/%r@%h:%p
    ControlPersist 30m
    ServerAliveInterval 2
    ServerAliveCountMax 2
EOF
chmod 600 ~/.ssh/config
for h in "$VM_A" "$VM_B"; do ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new "bench@$h" hostname; done
