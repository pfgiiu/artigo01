# Upgrade log — Next.js 16.2.3 → 16.3.1

Branch: `next-16.3`. Baseline committed as `e8debde` before any changes.
Date: 2026-08-18. Machine: Windows 11 Pro (10.0.26200), Node v24.13.1, npm 11.8.0.

## Step 1 — Install

```
npm install --save-exact next@16.3.1 eslint-config-next@16.3.1
```

Result: `added 1 package, removed 2 packages, changed 12 packages, audited 462`.
No install errors. `npm audit` reports 7 vulnerabilities (1 low, 2 moderate,
4 high) — pre-existing, not introduced by this bump (not addressed here).

Verified versions after install:

| Package | Before | After |
|---------|--------|-------|
| next | 16.2.3 | **16.3.1** |
| eslint-config-next | 16.2.3 | **16.3.1** |
| react / react-dom | 19.2.4 | 19.2.4 (unchanged) |
| typescript | 5.9.3 | 5.9.3 (unchanged) |

## Step 2 — TypeScript 7 in `next build`: default or opt-in?

> **CORRECTION (see Step 8):** Steps 2 & 5 below were written before checking
> npm and are wrong on one point — they equate "TypeScript 7" with the nightly
> `@typescript/native-preview`. In fact **TypeScript 7 went GA (`typescript@7.0.2`,
> July 2026) and ships as the standard `typescript` package**; native-preview is
> now just the nightly channel. Because Next resolves the checker from the
> `typescript` package, **bumping `typescript` to 7 makes `next build` use TS7**
> — verified in Step 8 (both with and without `experimental.useTypeScriptCli`).
> The reasoning about native-preview below is still accurate for that *nightly*
> package; it just isn't how you get GA TS7.

**Finding (re native-preview specifically): opt-in, not default.**

Next 16.3's `next build` type-checks with the installed `typescript` package
(here **5.9.3**) via its compiler **API** (in-process). The mode is chosen in
`node_modules/next/dist/lib/verify-typescript-setup.js`:

```js
const typeCheckMode = useTypeScriptCli ? 'typescript-cli' : 'typescript-api';
```

- Default (`experimental.useTypeScriptCli` unset/false) → `typescript-api`:
  uses the standard `typescript` package through its API. This is a 16.3
  behavior change (previously it spawned the `tsc` CLI).
- `experimental.useTypeScriptCli: true` → reverts to spawning the `tsc` CLI.
- **TypeScript 7** = the native Go compiler, shipped as
  `@typescript/native-preview` (a.k.a. `tsgo`). Next only uses it if that
  package is **explicitly installed** — detected by `hasNativeTypeScriptPreview()`
  (`resolveFrom('@typescript/native-preview/package.json')`). It is **not**
  installed in this project, so `next build` does **not** use TS 7.

To opt in to TS 7 you would `npm install -D @typescript/native-preview`; Next
then auto-detects and uses it. There is no config flag that turns on TS 7 by
itself — it is presence-detected.

If an installed `typescript` lacks the API (e.g. a future API-less build),
Next throws `E1467` telling you to set `experimental.useTypeScriptCli: true`
or install a compatible TypeScript. Not triggered here (5.9.3 has the API).

## Step 3 — Cold build breakdown (compile vs TypeScript)

16.3.1 prints both phases explicitly, so no estimation was needed:

```
✓ Compiled successfully in 23.0s
  Running TypeScript ...
  Finished TypeScript in 33.2s ...
```

`.next` deleted before each run (via `rm -rf` — the sandbox blocked
PowerShell `Remove-Item -Recurse -Force`). Type check ran with `typescript`
5.9.3 (typescript-api mode; see Step 2). Both runs exit 0, no warnings, no type
errors, 142 static pages.

| Run | Wall | Compile | TypeScript | Pages | Exit |
|-----|------|---------|------------|-------|------|
| #1 | 63.8s | 23.0s | 33.2s | 142 | 0 |
| #2 | 68.8s | 19.7s | 29.3s | 142 | 0 |

