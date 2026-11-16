# Findings and limits

What the measurements show, how firm each finding is, and where the runs differ from the plan. Every number here is in
`findings.json` (key path in brackets), computed by `analysis/analyze.py` from `results/` (runs from 2026-11-15 to
2026-11-16, 5 runs per test, medians unless stated). Tests and tiers: `methodology.md`. Predictions: `prediction.md`.

Machines: `x86-vm-a` and `x86-vm-b`, Hyper-V VMs on one laptop (2 vCPU, 4 GB each); `x86-vm-c` sends the traffic.
Every comparison is on the same VM size and checkpoint. These are small VMs on a laptop, not servers: absolute
numbers (memory, seconds) are for this size; the differences between the tools are the point.

## Predictions against results

| # | Predicted | Measured | Verdict |
| :-- | :-- | :-- | :-- |
| P1 | platform memory: Compose < 150 MB; k3s 0.6–1.2 GB; kubeadm 0.9–1.6 GB | Compose 24.0 MiB, k3s 598.9 MiB, kubeadm 426.6 MiB above the clean OS [`T1.<setup>.platform_cost_mib`] (MiB = 2^20 bytes; 598.9 MiB is 0.63 GB) | Compose right; k3s right, at the bottom edge of the range; **kubeadm wrong: it uses less memory than k3s** (k3s ships Traefik, metrics-server, local-path and CoreDNS; this kubeadm setup has CoreDNS and Flannel only). The stated falsifier (k3s under 3× Compose) did not occur |
| P2 | idle CPU: Compose < 1% of a core; k3s 3–8%; kubeadm 5–12% | 0.16%, 10.49%, 13.84% of one core above the clean OS [`T1.<setup>.platform_cost_cpu_pct`] | direction right; **wrong on both Kubernetes setups: both above their predicted ranges** |
| P3 | first crash back in < 3 s on all three | 0.45 s, 2.13 s, 2.04 s [`T3.<setup>.back_after_s_by_kill.1.median`] | right |
| P4 | Kubernetes waits longer each time, Compose does not; 5th crash in a row: Kubernetes > 30 s, Compose < 3 s | Compose 1.97 s; k3s 85.5 s; kubeadm 84.9 s [`T3.<setup>.back_after_s_by_kill.5.median`]; Compose's time also grows, from 0.45 s on the 1st crash [`T3.compose.back_after_s_by_kill`] | **partly wrong:** both numeric ranges right; wrong that Compose does not wait longer (it grows, but stays under 3 s) |
| P5 | after a reboot Compose answers first: < 20 s; k3s 30–90 s; kubeadm 40–120 s | Compose 9.4 s, k3s 26.0 s, kubeadm 43.9 s [`T4.<setup>.answered_after_reset_s.median`] | order right; Compose and kubeadm in range; **k3s wrong: faster than the predicted 30–90 s**. The stated falsifier (k3s within 10 s of Compose) did not occur |
| P6 | default updates fail some requests on all three; Compose 1–5 s of failures | failed requests of 3,000: Compose 24, k3s 33, kubeadm 42 (medians) [`T5.<setup>.default.failed_requests`]; longest stretch without a success: medians 0.28 s, 0.26 s, 0.34 s, worst run 0.52 s (Compose) [`T5.<setup>.default.longest_without_success_s`] | **partly wrong:** right that all three fail; Compose's window is far shorter than the predicted 1–5 s. Median failed requests are higher on Kubernetes than on Compose, but not in every run (kubeadm's run 2 failed 19, Compose 23–25) |
| P7 | best setups fail nothing | 0 failed in all 5 runs, all three setups [`T5.<setup>.best.failed_requests`] | right |
| P8 | a dead machine at Kubernetes defaults: app back after 5.5–6.5 min | requests fail until 351.2 s (k3s) and 348.6 s (kubeadm) after the power cut [`T6.<k8s>.default.last_failure_after_cut_s.median`] | right (about 5.8 min) |
| P9 | 2 replicas on 2 machines: 40–60 s of partial failures, no full outage | about half the requests fail until 45 s (k3s) / 45 s (kubeadm) after the cut [`T6.<k8s>.best.heavy_failure_until_s.median`]; never more than 0.3 s without a success [`T6.<k8s>.best.longest_without_success_s.max`]; 4.3% / 4.4% of all requests failed [`T6.<k8s>.best.failed_pct.median`] | **partly wrong:** right that there is no full outage and that the heavy phase ends when the node is marked NotReady; wrong on the duration: a trickle of timeouts lasts until about 150 s (below) |
| P10 | Compose on the dead machine stays down until it is back | down for the whole outage; answers 5.9 s after power returns [`T6.compose.default.answering_after_power_on_s.median`] | right |
| P11 | Kubernetes manifests 2–4× the lines of the Compose file | as run: default 82 vs 21 lines (3.9×), best 102 vs 47 (2.17×). Like for like, without the 5 lines in `bench/configs/k8s/db.yaml` that exist only for this test bench (pinning Postgres to `x86-vm-a`) and, for default, the 3-line database probe that the Compose default file lacks: 74 vs 21 (3.52×), 97 vs 47 (2.06×) [`T2.<tier>`] | right |

