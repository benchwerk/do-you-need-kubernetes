#!/usr/bin/env bash
# Idle cost sampler (T1). Runs ON the machine under test; prints one JSON line per second, then the cgroup breakdown.
#   bash sample.sh SECONDS
# Memory: MemTotal - MemAvailable (kB), the kernel's own estimate of memory not available to new work; page cache
# that can be dropped does not count. CPU: busy jiffies (everything but idle and iowait) over all jiffies, across
# all CPUs; the analysis turns it into "% of one core" (x nproc x 100).
set -euo pipefail
secs=${1:?seconds}
read_cpu() { awk '/^cpu /{busy=$2+$3+$4+$7+$8+$9; total=busy+$5+$6; print busy, total}' /proc/stat; }
read -r b0 t0 < <(read_cpu)
for ((i = 0; i < secs; i++)); do
    sleep 1
    read -r b1 t1 < <(read_cpu)
    used=$(awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{print t-a}' /proc/meminfo)
    printf '{"t":%s,"mem_used_kb":%s,"busy":%s,"total":%s}\n' "$(date +%s.%N)" "$used" "$((b1 - b0))" "$((t1 - t0))"
    b0=$b1; t0=$t1
done
# breakdown by cgroup at the end of the window (bytes)
for g in /sys/fs/cgroup/*.slice /sys/fs/cgroup/system.slice/*.service /sys/fs/cgroup/system.slice/*.scope /sys/fs/cgroup/kubepods* /sys/fs/cgroup/kubepods.slice/*.slice; do
    [ -f "$g/memory.current" ] || continue
    printf '{"cgroup":"%s","memory_current":%s}\n' "${g#/sys/fs/cgroup/}" "$(cat "$g/memory.current")"
done
printf '{"nproc":%s,"mem_total_kb":%s}\n' "$(nproc)" "$(awk '/MemTotal/{print $2}' /proc/meminfo)"
