# Plan: Fix XRouter standalone deploy + reproducible build

## Context / what's broken
The XRouter Next.js standalone build (`/tmp/xrouter-src/.next/standalone/`) does **not** run on
its own. Two runtime-only dependency classes are missing because Next's `output: "standalone"`
trace only keeps *build-time* imports, and the auth guard loads its module graph *at request time*
via a custom `node --import` loader hook (`scripts/auth-guard-hooks.mjs`):

1. **`src/` source tree** — the hook `require()`s `dashboardGuard.js` → `@/lib/localDb`,
   `@/lib/auth/*`, `@/shared/utils/*`. These were copied file-by-file, not as a tree.
2. **Full `node_modules/`** — runtime-only deps (e.g. `jose` via `dashboardSession.js`) are
   pruned from the trace. A fresh extract crashed: `Cannot find package 'jose'`.

Proven working state (manual copy, port 20131, fresh extract): all 4 routes correct
(`/api/health` 200, `/` 307→/dashboard, `/api/keys` 401, `/login` 200), guard loads
(`[DB] Driver: node:sqlite`), no `jose` error. Deliverable already built:
`/tmp/xfp/xrouter-standalone.tar.gz` (226M, sha256 `e457abdc…`).

## Fix (3 edits, all in `/tmp/xrouter-src`)

### 1. `scripts/copy-standalone-assets.mjs` — make the standalone build self-contained
This runs as `postbuild`. Extend it (after the existing `dashboardGuard.js` single-file copy) to
copy whole trees so the hook's runtime `require()`s resolve:
- `src/` → `standalone/src/` (whole tree; subsumes the individual file copies)
- `scripts/` → `standalone/scripts/` (the hook + helpers)
- `node_modules/` → `standalone/node_modules/` (full repo copy; guarantees `jose`, `lru-cache`,
  `node:sqlite`-adjacent pkgs, `wreq-js`, etc. all resolve without walking up to the project root)

Keep the existing `custom-server.js`, `.next/server`, `.next/static`, `public`, and the
`server.js` require-hook injection as-is.

### 2. `package.json` — add a one-shot `build:standalone` script
npm fires `postbuild` only for the **literal** `build` script name, not aliases — confirmed
(npm 12.2.3, `postbuild` logged under `build`). So chain the copy step explicitly:
```
"build:standalone": "next build --webpack && node scripts/copy-standalone-assets.mjs"
```
This is idempotent (postbuild re-running is harmless) and produces a runnable `.next/standalone/`.
Then a tar helper:
```
"pack:standalone": "tar --exclude='./data' -czf xrouter-standalone.tar.gz -C .next/standalone ."
```

### 3. `STANDALONE.md` (new) — deploy README
- `npm install && npm run build` → produces runnable `.next/standalone/`
- `tar --exclude='./data' -czf xrouter-standalone.tar.gz -C .next/standalone .`
- Run: `node custom-server.js` (env: `PORT`, `HOSTNAME`, `DATA_DIR`, `TRUST_PROXY`)
- Smoke test: `curl /api/health` → 200; `/` → 307→/dashboard
- Note the env contract: guard reads `DATA_DIR` for the sqlite db; `TRUST_PROXY` for X-Forwarded-For.

## Hook resolution model (why whole-tree copy is correct)
`ROOT` = dir containing `scripts/` (= standalone root).
- `@/lib/x` → `ROOT/src/lib/x.js` (real path; no webpack alias at runtime)
- `next/server` → `ROOT/node_modules/next/server.js` else built-in `NextResponse` shim
- `node-machine-id` → CJS shim via `createRequire(ROOT)`
- `uuid` → real pkg else `crypto.randomUUID` shim
So the standalone root needs exactly: `src/`, `scripts/`, `node_modules/`, `custom-server.js`,
`.next/server`, `.next/static`, `public`.

## Verification (gate before declaring done)
1. `npm install && npm run build` (postbuild copies the trees)
2. `tar --exclude='./data' -czf /tmp/xfp/xrouter-standalone.tar.gz -C .next/standalone .`
3. Fresh extract to a clean dir, `node custom-server.js` on a test port
4. Assert: `/api/health` 200, `/` 307→/dashboard, `/api/keys` 401, `/login` 200,
   log shows `[DB] Driver: node:sqlite`, **no** `Cannot find package 'jose'`.
5. Confirm tarball sha + size; record both in the deliverable note.

## Risks / tradeoffs
- Full `node_modules` copy = 852M (tarball 226M). Acceptable for self-containment; alternative
  (prune to runtime deps) is fragile and is what bit us twice. Lazy choice: full copy.
- `postbuild` binding: if Next only fires `postbuild` for the literal `build` script name, the
  alias won't trigger it → chain the copy step explicitly in `build:standalone` (handled in step 2).
- `data/` excluded from tarball (per-request db dir); created at runtime under `DATA_DIR`.