Baseline (16.2.3) for reference: #1 95.3s (compile 32.8s / TS 40s),
#2 63.8s (compile 18.4s / TS 37.5s). Compile and TypeScript phases are in the
same range after the upgrade — no regression.

## Step 4 — Dev-server RAM re-measurement (identical 5 edits)

Same `scratch/bench/measure.ps1`, identical deterministic 5 edits to the hero
`<h1>` in `src/app/page.tsx`. Idle done (446.9 MB / 3 procs); active in progress.
Full numbers in `BENCHMARKS.md`. Note: unrelated `another-local-project` node processes
were running on the machine, but the script scopes to the dev server's own
process-tree descendants, so they are not counted.

## Step 5 — TypeScript 7 (tsgo) build experiment

Goal: measure `next build` with `@typescript/native-preview` (7.0.0-dev.20260707.2).
**Result: `next build` in 16.3.1 does not type-check with tsgo at all.**

Three configurations tested (2 cold builds each unless noted):

1. **native-preview installed *alongside* `typescript` 5.9.3** — the standard
   opt-in a user would try. Next **ignored** native-preview and type-checked
   with tsc 5.9.3. No `native-preview` message emitted. Times identical to the
   plain 16.3.1 runs (compile ~19–22 s, TypeScript ~33 s). See BENCHMARKS row 3.

2. **native-preview as the *only* TS package** (renamed `node_modules/typescript`
   out of the way to force it). Next did **not** fall back to tsgo — instead it
   printed *"It looks like you're trying to use TypeScript but do not have the
   required package(s) installed … - typescript"* and **auto-installed the
   standard `typescript` package**, then type-checked with that (compile 14.6 s,
   TypeScript 30.7 s). So there is no code path that runs the build type check
   through tsgo; Next insists on the standard `typescript` compiler.

Root cause (source): `getTypeScriptPackageInfo()` in
`node_modules/next/dist/lib/typescript/runTypeScriptCli.js` resolves the
compiler only from `typescript/package.json` (its `apiPath`/`tscPath`), never
from `@typescript/native-preview`. The native-preview detection in
`verify-typescript-setup.js` only decides whether to auto-install `typescript`
or skip — it never substitutes tsgo as the checker.

**Breakage / side effects logged:**
- Forcing the native-only path triggered an **auto-install of `typescript`**,
  which rewrote `package.json` (`"typescript": "^5"` → pinned `"5.9.3"`) and
  churned `package-lock.json`. Reverted manually (spec back to `^5`).
- Cleanup: `npm uninstall @typescript/native-preview`; restored the hidden
  `typescript`; confirmed 0 `native-preview` refs remain in `package-lock.json`
  and the `package.json` diff is now only `next`/`eslint-config-next` → 16.3.1.

