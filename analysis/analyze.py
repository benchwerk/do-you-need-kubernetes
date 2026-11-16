#!/usr/bin/env python3
"""Turn results/ into findings.json. Standard library only. Every number in the video and the write-up comes from here.

    python analysis/analyze.py            # from the study folder; writes findings.json

Definitions (methodology.md):
  T1  memory = median over the sample window of MemTotal - MemAvailable; the platform's cost = setup minus the clean OS
      (setup "none"). CPU = busy jiffies / all jiffies over the window x nproc x 100 = % of one core.
  T2  non-blank, non-comment lines of the Compose file vs the Kubernetes manifests (db + app), per tier.
  T3  seconds from the kill (pkill returned over SSH) to the answer of the first 200 at the 100 ms prober, per kill in
      a row (1..5); wait_loop_s_by_kill: the harness's 200 ms wait loop, from before the SSH call (cross-check).
  T4  seconds from the hard reset to SSH answering and to the first 200.
  T5  per run: failed requests (no 200) of the load; the longest stretch with no successful answer; the viewer's curl
      loop failures; how long the update command took.
  T6  per run, over the whole load (it starts 10 s before the power cut; requests still in flight at the cut fail):
      failed requests; the longest stretch with no successful answer; when the last failure happened relative to the
      cut; failed requests sent after power-on; when the app answered after power-on (only where it was still down);
      the end of the heavy phase (from the cut).
Each metric: per-run values, then median, min and max over the runs.
"""
import glob
import json
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(HERE, "results")
BENCH = os.path.join(HERE, "bench")


def jl(path):
    with open(path, encoding="utf-8") as f:
        return [json.loads(l) for l in f if l.strip()]


def summary(vals, nd=2):
    vals = [v for v in vals if v is not None]
    if not vals:
        return {"runs": [], "n": 0}
    r = lambda x: round(x, nd)
    return {"runs": [r(v) for v in vals], "n": len(vals), "median": r(statistics.median(vals)),
            "min": r(min(vals)), "max": r(max(vals))}


def folder(machine, exp):
    hits = [d for d in glob.glob(os.path.join(RES, f"*_{machine}_{exp}")) if not d.endswith("-trial")]
    if len(hits) != 1:
        sys.exit(f"expected one folder for {machine} {exp}, found {hits}")
    return hits[0]


def runs_in(d, suffix):
    return sorted({int(m.group(1)) for f in os.listdir(d) for m in [re.match(rf"run(\d+){re.escape(suffix)}$", f)] if m})


def longest_no_success(rows):
    """Longest stretch (s) between two successful answers, by send time, counting only stretches that hold a failure."""
    rows = sorted(rows, key=lambda r: r["t0"])
    if not rows:
        return 0.0
    if not any(r["code"] == 200 for r in rows):   # no success at all: the whole load
        return rows[-1]["t1"] - rows[0]["t0"]
    best, last_ok, failed_since = 0.0, rows[0]["t0"], False   # failures before the first success count from the start
    for r in rows:
        if r["code"] == 200:
            if failed_since and last_ok is not None:
                best = max(best, r["t0"] - last_ok)
            last_ok, failed_since = r["t0"], False
        else:
            failed_since = True
    if failed_since:   # still failing at the end of the load
        best = max(best, rows[-1]["t0"] - last_ok)
    return best


# ---------------------------------------------------------------- T1
def t1_run(path):
    rows = jl(path)
    nproc = [r["nproc"] for r in rows if "nproc" in r][0]   # the sampler's own record (env.json can be malformed)
    samples = [r for r in rows if "mem_used_kb" in r]
    cg = {r["cgroup"]: r["memory_current"] for r in rows if "cgroup" in r}
    mem_mib = statistics.median(r["mem_used_kb"] for r in samples) / 1024
    cpu = sum(r["busy"] for r in samples) / sum(r["total"] for r in samples) * nproc * 100
    return mem_mib, cpu, cg, len(samples)


