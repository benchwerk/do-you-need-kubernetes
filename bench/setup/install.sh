#!/usr/bin/env bash
# Install one setup on the machines under test, driven from x86-vm-c over SSH. Run on x86-vm-c after restoring the
# "clean" checkpoint on x86-vm-a and x86-vm-b:
#   bash setup/install.sh compose 1node|2node
#   bash setup/install.sh k3s     1node|2node
#   bash setup/install.sh kubeadm 1node|2node
# Then checkpoint on the host: .\hyperv.ps1 checkpoint -Name <setup>-<nodes>
# For 1node, x86-vm-b is not touched (keep it off during one-machine tests).
set -euo pipefail
cd "$(dirname "$0")/.."
source versions.env
setup=${1:?compose, k3s or kubeadm}
nodes=${2:?1node or 2node}
SSH="ssh -o StrictHostKeyChecking=accept-new"
rm -f ~/.ssh/cm/*   # the machines were just restored: never reuse an old connection

push() {  # copy the harness and the images to a machine
    local host=$1
    $SSH "bench@$host" "rm -rf ~/bench /tmp/bw-images && mkdir -p /tmp/bw-images"
    scp -q -r . "bench@$host:bench"
    scp -q ~/bw/images/*.tar ~/bw/images/SHA256SUMS "bench@$host:/tmp/bw-images/"
}

hosts=("$VM_A"); if [ "$nodes" = 2node ]; then hosts+=("$VM_B"); fi
for h in "${hosts[@]}"; do push "$h"; done

case $setup in
    compose)
        for h in "${hosts[@]}"; do $SSH "bench@$h" "sudo bash bench/setup/install_compose.sh --rollout && sudo bash bench/setup/load_images.sh compose"; done ;;
    k3s)
        $SSH "bench@$VM_A" "sudo bash bench/setup/install_k3s.sh server && sudo bash bench/setup/load_images.sh k3s"
        if [ "$nodes" = 2node ]; then
            token=$($SSH "bench@$VM_A" "sudo cat /var/lib/rancher/k3s/server/node-token")
            $SSH "bench@$VM_B" "sudo bash bench/setup/install_k3s.sh agent '$token' && sudo bash bench/setup/load_images.sh k3s"
        fi ;;
    kubeadm)
        $SSH "bench@$VM_A" "sudo bash bench/setup/install_kubeadm.sh init $nodes && sudo bash bench/setup/load_images.sh kubeadm"
        if [ "$nodes" = 2node ]; then
            join=$($SSH "bench@$VM_A" "cat ~/join-command.txt")
            $SSH "bench@$VM_B" "sudo bash bench/setup/install_kubeadm.sh join '$join' && sudo bash bench/setup/load_images.sh kubeadm"
        fi ;;
esac

# the client gets the kubeconfig (k3s: server address rewritten from 127.0.0.1)
if [ "$setup" != compose ]; then
    mkdir -p ~/.kube
    if [ "$setup" = k3s ]; then
        $SSH "bench@$VM_A" "cat /etc/rancher/k3s/k3s.yaml" | sed "s/127.0.0.1/$VM_A/" > ~/.kube/config
    else
        $SSH "bench@$VM_A" "cat ~/.kube/config" > ~/.kube/config
    fi
    cp ~/.kube/config ~/.kube/$setup-$nodes.yaml   # tests on this checkpoint: cp ~/.kube/<setup>-<nodes>.yaml ~/.kube/config
    kubectl get nodes -o wide
fi
# let everything settle, then the machines are ready to checkpoint
sleep 60
for h in "${hosts[@]}"; do $SSH "bench@$h" "sudo sync"; done
echo "installed $setup ($nodes). Now on the host: .\\hyperv.ps1 checkpoint -Name $setup-$nodes"
