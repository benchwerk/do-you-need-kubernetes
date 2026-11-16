#!/usr/bin/env bash
# T4 reboot. On x86-vm-c:  bash tests/t4_reboot.sh <compose|k3s|kubeadm>
# Default tier. Hard reset of x86-vm-a (sysrq: sync the disks, then reboot at once, like a power cut with the data
# written), then time until the app answers again at the prober on x86-vm-c.
source "$(dirname "$0")/lib.sh"
setup=${1:?compose, k3s or kubeadm}

deploy "$setup" default >/dev/null
d=$(resdir x86-vm-a "$setup-t4-default")
u=$(url "$setup")
log "T4 $setup -> $d"
for ((r = 1; r <= RUNS; r++)); do
    python3 "$BENCH/tests/client.py" wait "$u" --seconds 900
    sleep 30
    python3 "$BENCH/tests/client.py" probe "$u" "$d/run$r-probe.jsonl" --seconds 1200 &
    probe=$!
    sleep 5
    t0=$(now)
    timeout 5 $SSH "bench@$VM_A" "sudo sh -c 'echo s > /proc/sysrq-trigger; echo b > /proc/sysrq-trigger'" || true
    drop_ssh "$VM_A"
    sleep 5
    wait_ssh "$VM_A" 600; t_ssh=$(now)
    python3 "$BENCH/tests/client.py" wait "$u" --seconds 900; t_app=$(now)
    sleep 5
    kill "$probe" 2>/dev/null || true
    printf '{"run":%s,"t_reset_sent":%s,"t_ssh_up":%s,"t_answered":%s}\n' "$r" "$t0" "$t_ssh" "$t_app" >> "$d/resets.jsonl"
    log "run $r: answered $(python3 -c "print(round($t_app-$t0,1))") s after the reset"
    if [ "$setup" != compose ]; then wait_platform "$setup"; fi
done
log "T4 done: $d"
