# Harness: do you need Kubernetes?

The same small app (an HTTP API and Postgres) on Docker Compose, k3s and kubeadm, on identical Hyper-V Linux VMs,
measured by a separate client VM. What is measured and why: `../methodology.md`. Predictions: `../prediction.md`.

| Folder | What |
| :-- | :-- |
| `versions.env` | every pinned version and the network addresses |
| `app/` | the workload (`app.py`, `Dockerfile`); v1 and v2 differ only in a version string |
| `configs/compose/` | `default`, `best` (Traefik + health checks + docker-rollout), `remote-db` / `remote-app` (T6) |
| `configs/k8s/` | `db.yaml`, `default/app.yaml`, `best/app.yaml`, `t6-tolerations.yaml` |
| `setup/` | VM creation (`hyperv.ps1`), machine preparation, installers, image build |
| `tests/` | `client.py` (prober, load generator), `sample.sh` (idle sampler), `env.sh` (records versions), T1–T6 |

Machines: `x86-vm-a`, `x86-vm-b` (under test: 2 vCPU, 4 GB static memory, Ubuntu 24.04 server), `x86-vm-c` (client:
1 vCPU, 2 GB), on a Hyper-V internal switch `192.168.77.0/24` with NAT, host `x86-laptop` (i7-10750H, 32 GB).

## 1. Machines (once)

The VMs are made from Ubuntu's official cloud image, unattended (no installer, no password):

1. Download `ubuntu-24.04-server-cloudimg-amd64.img` from `cloud-images.ubuntu.com/releases/noble/release/` into
   `C:\HyperV\benchwerk\img\` and check it against that folder's `SHA256SUMS`.
2. `python setup/qcow2_to_vhd.py <the .img> C:\HyperV\benchwerk\img\base.vhd` (standard library; no qemu-img).
3. `ssh-keygen -t ed25519 -N "" -f <key>`, then `python setup/make_seeds.py <key> C:\HyperV\benchwerk\seed`
   (cloud-init: hostname, fixed IP `.11` / `.12` / `.13`, user `bench` with that key, password login off; the
   client also gets the key so it can reach the other two).
4. Elevated PowerShell: `setup\create_vms.ps1` (internal switch + NAT, the three VMs, a CIDATA seed disk each; starts
   them; log in `C:\HyperV\benchwerk\create_vms.log`). SSH answers about a minute later.
5. From the host, copy the harness to all three and prepare them:
   ```
   scp -r bench bench@192.168.77.11:   (and .12, .13)
   ssh bench@192.168.77.1X "sudo bash bench/setup/common.sh"       (each machine)
   ```
6. On `x86-vm-c`: `bash bench/setup/client.sh`, then
   `bash bench/setup/build_images.sh` (writes `~/bw/images/`, with digests in `images.json`; Docker runs through sudo).
7. On the host: shut down all three (`Stop-VM x86-vm-*`), then
   `.\hyperv.ps1 checkpoint -Name clean -Vms x86-vm-a,x86-vm-b,x86-vm-c`, and start `x86-vm-c` again.

## 2. One checkpoint per setup (once)

For each `S` in `compose`, `k3s`, `kubeadm`, and each `N` in `1node`, `2node`:
```
host:      .\hyperv.ps1 restore -Name clean            (a and b; with 1node, then: .\hyperv.ps1 stopvm -Vms x86-vm-b)
x86-vm-c:  bash bench/setup/install.sh S N
host:      .\hyperv.ps1 checkpoint -Name S-N
```

## 3. Runs (results land in `~/bw/results/` on `x86-vm-c`)

One-machine tests: restore the checkpoint on `x86-vm-a` only, keep `x86-vm-b` off.

| Restore | On `x86-vm-c` | About |
| :-- | :-- | --: |
| `clean` | `bash bench/tests/t1_idle.sh none platform` | 1 h |
| `S-1node` | `bash bench/tests/t1_idle.sh S platform` then `... S app` | 2 h |
| `S-1node` | `bash bench/tests/t3_crash.sh S` | 20 min |
| `S-1node` | `bash bench/tests/t4_reboot.sh S` | 15 min |
| `S-1node` | `bash bench/tests/t5_update.sh S default` then `... S best` | 20 min |

Two-machine test (restore `S-2node` on both, then on the host, elevated, in `tests/`):

| Setup | Host | About |
| :-- | :-- | --: |
| compose | `.\t6.ps1 -Setup compose -Variant default` | 30 min |
| k3s, kubeadm | `.\t6.ps1 -Setup S -Variant default`, then `best`, then `tuned` | 1 h each |

`RUNS=5` by default. A trial first: `TRIAL=1 RUNS=1 bash ...` (results go to a `-trial` folder; an existing results folder is never written into). Long runs: start them in `tmux` on `x86-vm-c`. All of it is
about 14 hours of machine time, almost all unattended.

Afterwards, copy the results to the host: `scp -r bench@192.168.77.13:bw/results <study>/results/`.

## What each test records

Every results folder holds `env-<ip>.json` (kernel, OS, versions, images on the machine), `images.json` (image
digests), `harness.sha256` (hash of every harness file as run) and the raw JSONL per run. Timestamps are taken on
`x86-vm-c`: trigger times are the moment the command was sent from it (over a reused SSH connection).
