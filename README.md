# XRouter FreePI — Deploy Repo

Self-contained standalone build, ready for Coolify / Docker.

Two services (see `docker-compose.yml`):

| Service | Image | Port (host → container) | Purpose |
|---|---|---|---|
| `xrouter-core` | `Dockerfile.go` — `FROM scratch`, static Go binary | `8081 → 8080` | API proxy, model routing, OAuth |
| `xrouter-dashboard` | `Dockerfile` — `node:24-bookworm-slim` | `3000 → 3000` | Next.js web UI, auth guard |

Both carry a liveness `HEALTHCHECK`; the dashboard starts only after core reports `healthy`
(`depends_on: condition: service_healthy`). `docker compose ps` shows `(healthy)` for both.

## Runtime notes

- **Dashboard base is `node:24-bookworm-slim` (glibc), not alpine.** The bundled native modules —
  `sharp` and `wreq-js` — ship glibc binaries only, and `node:sqlite` (built into Node ≥ 22.5) is
  the database driver. Node 24 also skips `better-sqlite3` entirely, which is intentional
  (`src/lib/db/driver.js`): its addon is source-only in the tarball and would otherwise log
  `Could not locate the bindings file`.
- `fontconfig` (with DejaVu faces) is installed for `sharp`: the voucher anti-abuse engine renders
  SVG text for OCR hardening.
- `TZ` is not baked; container time is UTC unless you set it.
- The tarball carries `src/package.json` = `{"type":"module"}` so `custom-server.js` can load
  `src/**/*.js` raw as ESM without `MODULE_TYPELESS_PACKAGE_JSON` warnings.

## Build (upstream)

```bash
cd /tmp/xrouter-src
npm install
npm run build:standalone          # next build --webpack + copy-standalone-assets.mjs
```

`build:standalone` copies `src/`, `scripts/`, the full `node_modules/`, `public/`, `.next/server`
and `.next/static` into `.next/standalone/`, making the tree self-contained for the request-time
loader hook (`scripts/auth-guard-hooks.mjs`) used by the auth guard.

Then declare the ESM scope **in the built tree** and pack:

```bash
printf '{"type":"module"}\n' > .next/standalone/src/package.json
tar --exclude='./data' -czf /path/to/xrouter-freepi/xrouter-standalone.tar.gz \
  -C .next/standalone .
```

Why after the build: adding `src/package.json` to the source tree before `next build` breaks
webpack — 23 `src/**/*.js` files are CommonJS and resolved through `require()`. The file is only
read at runtime by the raw `import()` in `custom-server.js`, so injecting it into `.next/standalone`
is the correct place. Do **not** set `"type"` in the standalone root `package.json`:
`custom-server.js` is CommonJS and the auth guard fails closed (503) if the root scope changes.

## Update tarball

The ~236 MB tarball is tracked with Git LFS (see `.gitattributes`).

```bash
cd /home/dapzero/docker/xrouter-freepi
git lfs pull                      # fetch the current object if missing
cp /path/to/new/xrouter-standalone.tar.gz .
git add xrouter-standalone.tar.gz
git commit -m "update: xrouter-standalone tarball"
git push
```

Coolify / Docker rebuilds on the next deploy.

## Run locally

```bash
docker compose up -d --build
docker compose ps                 # both services "Up … (healthy)"
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:3000/api/health   # 200
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' http://127.0.0.1:3000/   # 307 /dashboard
curl -s -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8081/api/health   # 200 (core)
```

Health probe details:

- core: static Go probe `bin/healthprobe` — `GET http://127.0.0.1:$PORT/api/health`, 2xx passes
  (the `scratch` image has no shell, so the probe is a committed static binary; rebuild it with
  `docker run --rm -v "$PWD/bin":/out -e CGO_ENABLED=0 -e GOOS=linux -e GOARCH=amd64 \
  golang:1.23-alpine go build -ldflags='-s -w' -o /out/healthprobe /out/healthprobe.go`)
- dashboard: `node -e` probe on `GET /api/health`; `200`/`204`/`503` all count as alive
  (503 = auth guard fail-closed while node is still serving).

## Coolify deploy

1. **Add Service** → **Docker Compose**
2. Point to this repo
3. Mount persistent volume for `DATA_DIR` (`/app/data` for the dashboard, `/data` for core)
4. Env: `PORT=3000`, `HOSTNAME=0.0.0.0`, `DATA_DIR=/app/data`, `TRUST_PROXY=true`
5. Deploy

## Env vars

| Var | Default | Notes |
|-----|---------|-------|
| `PORT` | `3000` | Dashboard listen port (core uses `8080`) |
| `HOSTNAME` | `0.0.0.0` | Bind address |
| `DATA_DIR` | `/app/data` | SQLite DB + uploads (persistent) |
| `TRUST_PROXY` | `true` | Honor `X-Forwarded-For` behind proxy |
| `NODE_ENV` | `production` | |
| `NODE_OPTIONS` | `--expose-gc --max-old-space-size=512 --disable-warning=MODULE_TYPELESS_PACKAGE_JSON` | Set in the image; override only with cause |
| `FREEPI_CLI_VERSION` | `0.6.28` | FreePI `x-client-version`; raise it when upstream's 426 names a higher minimum (the executor also self-lifts at runtime) |

## Smoke test

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/api/health        # 200
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' http://<host>:3000/  # 307 /dashboard
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/api/keys          # 401
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/login             # 200
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/api/vouchers/claim # 200
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:8081/api/health       # 200 (core)
```

Expected container log lines on a healthy dashboard:

```
[DB] Driver: node:sqlite | file: /app/data/db/data.sqlite
[DatabaseMaintenance] Pruned … Vacuum OK.
```

## Repo layout

```
Dockerfile                  dashboard image (node:24-bookworm-slim + fontconfig)
Dockerfile.go               core image (FROM scratch, static binary)
bin/xrouter-linux-amd64     core binary
bin/healthprobe{,go}        static HTTP liveness probe for core
docker-compose.yml          two services, healthchecks, shared data volume
xrouter-standalone.tar.gz   dashboard standalone build (Git LFS)
```
