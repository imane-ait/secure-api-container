# secure-api-container

A containerised REST API (**FleetOps**: vehicles & drivers) served over **HTTPS** behind an **Nginx reverse proxy**, with a **local PKI**, a **health-check script**, and documented failure drills.

> Portfolio project — Cloud / DevOps / SRE track.
> Focus: container security, networking, TLS, and troubleshooting.

## Client pitch

| | |
|---|---|
| **The problem** | A Python API and its database must run identically on any machine, be reachable **only over verified HTTPS**, and never expose the database or carry secrets inside the image. |
| **The architecture — 3 pillars** | **1. Package:** multi-stage, non-root image; secrets injected at runtime. **2. Connect:** private bridge network, Nginx as the single front door, TLS termination with a 3-level PKI. **3. Operate:** dependency-ordered startup with healthchecks, a scripted HTTPS health check, documented failure drills. |
| **Key trade-offs / risks** | Single host = single point of failure · TLS ends at the proxy (plain HTTP on the private network) · local PKI is not publicly trusted and renewal is manual · trusting all forwarded headers is only safe because the API is unreachable except through Nginx. |
| **How success is measured** | `healthcheck.sh` exits `0` over HTTPS **with certificate verification** · only Nginx publishes ports, on `127.0.0.1` · data survives `down`/`up` · every failure drill is detected by the health check and root-caused with `curl -v`, `openssl s_client` or `journalctl`. |

---

## Architecture

```mermaid
flowchart LR
    C[Client<br/>curl / browser] -- "HTTPS :8443" --> N
    C -- "HTTP :8080<br/>301 → HTTPS" --> N
    subgraph host [Docker host — only 127.0.0.1 ports published]
      subgraph backend [bridge network: backend]
        N[nginx<br/>TLS termination<br/>reverse proxy] -- "HTTP api:8000<br/>X-Forwarded-*" --> A[api<br/>FastAPI + Uvicorn<br/>non-root]
        M[migrate<br/>alembic upgrade head<br/>one-shot] --> D
        A -- "db:5432" --> D[(db<br/>PostgreSQL 16)]
      end
      V[(volume: pgdata)] --- D
    end
```

**Request path:** client → Nginx (TLS terminated, certificate chain presented) → API over the private `backend` network → PostgreSQL.
**Only Nginx publishes ports**, bound to `127.0.0.1`. The API and the database are not reachable from outside.

---

## Stack

| Layer | Technology |
|---|---|
| API | FastAPI, Uvicorn (ASGI), SQLAlchemy 2 (async, `asyncpg`), Pydantic |
| Database | PostgreSQL 16, Alembic migrations |
| Containers | Docker (multi-stage build), Docker Compose |
| Reverse proxy / TLS | Nginx 1.27 (Alpine) |
| PKI | OpenSSL 3 — root CA → intermediate CA → server certificate |
| Scripting | Bash (`set -euo pipefail`) |

---

## Repository layout

```
.
├── app/                    # FastAPI application (routers, models, schemas, config)
├── alembic/ alembic.ini    # database migrations
├── tests/                  # pytest tests
├── nginx/default.conf      # reverse proxy: HTTP→HTTPS redirect + TLS server block
├── scripts/healthcheck.sh  # HTTPS health check (exit code for CI/cron)
├── Dockerfile              # multi-stage, non-root image
├── docker-compose.yml      # db + migrate + api + nginx
├── .dockerignore
├── INCIDENTS.md            # failure drills: symptom → diagnosis → root cause → fix
└── certs/                  # local PKI — generated locally, NEVER committed (.gitignore)
```

---

## Quick start

### 1. Prerequisites
Docker + Docker Compose, OpenSSL 3, Bash, curl.

### 2. Secrets (`.env`, never committed)

```bash
printf 'POSTGRES_USER=fleetops\nPOSTGRES_PASSWORD=%s\nPOSTGRES_DB=fleetops\n' "$(openssl rand -hex 16)" > .env
chmod 600 .env
```

> Changing `POSTGRES_PASSWORD` has **no effect on an existing `pgdata` volume** — Postgres only applies it on first initialisation.

### 3. Local PKI (root → intermediate → server)

