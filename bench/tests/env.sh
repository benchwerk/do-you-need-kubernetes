#!/usr/bin/env bash
# Record what is installed on this machine (runs ON the machine under test); prints one JSON object.
# Called by tests/lib.sh at the start of every test session; saved as env-<host>.json beside the results.
set -uo pipefail
v() { "$@" 2>/dev/null | head -1 | tr -d '"' ; }
images=""
if command -v docker >/dev/null; then images=$(sudo docker images --digests --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Digest}}' 2>/dev/null | tr '\n' ';'); fi
if command -v k3s >/dev/null; then images=$(sudo k3s ctr -n k8s.io images ls -q 2>/dev/null | grep -v sha256 | tr '\n' ';'); fi
if command -v kubeadm >/dev/null; then images=$(sudo ctr -n k8s.io images ls -q 2>/dev/null | grep -v sha256 | tr '\n' ';'); fi
cat <<EOF
{"host":"$(hostname)","date":"$(date -u +%FT%TZ)","kernel":"$(uname -r)","os":"$(. /etc/os-release; echo "$PRETTY_NAME")",
 "nproc":$(nproc),"mem_total_kb":$(awk '/MemTotal/{print $2}' /proc/meminfo),"cgroup":"$(stat -fc %T /sys/fs/cgroup)",
 "swap_kb":$(awk '/SwapTotal/{print $2}' /proc/meminfo),
 "cpu":"$(awk -F': ' '/model name/{print $2; exit}' /proc/cpuinfo)",
 "docker":"$(v sudo docker version --format '{{.Server.Version}}')","compose":"$(v sudo docker compose version --short)",
 "docker_rollout":"$(v sudo docker rollout --version)",
 "k3s":"$(v k3s --version)","kubeadm":"$(v kubeadm version -o short)","kubelet":"$(v kubelet --version)",
 "containerd":"$(v containerd --version)","k3s_exec":"$(v grep -o 'server.*' /etc/systemd/system/k3s.service)",
 "images":"$images"}
EOF
