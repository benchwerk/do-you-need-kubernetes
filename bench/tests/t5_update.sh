#!/usr/bin/env bash
# T5 update under load. On x86-vm-c:  bash tests/t5_update.sh <compose|k3s|kubeadm> <default|best>
# Each run: app at v1, settled; open-loop load at RATE requests/s for LOAD_S s; at UPDATE_AT s the app is updated to
# v2 with the tier's own update command (lib.sh set_version); every request is logged. Beside the load generator,
# the check the video gives the viewer (a curl loop) runs and is logged too, to show it sees the same failures.
source "$(dirname "$0")/lib.sh"
setup=${1:?compose, k3s or kubeadm}
tier=${2:?default or best}
RATE=${RATE:-50}
LOAD_S=${LOAD_S:-60}
UPDATE_AT=${UPDATE_AT:-10}

undeploy "$setup" default; undeploy "$setup" best
deploy "$setup" "$tier" >/dev/null
d=$(resdir x86-vm-a "$setup-t5-$tier")
u=$(url "$setup")
log "T5 $setup $tier -> $d"
for ((r = 1; r <= RUNS; r++)); do
    set_version "$setup" "$tier" v1
    python3 "$BENCH/tests/client.py" wait "$u" --seconds 300 --version v1
    sleep 20
    python3 "$BENCH/tests/client.py" load "$u" "$d/run$r-load.jsonl" --seconds "$LOAD_S" --rate "$RATE" > "$d/run$r-loadgen.json" &
    lg=$!
    # the viewer's check, exactly as shown in the video
    ( while true; do echo "$(date +%s.%N) $(curl -s -o /dev/null -m 2 -w '%{http_code}' "$u")"; sleep 0.1; done ) > "$d/run$r-viewer.txt" &
    vc=$!
    sleep "$UPDATE_AT"
    t0=$(now)
    set_version "$setup" "$tier" v2
    t1=$(now)
    wait "$lg"
    kill "$vc" 2>/dev/null || true
    printf '{"run":%s,"t_update_start":%s,"t_update_done":%s,"rate":%s,"load_s":%s}\n' "$r" "$t0" "$t1" "$RATE" "$LOAD_S" >> "$d/updates.jsonl"
    fails=$(python3 -c "import json;print(sum(1 for l in open('$d/run$r-load.jsonl') if json.loads(l)['code']!=200))")
    log "run $r: update took $(python3 -c "print(round($t1-$t0,1))") s, failed requests: $fails"
done
log "T5 done: $d"
