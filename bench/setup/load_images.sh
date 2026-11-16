#!/usr/bin/env bash
# Load the image tar files into the container runtime of this machine. Run as root on x86-vm-a / -b after installing
# a setup (tars copied to /tmp/bw-images by setup/install.sh):
#   sudo bash load_images.sh compose|k3s|kubeadm
set -euo pipefail
setup=${1:?compose, k3s or kubeadm}
cd /tmp/bw-images
sha256sum -c SHA256SUMS
for t in app.tar postgres.tar traefik.tar; do
    case $setup in
        compose) docker load -q -i "$t" ;;
        k3s) k3s ctr -n k8s.io images import "$t" ;;
        kubeadm) ctr -n k8s.io images import "$t" ;;
    esac
done
echo "images loaded ($setup)"
