#!/usr/bin/env bash
# Prepare a freshly installed Ubuntu VM (x86-vm-a, -b or -c). Run as root once, before the "clean" checkpoint:
#   sudo bash common.sh
# Same steps on every machine, so the "clean" baseline is identical under every setup.
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive

# 1. no swap (Kubernetes requires it off; Compose gets the same machine)
swapoff -a
sed -i.bak -E '/\sswap\s/ s/^/#/' /etc/fstab
rm -f /swap.img

# 2. pure cgroup v2 (Kubernetes >= 1.35 refuses v1)
[ "$(stat -fc %T /sys/fs/cgroup)" = cgroup2fs ] || { echo "not cgroup v2"; exit 1; }

# 3. kernel settings Kubernetes needs, set on every machine for a like-for-like baseline
cat > /etc/modules-load.d/bench.conf <<EOF
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter
cat > /etc/sysctl.d/90-bench.conf <<EOF
net.bridge.bridge-nf-call-iptables = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward = 1
kernel.sysrq = 1
EOF
sysctl --system >/dev/null

# 4. stop background jobs that would add noise to idle measurements (same on every setup)
systemctl disable --now unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer \
    motd-news.timer man-db.timer fstrim.timer 2>/dev/null || true

# 5. tools used by the harness
apt-get update -q
apt-get install -y -q curl jq python3 gettext-base ca-certificates gnupg

# 6. the bench user may sudo without a password (the client drives the tests over SSH)
echo "bench ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/bench
chmod 440 /etc/sudoers.d/bench

echo "common setup done on $(hostname)"
