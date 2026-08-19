# Benchmarks — Next.js 16.2.3 → 16.3.1 upgrade

Machine: Windows 11 Pro (10.0.26200), Node v24.13.1, npm 11.8.0.
Branch: `next-16.3` (created from `main`).

> Note on scope: this project was already migrated 15 → 16. This is a real
> **16.2.3 → 16.3.1** minor upgrade, not a 15 → 16 upgrade.

## Baseline (before — Next.js 16.2.3)

### Environment
| Tool | Version | Requirement | OK |
|------|---------|-------------|----|
| Node | v24.13.1 | ≥ 20.9 | ✅ |
| TypeScript | 5.9.3 | ≥ 5.1 | ✅ |
| npm | 11.8.0 | — | — |

### Package versions
| Package | Version |
|---------|---------|
| next | 16.2.3 |
| react | 19.2.4 |
| react-dom | 19.2.4 |

### Cold `npm run build` (`.next` deleted before each run)
| Run | Time | Exit | Notes |
|-----|------|------|-------|
| #1 | 95.3s | 0 | Compiled 32.8s, TypeScript 40s, 142 static pages. No warnings. |
| #2 | 63.8s | 0 | Compiled 18.4s, TypeScript 37.5s (OS file cache warm). No warnings. |

### Dev server peak RAM
On Windows there is no RSS; the equivalent is `WorkingSet64` (peak =
`PeakWorkingSet64`). Peak values below are the **sum** across all dev node
process(es). Two scenarios are recorded because the 16.3 memory claim concerns
long HMR sessions, not idle servers.

**Scenario A — Idle (10 min, no HTTP requests)**
`npm run dev` started fresh, left idle for 10 minutes, then stopped.

| Metric | Value |
|--------|-------|
| Peak working set (idle, 10 min) | **355.7 MB** (373,010,432 bytes) |
| Dev node process count | 3 (238.1 + 65.2 + 52.4 MB) |

**Scenario B — Active HMR session (10 min, edit every ~2 min)**
`npm run dev` started fresh, target route loaded once (cold compile), then one
real edit made to a mounted component every ~2 minutes (5 edits, at ~t = 1, 3,
5, 7, 9 min). After each edit a GET forced the recompile, immediately followed
by a second GET to capture the steady-state (warm) time. File restored via
`git checkout` afterward.

- Target file edited: `src/app/page.tsx`
- Target route: `/`
- Edit made: hero `<h1>` text (line 179) replaced each time with a numbered variant.
- Edits made (verbatim, for reproducibility):
  1. `Hero heading (edit 1)`
  2. `Hero heading (edit 2)`
  3. `Hero heading (edit 3)`
  4. `Hero heading (edit 4)`
  5. `Hero heading (edit 5)`

| Metric | Value |
|--------|-------|
| Peak working set (active, 10 min, 5 edits) | **564.8 MB** (592,195,584 bytes) |
| Dev node process count | 3 (447.2 + 64.6 + 53.0 MB) |

#### Recompile & GET latency (baseline — 16.2.3)
Recompile time = wall-clock of the GET issued ~0.8 s after the edit (this GET
blocks on the on-demand recompile). Steady = a second GET immediately after,
served warm. The number in the dev-log line is Next's own per-request timing;
note Next logs route **compilation** separately, so the one-time cold compile
appears in wall-clock, not in the GET line (hence the 12.1 s vs 827 ms gap on
initial load). Small single-line edits recompile in well under a second.

