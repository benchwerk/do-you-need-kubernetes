#!/usr/bin/env bash
# Install Docker Engine + Compose (pinned, versions.env). Run as root on the target VM:
#   sudo bash install_compose.sh [--rollout]
# --rollout also installs docker-rollout (best-effort tier).
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
cd "$(dirname "$0")/.."
source versions.env

install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
echo "deb [arch=amd64 signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
apt-get update -q
apt-get install -y -q "docker-ce=5:${DOCKER_VERSION}*" "docker-ce-cli=5:${DOCKER_VERSION}*" "containerd.io=${CONTAINERD_VERSION}*" \
    "docker-compose-plugin=${COMPOSE_VERSION}*"
apt-mark hold docker-ce docker-ce-cli containerd.io docker-compose-plugin
usermod -aG docker bench

if [ "${1:-}" = "--rollout" ]; then
    mkdir -p /usr/local/lib/docker/cli-plugins
    curl -fsSL "https://raw.githubusercontent.com/wowu/docker-rollout/${DOCKER_ROLLOUT_VERSION}/docker-rollout" \
        -o /usr/local/lib/docker/cli-plugins/docker-rollout
    chmod +x /usr/local/lib/docker/cli-plugins/docker-rollout
fi

systemctl enable --now docker
docker version --format 'docker {{.Server.Version}}'
docker compose version