## Firm: all 5 runs agree

- **Crash loops.** Both back off, on very different scales. Kubernetes' restart back-off doubles; by the 5th crash in
  a row the app is down over 80 s on both Kubernetes setups in every run [`T3.<k8s>.back_after_s_by_kill.5.min`].
  With Docker the time to answer again also grows, from 0.45 s on the 1st crash to 1.97 s on the 5th
  [`T3.compose.back_after_s_by_kill`], but stays around 2 s. How much of that time is Docker's restart delay and how
  much is the app's own start was not measured. T3 times come from the 100 ms prober on `x86-vm-c`, from the moment
  the kill returned; the harness's own 200 ms wait loop gives the same picture [`T3.<setup>.wait_loop_s_by_kill`].
- **Updates.** Each tool's default update fails requests in every run; each tool's best setup fails none in every run.
  A one-line `curl` loop running beside the load generator saw failures in every default run and none in every best
  run [`T5.<setup>.<tier>.viewer_curl_failures`], so this simple check is enough to tell the two apart.
- **A dead machine.** With one replica, Kubernetes at defaults leaves the app down for about 6 minutes although a
  healthy machine is available (the default 300 s toleration plus the time to mark the node NotReady). Two replicas on
  two machines turn that into about 45 s in which roughly half the requests fail (until the node is marked NotReady),
  then a trickle of timeouts until about 150 s (below); the app is never fully down. Compose has no other machine to
  go to: the app is down until its machine is back.
- **No rebalancing after the outage.** Both pods stay on `x86-vm-a` after `x86-vm-b` returns
  (`results/*t6-best/run*-placement-after.txt`). This is by design: the scheduler places pods only when they are
  created; moving them back takes the Descheduler or a restart.
- **Idle cost.** Kubernetes costs hundreds of MiB and 10–14% of a core on an idle 2-vCPU VM; Compose's cost is barely
  measurable.

## Less firm, or unexplained

- **Compose's idle memory (24.0 MiB) is smaller than the clean OS's own run-to-run spread** (baseline min 398.2, max
  434.9 MiB [`T1.none.platform.mem_used_mib`]). "Compose costs almost nothing" holds; the ratio k3s / Compose
  (25.0× [`T1.k3s.platform_cost_vs_compose`]) is too noisy to rely on.