| Event | Recompile GET (wall) | Steady GET | Dev-log line (recompile GET) |
|-------|----------------------|------------|------------------------------|
| Initial cold load (`/`) | 12.1 s | — | `GET / 200 in 827ms (next.js: 96ms, proxy.ts: 504ms, application-code: 226ms)` |
| Edit 1 | 248 ms | 59 ms | `GET / 200 in 190ms (next.js: 48ms, proxy.ts: 41ms, application-code: 101ms)` |
| Edit 2 | 225 ms | 55 ms | `GET / 200 in 170ms (next.js: 40ms, proxy.ts: 37ms, application-code: 92ms)` |
| Edit 3 | 239 ms | 57 ms | `GET / 200 in 185ms (next.js: 47ms, proxy.ts: 41ms, application-code: 97ms)` |
| Edit 4 | 231 ms | 55 ms | `GET / 200 in 171ms (next.js: 42ms, proxy.ts: 37ms, application-code: 93ms)` |
| Edit 5 | 238 ms | 57 ms | `GET / 200 in 183ms (next.js: 48ms, proxy.ts: 39ms, application-code: 96ms)` |

Per-edit recompile GET (wall, median of 5): **238 ms** (range 225–248 ms).
Steady-state GET (warm, median of 5): **57 ms** (range 55–59 ms).

---

## After (Next.js 16.3.1)

### Dev server peak RAM — replicated, 3 runs per scenario per version

Both scenarios were run **3× on each version** (16.3.1 and 16.2.3) via
`scratch/bench/run-all.ps1`, which switches versions unattended and verifies
**0 node processes + port 3000 free before every run** (all 12 runs recorded
`precondClean=true`). Peak = sum of `PeakWorkingSet64` across the dev node tree.

**Idle (10 min, no requests) — peak MB**

| Version | run 1 | run 2 | run 3 | median | warm (2–3) | procs |
|---------|-------|-------|-------|--------|------------|-------|
| 16.2.3  | 481.6 | 360.1 | 357.3 | **360.1** | ~358.7 | 3 |
| 16.3.1  | 429.9 | 432.8 | 439.7 | **432.8** | ~436.3 | 3 |

**Active HMR (10 min, 5 edits) — peak MB**

| Version | run 1 | run 2 | run 3 | median | warm (2–3) | procs |
|---------|-------|-------|-------|--------|------------|-------|
| 16.2.3  | 988.4 | 562.4 | 567.8 | **567.8** | ~565.1 | 3–4 |
| 16.3.1  | 867.0 | 509.0 | 513.4 | **513.4** | ~511.2 | 3–4 |

**Findings (median / warm state):**
- **Idle: 16.3.1 uses more — 360 → 433 MB (≈ +20%).** The earlier single-run
  +26% is directionally confirmed; replicated magnitude is ~+20%.
- **Active HMR: 16.3.1 uses less — 568 → 513 MB (≈ −10%).** The sign flips under
  load — consistent with the 16.3 memory claim targeting long HMR sessions.

**On reproducibility:** runs 2–3 are tight (within 3–7 MB) and the two versions'
warm clusters do not overlap in either scenario → the differences are real, not
noise. **Run 1 of each group is a cold-start high outlier** (hence the large raw
`range`), because clearing `.next` between version phases failed (locked
`pdf-parse` temp file) so the first run after a switch rebuilt/invalidated the
other version's cache. Publish medians or warm runs; treat run 1 as warm-up.

### Recompile & GET latency (16.3.1) — representative warm run

From `run_16.3.1_active_3.json` (cache warm from prior runs, so lower than a
cold first edit). Recompile GET = wall-clock of the GET ~0.8 s after each edit;
steady = a second GET immediately after.

| Event | Recompile GET (wall) | Steady GET | Dev-log line (recompile GET) |
|-------|----------------------|------------|------------------------------|
| Initial load (`/`, warm `.next`) | 1417 ms | — | `GET / 200 in 512ms (next.js: 97ms, proxy.ts: 196ms, application-code: 219ms)` |
| Edit 1 | 99 ms | 49 ms | `GET / 200 in 59ms` |
| Edit 2 | 96 ms | 50 ms | `GET / 200 in 55ms` |
| Edit 3 | 115 ms | 52 ms | `GET / 200 in 57ms` |
| Edit 4 | 95 ms | 50 ms | `GET / 200 in 58ms` |
| Edit 5 | 96 ms | 50 ms | `GET / 200 in 58ms` |

