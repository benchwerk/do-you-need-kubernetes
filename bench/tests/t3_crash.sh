#!/usr/bin/env bash
# T3 crash. On x86-vm-c:  bash tests/t3_crash.sh <compose|k3s|kubeadm>
# Default tier (restart policy / Deployment). Each run starts from a fresh container (no back-off history), then kills
# the app process with SIGKILL five times in a row, each time as soon as it answers again. Kill 1 is "a crash";
# kills 2-5 show what repeated crashing does (Kubernetes' restart back-off). A prober on x86-vm-c times the gaps.
source "$(dirname "$0")/lib.sh"
setup=${1:?compose, k3s or kubeadm}
KILLS=${KILLS:-5}

deploy "$setup" default >/dev/null
d=$(resdir x86-vm-a "$setup-t3-default")
u=$(url "$setup")
log "T3 $setup -> $d"
for ((r = 1; r <= RUNS; r++)); do
    case $setup in   # a fresh container: no restart history
        compose) compose_cmd "$VM_A" default "up -d --force-recreate app" >/dev/null 2>&1 ;;
        *) kubectl -n bench rollout restart deploy/app >/dev/null; kubectl -n bench rollout status deploy/app --timeout 300s >/dev/null ;;
    esac
    python3 "$BENCH/tests/client.py" wait "$u" --seconds 300
    sleep 20
    python3 "$BENCH/tests/client.py" probe "$u" "$d/run$r-probe.jsonl" --seconds 900 &
    probe=$!
    sleep 5
    for ((k = 1; k <= KILLS; k++)); do
        t0=$(now)
        n=$(on "$VM_A" "sudo pkill -9 -c -f '^python /app/app.py'" || true)
        t1=$(now)
        if [ "${n:-0}" = 0 ]; then
            log "run $r kill $k: no process killed"
            printf '{"run":%s,"kill":%s,"killed":"0"}\n' "$r" "$k" >> "$d/kills.jsonl"; continue
        fi
        python3 "$BENCH/tests/client.py" wait "$u" --seconds 600
        t2=$(now)
        printf '{"run":%s,"kill":%s,"t_kill_sent":%s,"t_kill_returned":%s,"killed":"%s","t_answered":%s}\n' \
            "$r" "$k" "$t0" "$t1" "$n" "$t2" >> "$d/kills.jsonl"
        log "run $r kill $k: back after $(python3 -c "print(round($t2-$t0,2))") s"
        sleep 1
    done
    sleep 5
    kill "$probe" 2>/dev/null || true
done
log "T3 done: $d"