def t1(setup, kind):
    d = folder("x86-vm-a", f"{setup}-t1-{kind}")
    mem, cpu, cgs, n = [], [], [], []
    for r in runs_in(d, ".jsonl"):
        m, c, cg, k = t1_run(os.path.join(d, f"run{r}.jsonl"))
        mem.append(m); cpu.append(c); cgs.append(cg); n.append(k)
    keys = set().union(*cgs)
    breakdown = {k: round(statistics.median(cg.get(k, 0) for cg in cgs) / 2**20, 1) for k in keys}
    top = dict(sorted(breakdown.items(), key=lambda kv: (-kv[1], kv[0]))[:12])   # ties by name: stable output
    return {"folder": os.path.basename(d), "mem_used_mib": summary(mem, 1), "cpu_pct_of_one_core": summary(cpu, 2),
            "samples_per_run": n, "cgroup_mib_median_top": top}


# ---------------------------------------------------------------- T2
def config_lines(path):
    n = 0
    for line in open(path, encoding="utf-8"):
        s = line.strip()
        if s and not s.startswith("#") and s != "---":
            n += 1
    return n


# db.yaml lines that exist only for the test bench (pin Postgres to x86-vm-a; tolerate the bench taints) and the db
# readiness probe, which the Compose default file does not have (its best file has a db healthcheck)
PLACEMENT = ("nodeSelector:", "kubernetes.io/hostname: x86-vm-a", "tolerations:", "- {key: node-role.kubernetes.io/control-plane",
             "- {key: bench/prefer-b")
DB_PROBE = ("readinessProbe:", 'exec: {command: ["pg_isready"', "periodSeconds: 2")


def count_matching(path, starts):
    return sum(1 for l in open(path, encoding="utf-8") if l.strip().startswith(starts))


def t2():
    c = os.path.join(BENCH, "configs")
    db = os.path.join(c, "k8s", "db.yaml")
    placement, probe = count_matching(db, PLACEMENT), count_matching(db, DB_PROBE)
    out = {"db_yaml_bench_placement_lines": placement, "db_yaml_probe_lines": probe}
    for tier in ("default", "best"):
        compose = config_lines(os.path.join(c, "compose", tier, "compose.yaml"))
        k8s_files = [db, os.path.join(c, "k8s", tier, "app.yaml")]
        k8s = sum(config_lines(f) for f in k8s_files)
        like = k8s - placement - (probe if tier == "default" else 0)
        out[tier] = {"compose_lines": compose, "k8s_lines": k8s, "ratio_k8s_to_compose": round(k8s / compose, 2),
                     "k8s_lines_like_for_like": like, "ratio_like_for_like": round(like / compose, 2),
                     "compose_files": [f"bench/configs/compose/{tier}/compose.yaml"],
                     "k8s_files": ["bench/configs/k8s/db.yaml", f"bench/configs/k8s/{tier}/app.yaml"]}
    out["tuned_patch_lines"] = config_lines(os.path.join(c, "k8s", "t6-tolerations.yaml"))
    return out


# ---------------------------------------------------------------- T3
def t3(setup):
    """Prober (100 ms, methodology.md): from the kill (pkill returned over SSH) to the answer of the first request sent
    after it that got a 200. Cross-check: the harness's own wait loop (200 ms polling, from before the SSH call)."""
    d = folder("x86-vm-a", f"{setup}-t3-default")
    kills = jl(os.path.join(d, "kills.jsonl"))
    probes = {r: sorted(jl(os.path.join(d, f"run{r}-probe.jsonl")), key=lambda x: x["t0"]) for r in runs_in(d, "-probe.jsonl")}
    by, by_wait = {}, {}
    for k in kills:
        t = k["t_kill_returned"]
        ok = next(x for x in probes[k["run"]] if x["t0"] >= t and x["code"] == 200)
        by.setdefault(k["kill"], []).append(ok["t1"] - t)
        by_wait.setdefault(k["kill"], []).append(k["t_answered"] - k["t_kill_sent"])
    return {"folder": os.path.basename(d), "back_after_s_by_kill": {str(k): summary(v) for k, v in sorted(by.items())},
            "wait_loop_s_by_kill": {str(k): summary(v) for k, v in sorted(by_wait.items())}, "kills_logged": len(kills)}


