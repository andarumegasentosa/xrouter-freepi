# Plan: add Docker health checks to xrouter-freepi

## Context

Repo `xrouter-freepi` (docker-compose deploy of XRouter: Go core + Next.js dashboard) has two
services (`xrouter-core`, `xrouter-dashboard`) with `restart: unless-stopped` but **no**
`healthcheck:`. `restart` only fires on container exit, not on a live but stuck process.
Ask: add healthycheck (container health probes). End state: both services carry a
`healthcheck:` entry; `docker compose ps` reports `healthy` when the process answers.

Both probes are **liveness-only** by design: neither service has an external health
dependency (Go core health does not ping upstream providers; dashboard health is in-process
JSON), so a probe failure means "process itself stuck", which is what restart should catch.

## Findings (verified this session)

### Go core (`xrouter-core`, `Dockerfile.go` → `FROM scratch`, `ENTRYPOINT ["/xrouter"]`)

- `FROM scratch`: **no shell, no curl, no wget, no busybox, no ca-certificates, no tzdata.**
- Static Go binary. `PORT=8080` (compose env), `DATA_DIR=/data`.
- Binary has a gateway health handler (`strings` confirms symbols `(*Gateway).handleHealth`,
  `(*Gateway).handleModels`, chi router v5) plus a Telegram command description
  `` `/status` - Live system health, uptime & metrics ``. The exact HTTP mount path is
  **not** recoverable from the stripped binary (chi patterns not in the string table).
  Candidate paths: `/status`, `/health`, or a chi group. **The probe must not depend
  on the path** → TCP-level check.
- **`scratch` + probe binary problem:** the probe command runs without a shell, so
  `HEALTHCHECK CMD sh -c ...` is out. Need a static probe binary in the image
  (`COPY` it). Options: static `busybox` (has `nc`) or a tiny static Go probe.

### Dashboard (`xrouter-dashboard`, `Dockerfile` → `node:20-alpine`, `CMD node custom-server.js`)

- Extracts `xrouter-standalone.tar.gz` to `/app`, runs `custom-server.js` on port 3000.
- `alpine` **has a shell** (`/bin/sh`) → `HEALTHCHECK CMD sh -c` works. No curl/wget,
  but **node is present** → probe with node.
- **`/api/health` route exists** (extracted `.next/server/app/api/health/route.js` +
  its userland module): GET → `NextResponse.json({ok:true, port:process.env.PORT||"8080"})`,
  plus OPTIONS → 204. So `GET /api/health` → **200** when the app is up.
- **Auth guard sits in front** (`custom-server.js` wraps `http.createServer`;
  `runAuthGuard` → `getGuardModule()` loads `src/dashboardGuard.js`; `src/` **is** in
  the tarball). Guard `PUBLIC_API_PATHS` includes `"/api/health"` → pass-through to
  Next.js route. **Risk:** if guard module load fails, the guard **fails closed (503)**
  — container healthy-check would read 503 though node is alive.
- **Decision:** probe with node, accept **200 or 503** as "process alive" (liveness,
  not readiness).

## Approach

### 1. Go core: static Go probe binary + `HEALTHCHECK` in Dockerfile.go

**Resolved while executing:** the live path is **`GET /api/health` → 200**
(`{"engine":"golang","ok":true,...}`); `/health`, `/status`, `/readyz` are 404. The probe
was therefore switched from TCP-dial to the HTTP GET contingency below.
`FROM scratch` needs a static binary probe (no shell): a static Go
probe that GETs `http://127.0.0.1:$PORT/api/health` and requires 2xx.

**New file `bin/healthprobe.go`:**

```go
//go:build ignore
package main

import (
	"fmt"
	"net"
	"net/http"
	"os"
	"time"
)

func main() {
	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}
	client := &http.Client{Timeout: 4 * time.Second}
	resp, err := client.Get("http://" + net.JoinHostPort("127.0.0.1", port) + "/api/health")
	if err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		os.Exit(1)
	}
}
```

**Build it** — Go toolchain absent on this host, so the build ran in a container
(no host install needed):

```bash
cd /home/dapzero/docker/xrouter-freepi
docker run --rm -v "$PWD/bin":/out -e CGO_ENABLED=0 -e GOOS=linux -e GOARCH=amd64 \
  golang:1.23-alpine go build -ldflags='-s -w' -o /out/healthprobe /out/healthprobe.go
```

`bin/healthprobe` (~2 MB static) is committed next to `bin/xrouter-linux-amd64`.

**Dockerfile.go** — add after `EXPOSE 8080`:

```dockerfile
COPY bin/healthprobe /healthprobe
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
  ["/healthprobe"]
```

- HTTP check on the confirmed path: "does the Go process still answer `/api/health`?"
  Stronger than TCP: a frozen process with a listening socket fails it.
- `--start-period=10s`: Go binary starts fast; 10s covers first SQLite open.
- `--retries=3`: 3 consecutive failures before `unhealthy`.

