# Methodology

Written 2026-11-13, before any run, together with the predictions (`prediction.md`). A trial run on 2026-11-15 found
four problems in the harness; they were fixed before the measured runs and are listed at the end ("Changes after the
trial"). The harness is in `bench/` exactly as it ran (`bench/README.md` explains how to run it).

## What is compared

The same small app, deployed three ways on identical Linux VMs:

| Setup | What | Versions as run (recorded per run in `env-*.json` and `images.json`) |
| :-- | :-- | :-- |
| **Compose** | Docker Engine + Compose plugin | Docker 29.9.3, Compose v5.7.1, containerd 2.4.2 |
| **k3s** | single-binary Kubernetes, as shipped (Traefik, CoreDNS, metrics-server, local-path included) | v1.37.2+k3s1 (bundled containerd 2.3.7-k3s1) |
| **kubeadm** | upstream Kubernetes, containerd, Flannel | Kubernetes 1.37.2, containerd 2.4.2, Flannel v0.27.4 |

Out of scope: managed Kubernetes (EKS, GKE: the control plane is not on your machine), Docker Swarm, Kamal, Nomad,
minikube and kind (they run nested inside Docker or a VM, which distorts memory and reboot timing).

**The app** (written for this study, not by any of the projects under test): a small HTTP API in Python 3.13 with
psycopg 3.2.12; one endpoint reads a row from Postgres, plus `/healthz`. It handles SIGTERM (stops accepting, finishes
in-flight requests). One image with two tags, `v1` and `v2`, that differ only in a version string. Postgres 18.1 with
a volume. Image digests are in every run's `images.json`. What this favours: a tiny, fast-starting app makes
Kubernetes' default update look better than a slow-starting app would.

## Machines

Hyper-V VMs on one laptop (Intel i7-10750H, 32 GB, Windows 11 Pro), all from the same Ubuntu 24.04 LTS cloud image:

- `x86-vm-a`, `x86-vm-b`: 2 vCPU, 4 GB static memory, swap off, cgroup v2. One checkpoint per setup (`clean`, then
  each setup installed on one and on two machines), restored before every test, so every test starts from the same
  state.
- `x86-vm-c`: 1 vCPU, 2 GB: the client (prober and load generator), outside the machines under test. It built the
  images once, so every setup loads the same image files.
- An internal virtual switch with fixed addresses (`bench/versions.env`). One-machine tests use `x86-vm-a` only; the
  dead-machine test uses `x86-vm-a` and `x86-vm-b`.

These are small VMs on a laptop, not production servers. Timings set by Kubernetes' own timers (T6) carry over;
absolute memory and CPU figures are for this VM size.

## Tests

Each test: 5 runs per setup and tier, medians and spread reported, one machine type per comparison.

| Test | How | Logged |
| :-- | :-- | :-- |
| **T1 idle cost** | after a fresh boot, settle 5 min, then sample 5 min at 1 s. Platform alone, then with the app (no traffic) | memory: `MemTotal − MemAvailable`, minus the same on the clean OS (the `none` runs); `memory.current` per cgroup for the breakdown. CPU: `/proc/stat` busy time over the window, as % of one core |
| **T2 setup size** | non-blank, non-comment lines of the Compose file vs the Kubernetes manifests, per tier | lines, files |
| **T3 crash** | from a fresh container, SIGKILL the app process 5 times in a row, each as soon as it answers again (kill 1 = a crash; 2–5 = repeated crashing). The app is the container's main process, so this is the container dying | time from the kill to the first 200 at the prober (100 ms polling from `x86-vm-c`) |
| **T4 reboot** | hard reset of `x86-vm-a` from inside (sysrq: sync disks, then reboot at once) | time from the reset to the first 200; time until SSH answers |
| **T5 update under load** | open-loop load, 50 requests/s for 60 s, no retries, 2 s timeout; at 10 s, update the app from `v1` to `v2` with the tier's update command | every request: time, status, version. Beside the load generator, a one-line `curl` loop (the check a reader can run) is logged too |
| **T6 machine dies** | two VMs; Postgres (and the Kubernetes control plane) on `x86-vm-a`, the app on `x86-vm-b`; load as T5 from 10 s before the cut; `Stop-VM -TurnOff` on `x86-vm-b` from the host; `x86-vm-b` stays off 600 s (Compose: 240 s), is started again, and the load runs 120 s past its return | every request (failure counts cover the whole load, including the 10 s before the cut, when requests still in flight at the cut fail); power-off and power-on times; pod placement before and after |

Images are loaded from the same tar files on every setup; nothing is pulled during a test. First deploys from an empty
cache are not measured.

## Tiers

Each tool is measured twice: what a newcomer writes (default) and what the documentation and practitioners recommend
for updates without failed requests (best). Defaults are reported separately from best effort.

| | Default | Best effort |
| :-- | :-- | :-- |
| Compose | `restart: unless-stopped`; update = `docker compose up -d` with the new tag | + health checks; Traefik in front (routes only to healthy containers); updates with docker-rollout v0.12 and a drain pre-stop hook (`touch /tmp/drain && sleep 5`: the app's health check fails, Traefik stops routing, in-flight requests finish) |
| k3s / kubeadm | Deployment, 1 replica, no probes, default rolling update | 2 replicas, readiness probe, `preStop` sleep 5 s, `maxUnavailable: 0`, spread over both machines |

T6 has a third Kubernetes variant, **tuned**: best effort plus `tolerationSeconds: 30` for `not-ready` and
`unreachable` (`bench/configs/k8s/t6-tolerations.yaml`), so a dead machine's pods are replaced after 30 s instead of
the default 300 s.

## Fairness

- Same app image and Postgres image on every setup (digests in `images.json`); `env-*.json` records kernel, OS and
  versions for each machine.
- One VM size and one checkpoint state per comparison; machines are never mixed.
- kubeadm's control-plane taint is removed, as k3s's server runs workloads by default. Both Kubernetes setups put the
  same soft preference (`PreferNoSchedule`) on `x86-vm-a`, so the single-pod tier starts on `x86-vm-b`, the machine
  that is switched off in T6.
- The app drains the same way everywhere: Kubernetes' best tier by the documented `preStop` sleep, Compose's best tier
  by docker-rollout's documented pre-stop hook.
- Traffic path: Compose through its published port (Traefik in best effort), Kubernetes through a NodePort service.
  k3s's bundled Traefik runs as shipped but carries no traffic. In T6 the client sends Kubernetes traffic to the
  NodePort on `x86-vm-a` (the machine that survives) and Compose traffic to `x86-vm-b` (the only machine running the
  Compose app); no load balancer in front of both machines.
- The prober and load generator run on `x86-vm-c`, never on a machine under test.
- Not measured: throughput and latency under heavy load, multi-tenancy and security features, autoscaling, managed
  Kubernetes costs.

## What would have contradicted the expected result

Written before the runs:

- k3s idle memory within 3× of Compose (P1).
- Compose default updates failing no requests (P6).
- Kubernetes bringing the app back from a dead machine in under 2 minutes at defaults (P8).

None of the three happened (`NUANCES.md`).

## Changes after the trial

The trial (one run of everything, 2026-11-15) found four harness problems, fixed before the measured runs:

1. **Traefik v3.7.19 instead of v3.5.** Traefik v3.5's Docker provider uses Docker API 1.24; Docker 29 refuses API
   versions below 1.40, so v3.5 never saw the app. v3.6.1 and later negotiate the API version.
2. **The Kubernetes best tier's spread rule** is `whenUnsatisfiable: DoNotSchedule` with `nodeTaintsPolicy: Honor`
   and `matchLabelKeys: [pod-template-hash]`. With the planned soft rule (`ScheduleAnyway`) the scheduler put both
   replicas on `x86-vm-b`, pulled there by the `PreferNoSchedule` preference above. The strict rule undoes that
   preference; on a cluster without it, default scheduling would likely spread the two replicas by itself. T6 now
   refuses a best or tuned run unless the pods are on both machines; every run's placement is in its results folder.
3. **kubeadm's API server** was not up yet when the first T6 test started after a checkpoint restore; the harness now
   waits until every node is Ready.
4. **docker-rollout v0.12 has no `-p` option**; the harness passed one, so every best-tier Compose update failed. The
   project name now comes from `COMPOSE_PROJECT_NAME`.

T3 is timed from the 100 ms prober as planned. The harness's own wait loop (200 ms polling, timed from before the SSH
call) is kept in `findings.json` as a cross-check (`wait_loop_s_by_kill`).

## Files

Raw results: `results/<YYYY-MM-DD>_<machine>_<setup>-<test>-<tier>/` (dates are the VMs' UTC dates); analysis:
`analysis/analyze.py` writes `findings.json`.
