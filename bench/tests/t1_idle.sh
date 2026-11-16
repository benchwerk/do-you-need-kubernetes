#!/usr/bin/env bash
# T1 idle cost. On x86-vm-c:  bash tests/t1_idle.sh <none|compose|k3s|kubeadm> <platform|app>
#   none      the clean OS (restore the "clean" checkpoint first): the baseline subtracted from every setup
#   platform  the setup installed and running, no app
#   app       the app (default tier) deployed, no traffic
# Each run: clean reboot of x86-vm-a, wait until the platform (and app) is up, settle SETTLE s, sample SAMPLE s.
source "$(dirname "$0")/lib.sh"
setup=${1:?none, compose, k3s or kubeadm}
phase=${2:?platform or app}
SETTLE=${SETTLE:-300}
SAMPLE=${SAMPLE:-300}

if [ "$setup" != none ]; then
    if [ "$phase" = app ]; then deploy "$setup" default >/dev/null; else undeploy "$setup" default; fi
fi
d=$(resdir x86-vm-a "$setup-t1-$phase")
log "T1 $setup $phase -> $d"
for ((r = 1; r <= RUNS; r++)); do
    on "$VM_A" "sudo systemctl reboot" || true
    sleep 15
    wait_ssh "$VM_A" 600
    t_up=$(now)
    if [ "$setup" != none ]; then wait_platform "$setup"; fi
    if [ "$phase" = app ]; then python3 "$BENCH/tests/client.py" wait "$(url "$setup")" --seconds 600; fi
    t_ready=$(now)
    log "run $r: up, settling ${SETTLE}s"
    sleep "$SETTLE"
    on "$VM_A" "bash ~/bench/tests/sample.sh $SAMPLE" > "$d/run$r.jsonl"
    printf '{"run":%s,"t_ssh_up":%s,"t_ready":%s,"settle_s":%s,"sample_s":%s}\n' "$r" "$t_up" "$t_ready" "$SETTLE" "$SAMPLE" >> "$d/runs.jsonl"
done
log "T1 done: $d"