### 2. Dashboard: node HTTP probe + `HEALTHCHECK` in Dockerfile

`node:20-alpine` has a shell and node. Probe `GET /api/health` with node, accept
**200 or 503** (503 = guard fail-closed, process still alive):

**Dockerfile** — add after `EXPOSE 3000`:

```dockerfile
HEALTHCHECK --interval=30s --timeout=10s --start-period=20s --retries=3 \
  CMD node -e 'const h=require("http");const r=h.get({host:"127.0.0.1",port:Number(process.env.PORT||3000),path:"/api/health",timeout:8000},res=>{process.exit([200,204,503].includes(res.statusCode)?0:1)});r.on("error",()=>process.exit(1));r.on("timeout",()=>{r.destroy();process.exit(1)})'
```

- `--start-period=20s`: Next.js standalone cold start (tarball extract already done
  at build; 20s covers node boot + Next server listen).
- `CMD` (shell) form, not JSON form, because it's a shell string and alpine has
  `/bin/sh`.

### 3. `depends_on: condition: service_healthy` (confirmed)

In `docker-compose.yml`, make the dashboard wait for a **healthy** core (not just
started):

```yaml
    depends_on:
      xrouter-core:
        condition: service_healthy
```

Behavior change (user-confirmed): dashboard stays `Created` until core reports
healthy (up to `start_period + retries * interval` ≈ 10s + 90s). The dashboard calls
`http://xrouter-core:8080` for API; this removes early-startup API failures.

## Critical files & anchors

| File | Region | Reason |
|---|---|---|
| `Dockerfile.go` | after `EXPOSE 8080` | `COPY bin/healthprobe` + `HEALTHCHECK` exec form |
| `Dockerfile` | after `EXPOSE 3000` | `HEALTHCHECK` CMD form (node probe) |
| `bin/healthprobe.go` | new | static Go TCP probe source |
| `bin/healthprobe` | new (built) | committed static binary |
| `docker-compose.yml` | `xrouter-dashboard.depends_on` | optional `condition: service_healthy` |

## Verification

1. **Build probe + images:**
   ```bash
   # install Go if needed (confirmed absent on this host)
   apt install -y golang-go   # or official tarball
   cd /home/dapzero/docker/xrouter-freepi
   CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -o bin/healthprobe bin/healthprobe.go
   docker compose build
   ```
   No build errors. Confirm probe binary in core image:
   `docker run --rm --entrypoint ls xrouter-core:latest /healthprobe`.

2. **Core health (TCP):**
   ```bash
   docker compose up -d xrouter-core
   sleep 15   # start_period + first probe
   docker inspect --format='{{.State.Health.Status}}' xrouter-freepi_xrouter-core_1
   # → healthy
   ```
   Negative: `docker compose stop xrouter-core` → after ~3 intervals status → `unhealthy`
   (only if the container is still running but the port closed; use
   `docker exec ... kill 1` to simulate a live-but-dead process).

3. **Dashboard health (HTTP):**
   ```bash
   docker compose up -d
   docker inspect --format='{{.State.Health.Status}}' xrouter-freepi_xrouter-dashboard_1
   # → healthy
   docker exec xrouter-freepi_xrouter-dashboard_1 node -e \
     'require("http").get("http://127.0.0.1:3000/api/health",r=>{console.log(r.statusCode);process.exit(0)})'
   # → 200
   ```

4. **`docker compose ps`** — both services show `Up ... (healthy)`.

5. **Negative dashboard:** `docker exec xrouter-freepi_xrouter-dashboard_1 kill 1`
   (or stop node) → status goes `unhealthy` after retries.

## Assumptions & contingencies

- **Go core HTTP path (resolved):** `GET /api/health` → 200; probe uses it. **Fallback if the
  `go build` step is hard (no Go toolchain on the build host):** download a static
  musl `busybox` to `bin/busybox` and use
  `HEALTHCHECK ... ["/busybox","nc","-z","127.0.0.1","8080"]` instead.
- **Dashboard probe semantics (confirmed):** liveness — accept 200/204/503. A
  fail-closed guard yields 503 on `/api/health` while node is alive; that still
  counts as healthy.
- **`depends_on: condition: service_healthy` (confirmed):** dashboard startup
  blocked until core healthy.
- **`bin/healthprobe` committed to git** (repo already tracks the 11 MB
  `bin/xrouter-linux-amd64` plain, not LFS — LFS only tracks
  `xrouter-standalone.tar.gz` per `.gitattributes`). No LFS setup needed.
- **Core probe binary (confirmed): static Go probe.** Install Go on the build host
  (confirmed absent: not in PATH, /usr/local/go, /opt/go, ~/go/bin), then
  `CGO_ENABLED=0 go build -o bin/healthprobe bin/healthprobe.go`. Fallback if Go
  install is too heavy: static musl `busybox` at `bin/busybox`, probe
  `["/busybox","nc","-z","127.0.0.1","8080"]`.