```bash
mkdir -p certs

# Root CA (self-signed, 10 years)
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out certs/root-ca.key && chmod 600 certs/root-ca.key
openssl req -x509 -new -key certs/root-ca.key -sha256 -days 3650 -subj "/CN=FleetOps Root CA" \
  -addext "basicConstraints=critical,CA:TRUE" -addext "keyUsage=critical,keyCertSign,cRLSign" -out certs/root-ca.crt

# Intermediate CA (5 years, cannot create further CAs)
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out certs/intermediate-ca.key && chmod 600 certs/intermediate-ca.key
openssl req -new -key certs/intermediate-ca.key -subj "/CN=FleetOps Intermediate CA" -out certs/intermediate-ca.csr
openssl x509 -req -in certs/intermediate-ca.csr -CA certs/root-ca.crt -CAkey certs/root-ca.key -CAcreateserial -days 1825 -sha256 \
  -extfile <(printf "basicConstraints=critical,CA:TRUE,pathlen:0\nkeyUsage=critical,keyCertSign,cRLSign\n") -out certs/intermediate-ca.crt

# Server certificate (90 days, SAN)
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out certs/server.key && chmod 600 certs/server.key
openssl req -new -key certs/server.key -subj "/CN=fleetops.local" -out certs/server.csr
openssl x509 -req -in certs/server.csr -CA certs/intermediate-ca.crt -CAkey certs/intermediate-ca.key -CAcreateserial -days 90 -sha256 \
  -extfile <(printf "basicConstraints=critical,CA:FALSE\nkeyUsage=critical,digitalSignature\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:fleetops.local,DNS:localhost,IP:127.0.0.1\n") \
  -out certs/server.crt

# Full chain served by Nginx (leaf first)
cat certs/server.crt certs/intermediate-ca.crt > certs/fullchain.crt

# Verify
openssl verify -CAfile certs/root-ca.crt -untrusted certs/intermediate-ca.crt certs/server.crt
```

### 4. Run

```bash
docker compose config --quiet && echo OK
docker compose up -d --build
docker compose ps -a        # db: healthy · migrate: Exited (0) · api: Up · nginx: Up
```

### 5. Test

```bash
./scripts/healthcheck.sh; echo "exit code: $?"
curl --cacert certs/root-ca.crt https://localhost:8443/ready
curl -s -o /dev/null -w "%{http_code} -> %{redirect_url}\n" http://localhost:8080/ready   # 301 -> https
```

| Endpoint | Purpose |
|---|---|
| `GET /health` | liveness — the process is up |
| `GET /ready` | readiness — the database answers |
| `GET/POST /vehicles/`, `/drivers/` | API |
| `GET /metrics` | Prometheus metrics |

---

## Design & security decisions

**Image**
- **Multi-stage build:** dependencies installed into a venv (`/opt/venv`) in a builder stage; the runtime stage (`python:3.12-slim`) receives only the venv and the code.
- **Non-root:** the app runs as `appuser`; code is owned by root, so the process can read but not modify it.
- **Layer order:** `requirements.txt` + `pip install` before the code, so code changes don't invalidate the dependency layer.
- **No secrets in the image:** `DATABASE_URL` is injected at runtime; `.dockerignore` excludes `.env`, `.git`, tests and caches.

**Network**
- One user-defined **bridge network** (`backend`) with Docker's internal DNS (`db`, `api` resolve by service name).
- **Single front door:** only Nginx publishes ports, on `127.0.0.1`. The database publishes no port at all.
- **Startup order:** `db` healthcheck (`pg_isready`) → one-shot `migrate` must exit 0 → `api` → `nginx`.

**TLS**
- **TLS termination at Nginx**, TLS 1.2/1.3 only, `server_tokens off`, HTTP → HTTPS `301`.
- **3-level PKI:** root kept for signing only; the intermediate (`pathlen:0`) signs servers; server cert is short-lived (90 days) with a proper **SAN**.
- **Proxy headers:** Nginx sends `X-Forwarded-For/Proto`; Uvicorn runs with `--proxy-headers --forwarded-allow-ips "*"`, acceptable **only** because the API is unreachable except through Nginx.
- Private keys `chmod 600`, `certs/` git-ignored.

**Operations**
- `scripts/healthcheck.sh`: verifies `/health`, `/ready`, `/vehicles/` over HTTPS **with certificate verification** (never `-k`), retries, and returns `0` healthy / `1` failure / `2` misconfiguration — usable by CI or cron.

---

## Failure drills

Deliberately broken and diagnosed — see **[INCIDENTS.md](INCIDENTS.md)**:

| Drill | Detected by | Diagnosed with |
|---|---|---|
| Docker layer cache invalidated | build time | `docker build --progress=plain` |
| Secret baked into a layer | — | `docker history --no-trunc` |
| Expired server certificate | health check `FAIL 000` | `curl -v`, `openssl s_client` (code 10) |
| Missing intermediate certificate | health check `FAIL 000` | `openssl s_client -showcerts` (code 20) |
| Broken systemd service | `systemctl status` (`203/EXEC`) | `journalctl -u` |

---

## Known limitations / next steps

- `requirements.txt` mixes runtime and test dependencies → split into `requirements-dev.txt`.
- `/ready` returns the raw exception on failure (information leak) → return a generic message, log the detail.
- `/docs` and `/openapi.json` are public → restrict in production.
- `.env` is for local use → a secrets manager in production.
- Certificate renewal is manual → automate (ACME / cert-manager) and monitor expiry.
- Next: deploy on AWS with Terraform (project 2), then Kubernetes + CI/CD (project 3).
