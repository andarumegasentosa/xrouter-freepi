# XRouter FreePI

Docker Compose stack berisi dua service:

| Service | Peran | Port (host → container) |
|---|---|---|
| `xrouter-dashboard` | Web UI Next.js + auth guard | `3000 → 3000` |
| `xrouter-core` | API proxy, routing model, OAuth (Go) | `8081 → 8080` |

## Prasyarat

- Docker Engine + Docker Compose v2 (`docker compose version`)
- Git + Git LFS (artefak `xrouter-standalone.tar.gz` disimpan di LFS)
- Untuk deploy terkelola: server Coolify yang sudah berjalan

## Instalasi

```bash
git clone https://github.com/andarumegasentosa/xrouter-freepi.git
cd xrouter-freepi
git lfs install
git lfs pull
```

`git lfs pull` wajib: tanpa LFS, `xrouter-standalone.tar.gz` hanya berisi pointer dan build dashboard akan gagal.

## Deploy dengan Docker Compose

```bash
docker compose up -d --build
docker compose ps
```

`docker compose ps` harus menampilkan kedua service `Up ... (healthy)`. Dashboard baru start setelah core `healthy`.

- Dashboard: <http://localhost:3000>
- Core (API): <http://localhost:8081>

Data persisten disimpan di named volume `xrouter-data` (SQLite DB + upload). Jangan hapus volume ini.

Hentikan stack tanpa menghapus data:

```bash
docker compose down
```

## Deploy dengan Coolify

1. **+ New** → **Docker Compose**
2. Pilih repo `andarumegasentosa/xrouter-freepi`, branch `main`
3. Coolify membaca `docker-compose.yml` dan membuat volume `xrouter-data` otomatis
4. Set domain untuk port `3000` (dashboard)
5. **Deploy**

## Variabel Environment

Nilai berikut sudah di-set di `docker-compose.yml`; ubah hanya bila perlu.

| Var | Default | Keterangan |
|---|---|---|
| `PORT` | `3000` | Port dashboard (`8080` di core) |
| `HOSTNAME` | `0.0.0.0` | Alamat bind |
| `DATA_DIR` | `/app/data` | Lokasi SQLite + upload (persisten) |
| `TRUST_PROXY` | `true` | Baca `X-Forwarded-For` di belakang reverse proxy |
| `NODE_ENV` | `production` | Mode produksi |

## Verifikasi

```bash
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/api/health   # 200
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:3000/login        # 200
curl -s -o /dev/null -w '%{http_code}\n' http://<host>:8081/api/health   # 200 (core)
```

Log dashboard sehat memuat baris:

```
[DB] Driver: node:sqlite | file: /app/data/db/data.sqlite
```