Per-edit recompile GET (wall, median of 5): **96 ms**. Steady-state GET (warm,
median of 5): **50 ms**. Active steady-GET medians were stable across all runs
(16.3.1 ≈ 50–53 ms, 16.2.3 ≈ 55 ms).

---

## Cold build comparison — compile vs TypeScript, three configurations

`.next` deleted before every run. Compile time = `✓ Compiled successfully in Xs`;
TypeScript time = `Finished TypeScript in Xs` (16.3.1 prints both explicitly).
All runs exit 0, 142 static pages, no warnings/type errors.

| Config | Type checker | Run | Wall | Compile | TypeScript | Errors |
|--------|-------------|-----|------|---------|------------|--------|
| **16.2.3** | tsc 5.9.3 (CLI) | #1 | 95.3s | 32.8s | 40.0s | 0 |
| **16.2.3** | tsc 5.9.3 (CLI) | #2 | 63.8s | 18.4s | 37.5s | 0 |
| **16.3.1** | tsc 5.9.3 (API) | #1 | 63.8s | 23.0s | 33.2s | 0 |
| **16.3.1** | tsc 5.9.3 (API) | #2 | 68.8s | 19.7s | 29.3s | 0 |
| **16.3.1 + `typescript@7.0.2` (GA)** | TS7 native, default | #1 | 44.5s | 23.2s | **4.3s** | 0 |
| **16.3.1 + `typescript@7.0.2` (GA)** | TS7 native, default | #2 | 24.3s | 13.2s | **4.4s** | 0 |
| **16.3.1 + `typescript@7.0.2`, `useTypeScriptCli:true`** | TS7 native, CLI | #1 | 28.2s | 19.4s | **3.0s** | 0 |
| **16.3.1 + `typescript@7.0.2`, `useTypeScriptCli:true`** | TS7 native, CLI | #2 | 21.2s | 11.3s | **3.8s** | 0 |

**Key result — TypeScript 7 (GA) works and is ~8× faster at type-checking.**
TS7 went GA as the standard `typescript` package (`typescript@7.0.2`); Next
resolves the checker from that package, so bumping it is all it takes. The
type-check phase drops from **~33 s (tsc 5.9.3) to ~3–4 s (TS7)**; compile
(Turbopack) is unchanged. **0 type errors** — this project already sets
`strict: true`, so TS7's stricter defaults surface nothing new.

- Both modes build clean (exit 0). TS7 ships **no JS compiler API**
  (`lib/typescript.js` absent), yet the **default mode did not throw `E1467`** —
  Next fell back to the TS7 CLI. `experimental.useTypeScriptCli: true` (explicit
  CLI) is marginally faster (~3 s vs ~4 s).
- The standalone check (`tsc --noEmit`, 270 files) also reports **0 errors**.

> Not to be confused with the nightly `@typescript/native-preview` package,
> which is *not* wired into `next build` as the checker (it only influences
> whether Next auto-installs `typescript`). Full detail + an earlier incorrect
> conclusion (now corrected) in `ERRORS.md` Steps 2, 5, 8. TS7 was removed after
> testing; the shipped tree stays on `typescript@5.9.3`.

TypeScript-phase note: 16.2.3 spawned the `tsc` CLI; 16.3.1 defaults to the
compiler **API** with tsc 5.9.3 (`experimental.useTypeScriptCli` reverts to
CLI). The 16.2.3/16.3.1-on-5.9.3 rows are flat — no regression from the upgrade
itself; the big TS speedup comes only from moving to TS7.

---

## Methodology / reproducibility

RAM and latency were captured by `scratch/bench/measure.ps1`
(`-Scenario idle|active -DurationSec 600`). It starts `npm run dev`, waits for
`Ready`, tracks the dev **node** process tree (sum of `PeakWorkingSet64`), and —
for `active` — applies the 5 edits above on a ~2-min cadence, timing a
recompile GET (blocks on compile) and a steady GET after each, then restores
`src/app/page.tsx` via `git checkout`. Machine otherwise idle during runs.
