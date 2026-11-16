#!/usr/bin/env bash
# Shared helpers for the tests. Sourced on x86-vm-c; everything on the machines under test happens over SSH.
set -euo pipefail
BENCH=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
source "$BENCH/versions.env"
SSH="ssh -o ConnectTimeout=3 -o StrictHostKeyChecking=accept-new"
RUNS=${RUNS:-5}
HOSTS=("$VM_A")    # tests on two machines set HOSTS=("$VM_A" "$VM_B")

on() { local host=$1; shift; $SSH "bench@$host" "$@"; }          # run a command on a machine under test
now() { date +%s.%N; }
drop_ssh() { rm -f ~/.ssh/cm/*"$1"*; }    # after a hard reset or power cut: never reuse the dead connection
log() { echo "[$(date +%T)] $*" >&2; }

# results/<YYYY-MM-DD>_<machine>_<experiment>/ (naming_convention.md); machine x86-vm-a, or x86-vm-ab for two
resdir() {  # resdir <machine> <experiment>
    local d="$HOME/bw/results/$(date +%F)_$1_$2${TRIAL:+-trial}"   # TRIAL=1 for trial runs
    if [ -e "$d" ]; then log "$d exists: move it away first (results are never appended to)"; exit 1; fi
    mkdir -p "$d"
    for h in "${HOSTS[@]}"; do on "$h" "bash ~/bench/tests/env.sh" > "$d/env-$h.json" || true; done
    cp "$HOME/bw/images/images.json" "$d/" 2>/dev/null || true
    (cd "$BENCH" && find . -type f \( -name '*.sh' -o -name '*.py' -o -name '*.yaml' -o -name '*.env' -o -name Dockerfile \) \
        -exec sha256sum {} + | sort -k2) > "$d/harness.sha256"
    echo "$d"
}

url() {  # url <setup> [machine]: where the client sends requests
    case $1 in
        compose) echo "http://${2:-$VM_A}:8080/" ;;
        *) echo "http://$VM_A:30080/" ;;     # NodePort on x86-vm-a (the machine that stays up in T6)
    esac
}

compose_cmd() {  # compose_cmd <host> <dir> <args...>
    local host=$1 dir=$2; shift 2
    on "$host" "cd ~/bench/configs/compose/$dir && APP_TAG=${APP_TAG:-v1} COMPOSE_PROJECT_NAME=bench VM_A=$VM_A sudo -E docker compose --env-file ~/bench/versions.env $*"
}

kapply() {  # kapply <file>: apply a manifest with versions.env values filled in
    (set -a; source "$BENCH/versions.env"; envsubst '$POSTGRES_IMAGE' < "$1") | kubectl apply -f - >/dev/null
}

deploy() {  # deploy <setup> <tier>: start db + app v1 on x86-vm-a, wait until it answers
    local setup=$1 tier=$2
    case $setup in
        compose) compose_cmd "$VM_A" "$tier" "up -d" >/dev/null ;;
        *) kapply "$BENCH/configs/k8s/db.yaml"
           kubectl -n bench rollout status deploy/db --timeout 300s >/dev/null
           kubectl apply -f "$BENCH/configs/k8s/$tier/app.yaml" >/dev/null
           kubectl -n bench rollout status deploy/app --timeout 300s >/dev/null ;;
    esac
    python3 "$BENCH/tests/client.py" wait "$(url "$setup")" --seconds 300
}

undeploy() {  # undeploy <setup> <tier>
    case $1 in
        compose) compose_cmd "$VM_A" "$2" "down -v --remove-orphans" >/dev/null 2>&1 || true
                 compose_cmd "$VM_A" remote-db "down -v --remove-orphans" >/dev/null 2>&1 || true ;;
        *) kubectl delete ns bench --wait=true --timeout 300s >/dev/null 2>&1 || true
           on "$VM_A" "sudo rm -rf /var/lib/bw-pg" ;;
    esac
}

set_version() {  # set_version <setup> <tier> <v1|v2>: the update under test
    local setup=$1 tier=$2 v=$3
    case "$setup/$tier" in
        compose/default) APP_TAG=$v compose_cmd "$VM_A" default "up -d" >/dev/null 2>&1 ;;
        compose/best) on "$VM_A" "cd ~/bench/configs/compose/best && COMPOSE_PROJECT_NAME=bench APP_TAG=$v sudo -E docker rollout \
                         -f compose.yaml --env-file ~/bench/versions.env --pre-stop-hook 'touch /tmp/drain && sleep 5' app" >&2 ;;   # docker-rollout v0.12 has no -p: project from COMPOSE_PROJECT_NAME
        *) kubectl -n bench set image deploy/app "app=bw/app:$v" >/dev/null
           kubectl -n bench rollout status deploy/app --timeout 300s >/dev/null ;;
    esac
}

wait_ssh() {  # wait_ssh <host> [seconds]
    local end=$(( $(date +%s) + ${2:-300} ))
    until on "$1" true 2>/dev/null; do [ "$(date +%s)" -lt "$end" ] || return 1; sleep 1; done
}

wait_platform() {  # wait_platform <setup>: the platform itself is up (not the app); k8s: every node Ready
    local end=$(( $(date +%s) + 600 ))
    case $1 in
        compose) until on "$VM_A" "sudo docker info >/dev/null 2>&1"; do sleep 1; [ "$(date +%s)" -lt "$end" ] || return 1; done ;;
        *) until kubectl get nodes --no-headers 2>/dev/null | awk '{n++} $2!="Ready"{b=1} END{exit (n==0||b)}' && \
                 [ -z "$(kubectl get pods -A --no-headers 2>/dev/null | grep -v -E 'Running|Completed')" ]; do
               sleep 2; [ "$(date +%s)" -lt "$end" ] || return 1; done ;;
    esac
}