- **A trickle of timeouts after the node is marked NotReady.** With 2 replicas, after the heavy phase ends (~45 s) a
  few percent of requests still time out until about 150 s after the cut [`T6.<k8s>.best.last_failure_after_cut_s`],
  in every run on both Kubernetes setups. The cause was not measured. Plausible causes, not tested: connection-tracking
  entries on `x86-vm-a` still pointing at the dead pod, or the one surviving pod briefly overloaded (less likely, since
  the failures stop at ~150 s under the same load). A packet capture on `x86-vm-a` in that window would tell them apart.
- **The tuned variant (`tolerationSeconds: 30`) changed nothing for traffic.** Best and tuned fail the same
  [`T6.<k8s>.tuned`] because with 2 replicas the surviving pod already carries the traffic; the toleration only decides
  when the dead pod is replaced. The setting on a single replica, where it should shorten the ~6 minutes, was not
  measured.
- **Kubernetes' default update** fails a more variable number of requests (kubeadm 19–47
  [`T5.kubeadm.default.failed_requests`]) than Compose's.
- **Compose's best update is slower:** 12.7 s [`T5.compose.best.update_command_s.median`] (start, health check, drain
  hook) against 2.4 s for Kubernetes' rolling update; nothing fails in either.

## Where the runs differ from the plan

The first four were found in a trial run on 2026-11-15 and fixed before the measured runs (`methodology.md`, "Changes
after the trial").

1. **Traefik v3.7.19 instead of v3.5** in the Compose best tier: v3.5's Docker provider uses Docker API 1.24, which
   Docker 29 refuses, so v3.5 cannot route at all on this Docker version. The documented zero-downtime Compose setup
   stopped working with a routine Docker upgrade.
2. **The Kubernetes best tier's spread rule** is strict (`whenUnsatisfiable: DoNotSchedule`, `nodeTaintsPolicy: Honor`,
   `matchLabelKeys: [pod-template-hash]`) instead of the planned `ScheduleAnyway`. The soft rule let the scheduler put
   both pods on `x86-vm-b`, pulled there by the `PreferNoSchedule` preference that exists only so the single-pod tier
   starts on the machine that dies. The strict rule undoes that preference; it is not evidence that Kubernetes fails
   to spread pods on a cluster without it. Every run's placement is in its results folder.
3. **docker-rollout without `-p`:** v0.12 has no such option; the project name comes from `COMPOSE_PROJECT_NAME`.
4. **kubeadm's API server** was not yet up when the first test after a checkpoint restore began; the harness now waits
   until every node is Ready.
5. **T6 outage length:** 600 s for Kubernetes, 240 s for Compose, as planned (Compose cannot recover before power-on,
   so a longer outage only adds identical failures). **T6 failure counts and percentages are not comparable across
   tools:** the load ran 730 s for Kubernetes and 370 s for Compose, so both the count and the denominator differ.
   Compare how long the app was down and whether it came back on its own.
6. **T6 traffic path:** the client sends Kubernetes traffic to the NodePort on `x86-vm-a` (the machine that survives;
   kube-proxy there routes to either pod) and Compose traffic to `x86-vm-b` (the machine that dies; the Compose app
   runs there only). No load balancer in front of both machines was used. For Compose to survive a dead machine at
   all, it would need a second copy of the app on another machine and a load balancer in front of both.

## Data notes

- `env-*.json` is malformed in the 9 k3s folders (the `k3s_exec` field holds an unescaped backslash and newline). The
  versions are still readable as text; the analysis does not use these files. The harness is published as it ran, so
  this is not fixed in `bench/`.
- The k3s and kubeadm checkpoints still contain the earlier Traefik v3.5 image (loaded before the change); Kubernetes
  traffic never passes through Traefik, so this has no effect. k3s's bundled Traefik (3.7.15) runs as shipped, unused.
- Folder dates follow the VMs' UTC clock (runs after midnight UTC are dated 2026-11-16).
- T1 baseline memory drifts down across runs (run 1 highest); every setup was sampled the same way (5 min settle, 5
  min sample after a fresh boot).
- Trial runs are not published and no number here comes from them.
