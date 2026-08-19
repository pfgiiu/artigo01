# Next.js 16.2.3 → 16.3.1 benchmark artifacts

Reproducibility artifacts for an independent benchmark of a **real production
Next.js application** upgraded from **16.2.3 to 16.3.1** — dev-server memory,
cold-build times, and a TypeScript 7 build test. This repo contains the
measurement scripts, the raw per-run data, and the written-up results. It does
**not** contain the application source.

## Contents

| File | What it is |
|------|------------|
| `measure.ps1` | Measures one dev-server scenario (idle or active HMR): starts `npm run dev`, tracks peak working set across the dev Node process tree, and for the active scenario makes timed edits + GETs. Writes a per-run JSON. |
| `run-all.ps1` | Orchestrates the full 12-run replication: idle×3 / active×3 on each of two Next versions, switching versions unattended, verifying a clean machine before each run, and writing results after every run. |
| `run_<ver>_<scenario>_<n>.json` | Raw output of each run (12 files): peak working set, process count, and (active) per-edit recompile/steady GET timings. |
| `BENCHMARKS.md` | Full results: RAM (replicated 3×), cold-build compile-vs-typecheck tables, and the TypeScript 7 comparison. |
| `ERRORS.md` | Step-by-step upgrade log, including findings, one corrected conclusion, and caveats. |

## Requirements

- **Windows** with **PowerShell 5.1+** (the RAM metric uses `PeakWorkingSet64`,
  which is Windows-specific).
- **Node.js** and a Next.js project with `npm run dev` and `npm run build`.
- Measurements assume the dev server listens on **port 3000** (Next's default).

## Running against your own Next.js project

1. **Point the scripts at your app.** Edit the `$proj` variable at the top of
   `measure.ps1` (and `run-all.ps1`) to your project root:
   ```powershell
   $proj = 'C:\path\to\your-nextjs-app'
   ```
2. **Set the edit target (active scenario only).** `measure.ps1` simulates HMR
   by editing one string in a mounted component and reloading. Set:
   - `$target` — the file to edit (default `src\app\page.tsx`).
   - `$anchor` — a piece of text that currently exists in that component. The
     script replaces it with `"$anchor (edit N)"` on each edit and restores the
     file afterward via `git checkout`, so the target file must be tracked and
     clean.
3. **Run a single scenario:**
   ```powershell
   # 10-minute idle measurement
   ./measure.ps1 -Scenario idle   -DurationSec 600 -OutFile idle.json
   # 10-minute active HMR session (5 edits, ~2 min apart)
   ./measure.ps1 -Scenario active -DurationSec 600 -OutFile active.json
   ```
   Output JSON includes `peakWorkingSetSumMB`, `devNodeProcCount`, and — for
   active runs — `recompileGets`, `steadyGets`, and `steadyMedianMs`.
4. **Run the full replication (optional).** `run-all.ps1` runs idle×3 / active×3
   per version and switches versions with `npm install`. The version labels
   (`16.3.1`, `16.2.3`) are set in the `$phases` list near the bottom — change
   them to the versions you want to compare. It verifies **0 Node processes +
   free port** before each run and writes `run-all.progress.jsonl` /
   `run-all.summary.json` after every run, so a crash loses nothing.
   ```powershell
   ./run-all.ps1 -Runs 3 -DurationSec 600
   ```

## Method notes

- **Peak working set** is the sum of `PeakWorkingSet64` across the dev server's
  own Node process tree (child processes only), so unrelated Node processes on
  the machine are not counted.
- Run **1 of a fresh state is a cold-start outlier**; report medians or the warm
  (2nd–3rd) runs. See the reproducibility discussion in `BENCHMARKS.md`.
- All numbers come from a single machine (Windows 11, Node v24.13.1); treat them
  as one data point, not a universal benchmark.

## Headline results

- **Dev-server idle memory:** ~+20% on 16.3.1 (regression on this app).
- **Active HMR memory:** ~−10% on 16.3.1 (improvement under load).
- **Type checking with TypeScript 7** (`typescript@7.0.2`, GA): build type-check
  dropped from ~33s to ~3–4s (~8× faster), 0 errors on this already-`strict`
  project.

Full tables and caveats in [`BENCHMARKS.md`](./BENCHMARKS.md) and
[`ERRORS.md`](./ERRORS.md).
