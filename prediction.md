# Predictions

Written 2026-11-13, **before any run**, from published figures and judgement. These are predictions, not results; the
results are reported next to them in `NUANCES.md`, right or wrong. Tests and terms: `methodology.md`. "Compose" is
Docker Compose; "k3s" and "kubeadm" are the two Kubernetes setups. All on the same VM size.

| # | Prediction | Expected | Would be wrong if |
| :-- | :-- | :-- | :-- |
| P1 | The platform alone (no app) costs far more memory as Kubernetes | Compose under 150 MB; k3s 0.6–1.2 GB; kubeadm 0.9–1.6 GB | k3s under 3× Compose |
| P2 | The platform alone costs more idle CPU as Kubernetes | Compose under 1% of a core; k3s 3–8%; kubeadm 5–12% | k3s under 2% |
| P3 | A crashed app process comes back about as fast on all three | each under 3 s, first crash | a gap over 5 s between tools |
| P4 | Crashing again and again, Kubernetes waits longer each time (back-off), Compose does not | 5th crash in a row: Kubernetes over 30 s, Compose under 3 s | both under 5 s |
| P5 | After a reboot, Compose answers first | Compose under 20 s after boot; k3s 30–90 s; kubeadm 40–120 s | k3s within 10 s of Compose |
| P6 | An update with each tool's defaults fails some requests on all three | Compose: 1–5 s of failures; Kubernetes (1 replica, no probe): under 2 s of failures | Compose has none |
| P7 | With each tool's best setup, updates fail no requests | Kubernetes (probe + preStop): 0; Compose + docker-rollout + drain: 0–5 failed of the run | Kubernetes best setup fails over 5 |
| P8 | When a machine dies, Kubernetes at defaults takes minutes to bring the app back | 5.5–6.5 minutes (50 s + 300 s + start) | under 2 minutes |
| P9 | With 2 replicas on 2 machines, part of the traffic still fails until the dead node is marked not ready | about 40–60 s of partial failures, no full outage | no failures at all |
| P10 | Compose on the dead machine stays down until that machine is back | down for the whole outage | anything restarts it elsewhere |
| P11 | Kubernetes needs more configuration for the same app | manifests 2–4× the lines of the Compose file | under 1.5× |

**Least certain:** P1 and P2 (single-node k3s has no published figure; it may be well under 1 GB) and P6 (how fast a
small app starts decides whether Kubernetes' default update fails anything).

*Edited 2026-11-16 for publication: the introduction was reworded and one closing paragraph that was not a prediction
was removed. The table and the "least certain" note are unchanged.*