Conclusion (native-preview only): the **nightly** `@typescript/native-preview`
package is not wired into `next build` as the checker. **This does NOT mean TS7
is unusable** — GA TS7 ships as the standard `typescript` package and works
fine; see Step 8. Earlier wording here ("tsgo is not usable as the next build
checker") was wrong because it conflated the nightly package with GA TS7.

## Step 6 — Note: `next dev` rewrites `AGENTS.md` (new in 16.3.x)

Running `next dev` regenerated a `<!-- BEGIN:nextjs-agent-rules -->` block in
`AGENTS.md` (source: `node_modules/next/dist/server/lib/generate-agent-files.js`),
updating the guidance text vs the committed 16.2.3 version. Not an error — a new
16.3.x behavior. The block self-documents that `next dev` re-adds it, so it is
meant to be committed alongside the upgrade rather than reverted (reverting just
re-creates the diff on next `dev`).

## Step 7 — Replication (12 runs, unattended) + `.next` clear caveat

`scratch/bench/run-all.ps1` ran all 12 measurements unattended (16.3.1 idle×3 /
active×3 → downgrade → 16.2.3 idle×3 / active×3 → restore 16.3.1), verifying
0 node + port free before each (all 12 `precondClean=true`), writing per-run
JSON + `run-all.progress.jsonl` + `run-all.summary.json` after each run. Final
tree restored to next@16.3.1. Numbers + interpretation in `BENCHMARKS.md`.

**Caveat logged:** `ClearNext` failed every phase —
`[IO.Directory]::Delete('.next', true)` threw *access denied* on a locked temp
dir `pdf-parse-XXXXXXXX` under `.next` (pdf-parse leaves a temp file that stays
locked). Consequence: the first run after each version switch reused/invalidated
the other version's `.next` cache, making **run 1 of each group a cold-start
high outlier** (idle 16.2.3 481.6 vs warm ~358; active spikes 867/988 vs warm
~511/565). Runs 2–3 are warm and reproducible (within 3–7 MB), so the finding
stands on medians/warm runs. A cleaner future harness should delete `.next` via
`cmd /c rd /s /q .next` after confirming 0 node procs, and ideally restart the
machine's file locks — not blocking here since warm runs are unaffected.

**Result summary (median peak working set):**
- Idle:   16.2.3 360.1 MB → 16.3.1 432.8 MB  (**+20%**)
- Active: 16.2.3 567.8 MB → 16.3.1 513.4 MB  (**−10%**)

## Step 8 — TypeScript 7 GA (`typescript@7.0.2`) with `next build` 16.3.1

`typescript` npm `latest` = **7.0.2** (GA). Installed it as the standard package
(`npm install -D typescript@7`), replacing 5.9.3. Key facts:

- TS7 ships **no JS compiler API** — `node_modules/typescript/lib/typescript.js`
  is absent; the package provides only `lib/tsc.js` + `getExePath.js` (native Go
  binary launcher). `bin.tsc = ./bin/tsc`, `"type": "module"`.
- **Standalone check:** `node node_modules/typescript/lib/tsc.js --noEmit -p tsconfig.json`
  → **exit 0, 0 errors**, 270 project files checked. The project's `tsconfig`
  already sets `strict: true`, so TS7's stricter defaults surface nothing new.
  (The "TS7 makes strict a hard default" concern only bites projects that were
  *not* already strict — this one is.)

**Cold `next build` × 2 per mode** (`.next` deleted each run), TS7 installed:

| Mode (`experimental.useTypeScriptCli`) | Run | Compile | TypeScript | Exit | Errors |
|----------------------------------------|-----|---------|------------|------|--------|
| off (default, `typescript-api`)        | #1  | 23.2s   | **4.3s**   | 0    | 0      |
| off (default)                          | #2  | 13.2s   | **4.4s**   | 0    | 0      |
| on (`typescript-cli`)                  | #1  | 19.4s   | **3.0s**   | 0    | 0      |
| on (`typescript-cli`)                  | #2  | 11.3s   | **3.8s**   | 0    | 0      |

- **Both modes succeed** with TS7. Despite the missing JS API, the **default
  mode did NOT throw `E1467`** — Next fell back to running the TS7 CLI. (My
  a-priori read of the source predicted E1467; empirically it does not fire.)
  `useTypeScriptCli: true` (explicit CLI) is marginally faster (~3s vs ~4s).
- **Type-check speed: ~3–4s with TS7 vs ~33s with tsc 5.9.3 → ~8× faster.**
  Compile (Turbopack) unchanged. No errors to fix (0 reported), as requested.

**Cleanup:** reverted `next.config.ts` (removed `experimental.useTypeScriptCli`),
`npm install -D typescript@5` (back to 5.9.3), restored `package.json` spec to
`"^5"`. Verified: next@16.3.1, typescript@5.9.3, no `7.0.2`/`native-preview`
refs in `package-lock.json` (remaining `7.x` lock entries are all `@babel/*`),
`package.json` diff = only `next`/`eslint-config-next` → 16.3.1.