# ---------------------------------------------------------------- T4
def t4(setup):
    d = folder("x86-vm-a", f"{setup}-t4-default")
    rs = jl(os.path.join(d, "resets.jsonl"))
    return {"folder": os.path.basename(d),
            "ssh_after_reset_s": summary([r["t_ssh_up"] - r["t_reset_sent"] for r in rs], 1),
            "answered_after_reset_s": summary([r["t_answered"] - r["t_reset_sent"] for r in rs], 1),
            "app_after_ssh_s": summary([r["t_answered"] - r["t_ssh_up"] for r in rs], 1)}


# ---------------------------------------------------------------- T5
def t5(setup, tier):
    d = folder("x86-vm-a", f"{setup}-t5-{tier}")
    ups = {u["run"]: u for u in jl(os.path.join(d, "updates.jsonl"))}
    failed, longest, viewer_fail, viewer_n, took, sent, v2_end = [], [], [], [], [], [], []
    for r in runs_in(d, "-load.jsonl"):
        rows = jl(os.path.join(d, f"run{r}-load.jsonl"))
        failed.append(sum(x["code"] != 200 for x in rows))
        longest.append(longest_no_success(rows))
        sent.append(len(rows))
        last = sorted(rows, key=lambda x: x["t0"])[-50:]
        v2_end.append(all(x["ver"] == "v2" for x in last if x["code"] == 200))
        codes = [l.split()[1] for l in open(os.path.join(d, f"run{r}-viewer.txt"), encoding="utf-8") if len(l.split()) == 2]
        viewer_fail.append(sum(c != "200" for c in codes)); viewer_n.append(len(codes))
        took.append(ups[r]["t_update_done"] - ups[r]["t_update_start"])
    return {"folder": os.path.basename(d), "requests_per_run": sent, "failed_requests": summary(failed, 0),
            "longest_without_success_s": summary(longest, 2), "viewer_curl_failures": summary(viewer_fail, 0),
            "viewer_curl_checks_per_run": viewer_n, "update_command_s": summary(took, 1),
            "serving_v2_at_end_every_run": all(v2_end)}


