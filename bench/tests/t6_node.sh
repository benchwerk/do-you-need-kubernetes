#!/usr/bin/env bash
# T6 a machine dies: the x86-vm-c half. Driven by tests/t6.ps1 on the Windows host, which powers x86-vm-b off (hard)
# and on again. Two-machine checkpoints (<setup>-2node).
#   bash tests/t6_node.sh prep   <setup> <variant> <run>   deploy if needed, put the app on x86-vm-b, settle
#   bash tests/t6_node.sh start  <setup> <variant> <run>   start the load in the background, return at once
#   bash tests/t6_node.sh mark   <setup> <variant> <run> <before|after|on>   timestamps around Stop-VM, and at Start-VM
#   bash tests/t6_node.sh offs   <setup>                                  print OFF_S (the host asks)
#   bash tests/t6_node.sh finish <setup> <variant> <run>   wait for the load to end, record placement, recover
# variant: default (compose or Kubernetes default tier) | best (Kubernetes best effort) | tuned (best + 30 s tolerations)
source "$(dirname "$0")/lib.sh"
HOSTS=("$VM_A" "$VM_B")
step=${1:?prep, start, mark or finish}
setup=${2:?compose, k3s or kubeadm}
variant=${3:-default}
run=${4:-0}
RATE=${RATE:-50}
# OFF_S: how long x86-vm-b stays off. The load starts 10 s before the power cut and runs 120 s past its return.
if [ "$setup" = compose ]; then OFF_S=${OFF_S:-240}; else OFF_S=${OFF_S:-600}; fi
DURATION=$((10 + OFF_S + 120))
tier=$variant; if [ "$variant" = tuned ]; then tier=best; fi
state=~/bw/t6-$setup-$variant.dir
u=$( [ "$setup" = compose ] && echo "http://$VM_B:8080/" || echo "http://$VM_A:30080/" )

settled() {  # wait until only the deployment's own pods remain (no pod still terminating from a rollout)
    local want; want=$(kubectl -n bench get deploy app -o jsonpath='{.spec.replicas}')
    for i in $(seq 120); do
        [ "$(kubectl -n bench get pods -l app=app --no-headers 2>/dev/null | wc -l)" = "$want" ] &&             [ -z "$(kubectl -n bench get pods -l app=app -o jsonpath='{.items[*].metadata.deletionTimestamp}')" ] && return 0
        sleep 2; done; return 1
}
placement() { settled; kubectl -n bench get pods -l app=app -o jsonpath='{range .items[*]}{.spec.nodeName}{" "}{.status.phase}{"\n"}{end}' 2>/dev/null; }

case $step in
offs) echo "$OFF_S"; exit 0 ;;
prep)
    if [ "$run" = 1 ]; then rm -f "$state"; fi   # run 1 starts a new results folder
    if [ ! -f "$state" ]; then
        d=$(resdir x86-vm-ab "$setup-t6-$variant"); echo "$d" > "$state"
        if [ "$setup" = compose ]; then
            compose_cmd "$VM_A" remote-db "up -d" >/dev/null
            compose_cmd "$VM_B" remote-app "up -d" >/dev/null
        else
            undeploy "$setup" "$tier"
            kapply "$BENCH/configs/k8s/db.yaml"; kubectl -n bench rollout status deploy/db --timeout 300s >/dev/null
            kubectl apply -f "$BENCH/configs/k8s/$tier/app.yaml" >/dev/null
            if [ "$variant" = tuned ]; then kubectl -n bench patch deploy app --patch-file "$BENCH/configs/k8s/t6-tolerations.yaml" >/dev/null; fi
            kubectl -n bench rollout status deploy/app --timeout 300s >/dev/null
        fi
    fi
    if [ "$setup" != compose ]; then   # the app must start on x86-vm-b (default: its one pod; best: one of two)
        for i in 1 2 3 4 5; do
            p=$(placement)
            if echo "$p" | grep -q "x86-vm-b"; then break; fi
            kubectl -n bench rollout restart deploy/app >/dev/null; kubectl -n bench rollout status deploy/app --timeout 300s >/dev/null
        done
        p=$(placement); echo "$p" | grep -q "x86-vm-b" || { log "app is not on x86-vm-b"; exit 1; }
        if [ "$tier" = best ] && ! { echo "$p" | grep -q "x86-vm-a" && echo "$p" | grep -q "x86-vm-b"; }; then
            log "best tier: the two pods are not on both machines"; exit 1; fi
    fi
    python3 "$BENCH/tests/client.py" wait "$u" --seconds 600
    sleep 30
    log "prep ok ($setup $variant run $run)"
    ;;
start)
    d=$(cat "$state")
    if [ "$setup" != compose ]; then placement > "$d/run$run-placement-before.txt"; fi
    nohup python3 "$BENCH/tests/client.py" load "$u" "$d/run$run-load.jsonl" --seconds "$DURATION" --rate "$RATE" \
        < /dev/null > "$d/run$run-loadgen.json" 2>&1 &
    echo $! > "$d/run$run.pid"
    ;;
mark)
    d=$(cat "$state")
    printf '{"run":%s,"mark":"%s","t":%s,"off_s":%s,"duration_s":%s,"rate":%s}\n' "$run" "${5:?before, after or on}" "$(now)" "$OFF_S" "$DURATION" "$RATE" >> "$d/power.jsonl"
    ;;
finish)
    d=$(cat "$state")
    pid=$(cat "$d/run$run.pid"); while kill -0 "$pid" 2>/dev/null; do sleep 2; done
    if [ "$setup" != compose ]; then placement > "$d/run$run-placement-after.txt"; fi
    drop_ssh "$VM_B"
    wait_ssh "$VM_B" 600
    if [ "$setup" != compose ]; then
        until kubectl get node x86-vm-b --no-headers 2>/dev/null | grep -q " Ready"; do sleep 2; done
    fi
    python3 "$BENCH/tests/client.py" wait "$u" --seconds 600
    printf '{"run":%s,"mark":"answering_after_finish","t":%s}\n' "$run" "$(now)" >> "$d/power.jsonl"
    log "finish ok ($setup $variant run $run): $d"
    ;;
esac
