#!/usr/bin/env bash
# Install k3s (pinned, versions.env), as shipped: bundled Traefik, CoreDNS, metrics-server, local-path stay on.
# Run as root on the target VM:
#   sudo bash install_k3s.sh server                 # x86-vm-a (single node, or the server of two)
#   sudo bash install_k3s.sh agent <token>          # x86-vm-b joins x86-vm-a (token: /var/lib/rancher/k3s/server/node-token)
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
role=${1:?server or agent}

curl -fsSL https://get.k3s.io -o /tmp/k3s-install.sh
export INSTALL_K3S_VERSION="$K3S_VERSION"
if [ "$role" = server ]; then
    # kubeconfig readable by the bench user; node IP fixed on the bench network
    INSTALL_K3S_EXEC="server --write-kubeconfig-mode 644 --node-ip $VM_A" sh /tmp/k3s-install.sh
    for i in $(seq 300); do if k3s kubectl get node x86-vm-a 2>/dev/null | grep -q " Ready"; then break; fi; sleep 2; done
    k3s kubectl wait --for=condition=Ready node/x86-vm-a --timeout=60s
    # bench workloads may prefer x86-vm-b when it exists (T6); harmless on one node
    k3s kubectl taint node x86-vm-a bench/prefer-b=true:PreferNoSchedule --overwrite
    ln -sf /usr/local/bin/k3s /usr/local/bin/kubectl || true
else
    token=${2:?token}
    K3S_URL="https://$VM_A:6443" K3S_TOKEN="$token" INSTALL_K3S_EXEC="agent --node-ip $VM_B" sh /tmp/k3s-install.sh
fi
k3s --version | head -1