# ---------------------------------------------------------------- T6
def t6(setup, variant):
    d = folder("x86-vm-ab", f"{setup}-t6-{variant}")
    marks = {}
    for m in jl(os.path.join(d, "power.jsonl")):
        if "mark" in m:
            marks.setdefault(m["run"], {})[m["mark"]] = m
    out = {k: [] for k in ("failed", "failed_pct", "longest_without_success_s", "last_failure_after_cut_s",
                           "failed_after_power_on", "off_s")}
    recovered_before_on, placement, sent = [], [], []
    for r in runs_in(d, "-load.jsonl"):
        rows = sorted(jl(os.path.join(d, f"run{r}-load.jsonl")), key=lambda x: x["t0"])
        cut, on = marks[r]["after"]["t"], marks[r]["on"]["t"]
        bad = [x for x in rows if x["code"] != 200]
        sent.append(len(rows))
        out["failed"].append(len(bad))
        out["failed_pct"].append(100 * len(bad) / len(rows))
        out["longest_without_success_s"].append(longest_no_success(rows))
        out["last_failure_after_cut_s"].append(bad[-1]["t0"] - cut if bad else 0.0)
        out["failed_after_power_on"].append(sum(x["t0"] >= on for x in bad))
        out["off_s"].append(on - cut)
        recovered_before_on.append(bool(bad) and bad[-1]["t0"] < on)
        # end of the last 5 s window after the cut in which at least 40% of requests failed (the heavy phase, before
        # the dead pod leaves the endpoints; the later trickle of timeouts is reported by last_failure_after_cut_s)
        win = {}
        for x in rows:
            if x["t0"] >= cut:
                k = int((x["t0"] - cut) // 5)
                w = win.setdefault(k, [0, 0]); w[0] += 1; w[1] += x["code"] != 200
        heavy = [k for k, (n, b) in win.items() if n and b / n >= 0.4]
        out.setdefault("heavy_failure_until_s", []).append((max(heavy) + 1) * 5 if heavy else 0)
        # only where the app was still down at power-on: the first 200 sent after the last failure, from power-on
        if bad and bad[-1]["t0"] >= on:
            first_ok = next(x for x in rows if x["t0"] > bad[-1]["t0"] and x["code"] == 200)
            out.setdefault("answering_after_power_on_s", []).append(first_ok["t1"] - on)
        else:
            out.setdefault("answering_after_power_on_s", []).append(None)
        pb = os.path.join(d, f"run{r}-placement-before.txt")
        if os.path.exists(pb):
            placement.append(sorted(l.split()[0] for l in open(pb, encoding="utf-8") if l.strip()))
    res = {"folder": os.path.basename(d), "requests_per_run": sent,
           "failed_requests": summary(out["failed"], 0), "failed_pct": summary(out["failed_pct"], 1),
           "longest_without_success_s": summary(out["longest_without_success_s"], 1),
           "last_failure_after_cut_s": summary(out["last_failure_after_cut_s"], 1),
           "failed_after_power_on": summary(out["failed_after_power_on"], 0),
           "machine_off_s": summary(out["off_s"], 0),
           "heavy_failure_until_s": summary(out["heavy_failure_until_s"], 0),
           "answering_after_power_on_s": summary(out["answering_after_power_on_s"], 1),
           "recovered_before_power_on_runs": sum(recovered_before_on)}
    if placement:
        res["placement_before_cut"] = placement
    return res


def main():
    f = {"study": "do-you-need-kubernetes", "generated_by": "analysis/analyze.py",
         "machines": "x86-vm-a/b: Hyper-V VMs, 2 vCPU, 4 GB; x86-vm-c client (methodology.md)",
         "T1": {"none": {"platform": t1("none", "platform")}}, "T2": t2(), "T3": {}, "T4": {}, "T5": {}, "T6": {}}
    base_mem = f["T1"]["none"]["platform"]["mem_used_mib"]["median"]
    base_cpu = f["T1"]["none"]["platform"]["cpu_pct_of_one_core"]["median"]
    for s in ("compose", "k3s", "kubeadm"):
        p, a = t1(s, "platform"), t1(s, "app")
        f["T1"][s] = {"platform": p, "app": a,
                      "platform_cost_mib": round(p["mem_used_mib"]["median"] - base_mem, 1),
                      "platform_cost_cpu_pct": round(p["cpu_pct_of_one_core"]["median"] - base_cpu, 2),
                      "app_adds_mib": round(a["mem_used_mib"]["median"] - p["mem_used_mib"]["median"], 1)}
        f["T3"][s] = t3(s)
        f["T4"][s] = t4(s)
        f["T5"][s] = {t: t5(s, t) for t in ("default", "best")}
        f["T6"][s] = {v: t6(s, v) for v in (("default",) if s == "compose" else ("default", "best", "tuned"))}
    for s in ("k3s", "kubeadm"):
        f["T1"][s]["platform_cost_vs_compose"] = round(
            f["T1"][s]["platform_cost_mib"] / f["T1"]["compose"]["platform_cost_mib"], 1)
    out = os.path.join(HERE, "findings.json")
    with open(out, "w", encoding="utf-8") as fh:
        json.dump(f, fh, indent=1)
    print("wrote", out)


if __name__ == "__main__":
    main()
