# Editorial log

Reviews and checks of this work, in order. Each independent review is a separate AI review session given only the
files, with no prior context; the trial run is a run of the harness, not a review. Every finding was checked against
the code or the data before anything was changed.

| Date | Event | Outcome |
| :-- | :-- | :-- |
| 2026-11-13 | Independent review 1 of the harness, before any run: scripts, configs, test logic | 15 findings (5 blocker, 7 major, 3 minor); 10 confirmed or plausible and fixed (stale SSH connections after a hard reset, reused results folders, the T5 version check, T6 power marks, the cgroup breakdown for containers, among others); 1 judged unlikely (missing CNI plugins), guarded against anyway; 3 checked and found wrong (a missing docker-rollout option, two missing Hyper-V commands); 1 partly right, fixed anyway |
| 2026-11-13 | Independent review 2 of the harness, after those fixes | 6 findings (3 blocker, 2 major, 1 minor); 4 confirmed and fixed (checksum paths, T6 power-on and recovery timing, Docker group membership, a stale variable in T6); 1 checked and found wrong (a k3s syntax error); 1 uncertain, made robust |
| 2026-11-15 | Trial run of every test, once | 4 harness problems found and fixed before the measured runs (`methodology.md`, "Changes after the trial") |
| 2026-11-16 | Independent review 1 of the analysis and findings: metric definitions, hand recomputation from the raw files, fairness, overclaims | 12 findings (3 blocker, 5 major, 4 minor), all confirmed: three overstated sentences, T3 timed from the coarser wait loop instead of the 100 ms prober, the power-on recovery metric, edge cases in the outage metric, bench-only lines in the Kubernetes line count, and missing context; all fixed |
| 2026-11-16 | Independent review 2 of the analysis, after those fixes | every earlier fix confirmed; hand recomputations of T3, T4, T5 and T6 values matched; 6 new findings: 4 fixed (a prediction verdict, comparability of T6 percentages, the T6 traffic path, a docstring), 1 reworded (Docker restart delay versus app start, which was not measured), 1 not applicable (a path that differed only in the reviewer's copy) |
| 2026-11-16 | Independent review of this repository before publication, in two parts (numbers; text, links, privacy and licences), each repeated until it found nothing: 3 rounds for numbers, 4 for text | numbers part: hand recomputations from the raw files matched; four prediction verdicts were too kind (P2, P4, P6, P9; now "wrong" or "partly wrong"), one overclaim (Kubernetes' default update failing more requests than Compose's in every run), config paths and request counts in `findings.json`, and an output order that depended on the Python process (now fixed, so `findings.json` reproduces exactly); 2 findings rejected with reasons. Text part: the data licence had been copied from another study (replaced); missing run instructions and out-of-date references in `bench/` (described in `README.md`, since `bench/` is published as it ran); no personal data or secrets found |

## Corrections

- 2026-11-13: after harness review 1, a `-p` option was added to the docker-rollout call; docker-rollout v0.12 has no
  such option, and the trial on 2026-11-15 caught it. Removed before the measured runs.
- 2026-11-16: T3 times in the first analysis came from the harness's 200 ms wait loop; they now come from the 100 ms
  prober, as `methodology.md` specifies. Every prediction verdict stayed the same.
- 2026-11-16: `prediction.md` was edited for publication after the runs: the introduction was reworded and one closing
  paragraph about presenting the results (not a prediction) was removed. The predictions table and the "least
  certain" note are exactly as written on 2026-11-13; the note at the end of `prediction.md` says so.
