# do-you-need-kubernetes

The same small web app (Python API + Postgres) deployed three ways on identical Linux VMs and put through the same
tests:

- **Docker Compose** (Docker 29.9.3, Compose v5.7.1)
- **k3s** (v1.37.2+k3s1, as shipped)
- **kubeadm** (Kubernetes 1.37.2, containerd, Flannel)

Each is measured twice: as a newcomer would set it up (default) and as the documentation recommends for updates
without failed requests (best effort). The tests: idle cost, setup size, a crashing app, a hard reboot, an update under
load, and a machine that loses power.

This repository holds the harness, every raw result and the script that computes every number in `findings.json`.

**Scope, stated first.** Hyper-V VMs on one laptop (2 vCPU, 4 GB each), not production servers; one small,
fast-starting app; 5 runs per test. Absolute memory and CPU figures are for this VM size; timings set by Kubernetes'
own timers carry over. Not measured: throughput under heavy load, security and multi-tenancy, autoscaling, managed
Kubernetes. Details: `methodology.md`.

## Results

Medians of 5 runs (`findings.json`; the field names are in `NUANCES.md`):

| | Compose | k3s | kubeadm |
| :-- | --: | --: | --: |
| Idle memory of the platform, above the clean OS | 24.0 MiB | 598.9 MiB | 426.6 MiB |
| Idle CPU of the platform, % of one core | 0.16 | 10.49 | 13.84 |
| App answers again after a crash: 1st crash | 0.45 s | 2.13 s | 2.04 s |
| … 5th crash in a row | 1.97 s | 85.5 s | 84.9 s |
| App answers after a hard reboot | 9.4 s | 26.0 s | 43.9 s |
| Failed requests during an update, default (of 3,000) | 24 | 33 | 42 |
| Failed requests during an update, best effort (all 5 runs) | 0 | 0 | 0 |

**When a machine loses power** (the app's machine is switched off; Postgres and the Kubernetes control plane are on
the other one):

| | Compose | k3s | kubeadm |
| :-- | :-- | :-- | :-- |
| Default (1 replica) | down until the machine is back; answers 5.9 s after power returns | requests fail until 351.2 s after the cut | until 348.6 s |
| Best effort (2 replicas, one per machine) | – | about half the requests fail until 45 s, a trickle of timeouts until 152.6 s; never fully down | 45 s; 149.1 s |

- **Kubernetes costs real resources when idle:** hundreds of MiB and 10–14% of a core on a 2-vCPU VM, against an
  amount for Compose that is smaller than the clean OS's own run-to-run variation.
- **Kubernetes backs off a crash-looping app hard;** with Docker the time to answer again grows too, but stays around 2 s
  over 5 crashes in a row.
- **Defaults fail requests during an update on all three tools; each tool's best-effort setup failed none** in every
  run. A one-line `curl` loop beside the load generator saw the same split.
- **A dead machine:** at defaults, Kubernetes left the app down for about 6 minutes although a healthy machine was
  available; two replicas on two machines turned that into partial failures. Compose, with no second machine to use,
  stayed down until power returned.
- **Setup size:** the Kubernetes manifests have 3.52× (default) and 2.06× (best effort) the lines of the Compose file,
  like for like.

Every finding, with its source field, the prediction check and the limits: `NUANCES.md`. T6 failure counts are not
comparable between Compose and Kubernetes (different outage and load lengths); `NUANCES.md` explains.

## Layout

| Path | Contents |
| :-- | :-- |
| `methodology.md` | setups, machines, tests, tiers, fairness, changes after the trial run |
| `prediction.md` | the predictions, written before any run |
| `NUANCES.md` | every finding with its source field in `findings.json`; prediction check; limits |
| `findings.json` | every reported number, computed by `analysis/analyze.py` |
| `bench/` | the harness exactly as it ran: VM setup, installs, configs (`bench/configs/`), tests; `bench/README.md` explains how to run it |
| `results/<date>_<machine>_<setup>-<test>-<tier>/` | raw results, 26 folders (one per setup, test and tier of T1 and T3–T6; T2 counts config lines and has none), 5 runs each; `harness.sha256` in each records the harness files that produced it |
| `analysis/analyze.py` | computes `findings.json` from `results/` (Python 3 standard library) |
| `editorial_log.md` | the independent reviews of this work, and the trial run |

## Reproduce the numbers

```bash
python analysis/analyze.py      # rewrites findings.json from results/
```

## Running the harness

The tests need Hyper-V (or three equivalent VMs). The measured runs took about 15 hours of unattended machine time
(2026-11-15 18:54 UTC, the first results folder's `env-*.json`, to 2026-11-16 09:56 UTC, the last mark in
`results/2026-11-16_x86-vm-ab_kubeadm-t6-tuned/power.jsonl`; `bench/README.md` estimates 14).
`bench/README.md` covers building the VMs, the per-setup installs and the single tests. Three things it does not
mention:

- `bench/setup/checkpoint_setup.ps1 -Setup <compose|k3s|kubeadm>` (elevated, on the host) takes both checkpoints of a
  setup in one run. For each of `1node` and `2node` it restores `clean`, starts the VMs and writes
  `<setup>-<nodes>.ready` in `C:\HyperV\benchwerk\signal\`; then it waits until `bench/setup/install.sh <setup>
  <nodes>` has been run on `x86-vm-c`, the VMs have been shut down cleanly and `<setup>-<nodes>.go` has been created
  there. Without that, use the manual checkpoint steps in `bench/README.md`.
- `bench/tests/run_all.ps1` (elevated, on the host) runs every test on every setup in order, restoring the checkpoints
  and switching `x86-vm-b` off and on for T6; `-Trial` runs everything once with short windows. This is how the
  published results were produced. It expects Git for Windows' SSH (`C:\Program Files\Git\usr\bin\ssh.exe`) and an
  SSH config at `C:\HyperV\benchwerk\ssh_config` with a host entry `x86-vm-c` (the client's address from
  `bench/versions.env`, user `bench`, the key given to the VMs).
- Before a Kubernetes test run by hand on `x86-vm-c`, select the cluster: `cp ~/.kube/<setup>-<nodes>.yaml
  ~/.kube/config` (`run_all.ps1` does this itself).

`bench/` is published exactly as it ran, so a few things in it are out of date: the `create` action of
`bench/setup/hyperv.ps1` is an earlier route (installing Ubuntu from an ISO by hand), replaced by
`bench/setup/create_vms.ps1`; and some code comments refer to working notes that are not part of this repository
(`naming_convention.md`, `research.md`, `SETUP.md`) or to the video this study was made for.

## Licences

Code (`bench/`, `analysis/`): MIT (`LICENSE`). Data and documents: CC BY 4.0 (`LICENSE-DATA`).
