# XRouter FreePI — Deploy Repo

Self-contained standalone build, ready for Coolify / Docker.

## Build (upstream)

```bash
cd /tmp/xrouter-src
npm install
npm run build:standalone
npm run pack:standalone
cp xrouter-standalone.tar.gz /path/to/xrouter-freepi/
```

## Update tarball

```bash
cd /home/dapzero/docker/xrouter-freepi
git lfs pull # or: git lfs checkout
git add xrouter-standalone.tar.gz
git commit -m "update: xrouter-standalone tarball"
git push
```

Coolify / Docker will rebuild on next deploy.

## Run locally (dev)

```bash
docker compose up -d --build
curl http://127.0.0.1:3000/api/health # →200
curl http://127.0.0.1:3000/ # →307 → /dashboard
```

## Coolify deploy

1. **Add Service** → **Docker Compose**
2. Point to this repo
3. Mount persistent volume for `DATA_DIR` (`/app/data`)
4. Env: `PORT=3000`, `HOSTNAME=0.0.0.0`, `DATA_DIR=/app/data`, `TRUST_PROXY=true`
5. Deploy

## Env vars

| Var | Default | Notes |
|-----|---------|-------|
| `PORT` | `3000` | Listen port |
| `HOSTNAME` | `0.0.0.0` | Bind address |
| `DATA_DIR` | `/app/data` | SQLite DB + uploads (persistent) |
| `TRUST_PROXY` | `true` | Honor `X-Forwarded-For` behind proxy |
| `NODE_ENV` | `production` | |

## Smoke test

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/api/health   # →200
curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' http://<host>:3000/   # →307 /dashboard
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/api/keys        # →401
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/login           # →200
```
