#!/usr/bin/env bash
# Install upstream Kubernetes with kubeadm, containerd and Flannel (pinned, versions.env). Run as root:
#   sudo bash install_kubeadm.sh init 1node     # x86-vm-a alone
#   sudo bash install_kubeadm.sh init 2node     # x86-vm-a as control plane of two (b joins next)
#   sudo bash install_kubeadm.sh join "<kubeadm join command>"   # x86-vm-b
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
cd "$(dirname "$0")/.."
source versions.env
mode=${1:?init or join}

# containerd from Docker's repository, systemd cgroup driver (kubeadm default)
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
curl -fsSL "https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/Release.key" | gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes.gpg
echo "deb [signed-by=/etc/apt/keyrings/kubernetes.gpg] https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/ /" \
    > /etc/apt/sources.list.d/kubernetes.list
apt-get update -q
apt-get install -y -q "containerd.io=${CONTAINERD_VERSION}*" "kubelet=${K8S_VERSION}*" "kubeadm=${K8S_VERSION}*" "kubectl=${K8S_VERSION}*"
apt-mark hold containerd.io kubelet kubeadm kubectl
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl restart containerd
systemctl enable kubelet
# Flannel delegates to the standard CNI plugins (bridge, host-local, portmap) from kubernetes-cni, a dependency of
# the kubeadm package; stop here if they are missing rather than wait for a node that never becomes Ready
if [ ! -x /opt/cni/bin/bridge ] || [ ! -x /opt/cni/bin/host-local ]; then echo "CNI plugins missing in /opt/cni/bin"; exit 1; fi

if [ "$mode" = init ]; then
    nodes=${2:?1node or 2node}
    kubeadm init --kubernetes-version "v${K8S_VERSION}" --pod-network-cidr 10.244.0.0/16 \
        --apiserver-advertise-address "$VM_A" --node-name x86-vm-a
    mkdir -p /home/bench/.kube && cp /etc/kubernetes/admin.conf /home/bench/.kube/config && chown -R bench: /home/bench/.kube
    export KUBECONFIG=/etc/kubernetes/admin.conf
    kubectl apply -f "https://github.com/flannel-io/flannel/releases/download/${FLANNEL_VERSION}/kube-flannel.yml"
    kubectl wait --for=condition=Ready node/x86-vm-a --timeout=600s
    # Like k3s (whose server runs workloads by default): x86-vm-a may run workloads, but they prefer x86-vm-b when it
    # exists. Without this, kubeadm's control-plane taint would stop the app moving to x86-vm-a in T6, a difference
    # of setup rather than of the tools. Stated in methodology.md.
    kubectl taint node x86-vm-a node-role.kubernetes.io/control-plane:NoSchedule-
    kubectl taint node x86-vm-a bench/prefer-b=true:PreferNoSchedule --overwrite
    echo "nodes: $nodes"
    kubeadm token create --print-join-command > /home/bench/join-command.txt
    echo "join command: /home/bench/join-command.txt"
else
    eval "${2:?join command} --node-name x86-vm-b"
fi
# the node IP must be the bench network address (Hyper-V VMs have one NIC, so this holds; recorded in env.json)
kubeadm version -o short
