# Incidents & failure drills

Each entry: **Symptom → Hypotheses → Investigation → Root cause → Fix → Lesson.**
Part 1 are problems met while building. Part 2 are failures triggered on purpose.

---

## Part 1 — Problems met while building

### 1. `docker build` fails: `"/alembic.ini": not found`
- **Symptom:** `COPY alembic.ini .` fails with `failed to compute cache key ... not found`.
- **Hypotheses:** file missing · wrong `COPY` path · excluded by `.dockerignore` · wrong build context.
- **Investigation:** `pwd`, `ls -la`, `ls -la ..` → the Dockerfile was in `app/` and the build was launched from `app/`.
- **Root cause:** the build context (`.`) was `app/`; `alembic.ini` lives one level up, outside the context.
- **Fix:** Dockerfile at the project root, build from the root.
- **Lesson:** `COPY` sources are relative to the **build context**. `CACHED` steps from a previous build can mask the problem.

### 2. `/ready` → 503 `Name or service not known`
- **Symptom:** `/health` 200, `/ready` 503 when the API container ran alone.
- **Hypotheses:** DB down · wrong credentials · hostname not resolvable.
- **Investigation:** `Errno -2` is a DNS error — the hostname `db` was never resolved.
- **Root cause:** no `db` container on a shared user-defined network (Docker's internal DNS only works there).
- **Fix:** run `api` and `db` with Compose on the `backend` bridge network.
- **Lesson:** inside a container, `localhost` is the container itself; services are reached by name. Side finding: `/ready` leaks the raw exception text.

### 3. VPS: `migrate` exits 1 — `password authentication failed`
- **Symptom:** `service "migrate" didn't complete successfully: exit 1`.
- **Hypotheses:** wrong `DATABASE_URL` · DB not ready · leftover state from an earlier run.
- **Investigation:** `docker compose logs migrate --tail 40` → last line: `password authentication failed for user "fleetops"`.
- **Root cause:** the `pgdata` volume pre-existed, initialised with a different password; Postgres only applies `POSTGRES_PASSWORD` on an **empty** volume.
- **Fix:** `docker compose down -v` (test data only), `up -d`.
- **Lesson:** a new `.env` doesn't change an existing database. Read the **last lines** of the logs first.

### 4. API logs show the proxy's IP instead of the client's
- **Symptom:** client IP in `docker compose logs api` equals `docker compose exec nginx hostname -i`.
- **Root cause:** Uvicorn trusts `X-Forwarded-*` only from `127.0.0.1` by default; Nginx is on `172.x`.
- **Fix:** `--proxy-headers --forwarded-allow-ips "*"` (safe here because only Nginx can reach the API).
- **Lesson:** without it, the app can't see the real client IP or that the client used HTTPS (wrong `http://` redirects).

---

## Part 2 — Failure drills (broken on purpose)

### 5. Docker layer cache invalidated
- **Experiment:** append a comment to `app/main.py` and rebuild, with dependencies copied **before** vs **after** the code.
- **Result:** good order → only the code layers rebuilt, `real 0.547 s`. Bad order (`COPY . .` before `pip install`) → `pip install` re-runs, `real <FILL IN> s`.
- **Lesson:** a changed layer invalidates every following layer. Rarely-changing steps first, frequently-changing code last.

### 6. Secret baked into an image layer
- **Experiment:** `RUN echo "API_KEY=..." > /tmp/secret.txt` then `RUN rm /tmp/secret.txt`.
- **Result:** `ls /tmp/secret.txt` in a container → not found; `docker history --no-trunc` → the secret appears in clear text.
- **Lesson:** deleting a file in a later layer hides it but doesn't remove it. Never put secrets in a build; inject at runtime or use `docker build --secret`.

### 7. Image size: single-stage vs multi-stage
- **Result:** single-stage on `python:3.12` → `<FILL IN>`; multi-stage on `python:3.12-slim` → `~328 MB`.
- **Lesson:** the runtime image carries only the venv and the code — smaller, fewer packages, smaller attack surface (and non-root).

### 8. Expired server certificate
- **Setup:** certificate issued with `faketime '2025-01-01 12:00:00' ... -days 30`, served by Nginx (`nginx -t` → **ok**).
- **Symptom:** health check `FAIL 000` on all endpoints, exit 1.
- **Hypotheses:** Nginx down · network/port · TLS · backend down.
- **Investigation:** `curl -v --cacert certs/root-ca.crt` → `Connected` (network fine) then `certificate has expired`; `openssl s_client` → `Verify return code: 10`; `... | openssl x509 -noout -dates` → `notAfter=Jan 31 2025`.
- **Root cause:** the served certificate was past `notAfter`.
- **Fix:** serve a valid certificate, `nginx -t`, reload, health check → exit 0.
- **Lesson:** the server keeps running and `nginx -t` passes — only clients fail. Monitor expiry and automate renewal.

### 9. Missing intermediate certificate
- **Setup:** Nginx serves `server.crt` alone instead of the full chain (`nginx -t` → **ok**).
- **Symptom:** identical to #8 — `FAIL 000`, exit 1.
- **Investigation:** `curl -v` → `unable to get local issuer certificate`; `openssl s_client -showcerts` → only 1 certificate sent, `Verify return code: 20`.
- **Root cause:** the client trusts the root but never receives the intermediate, so the chain can't be built.
- **Fix:** serve `fullchain.crt` (leaf + intermediate); `s_client` shows 2 certificates and code `0 (ok)`.
- **Lesson:** same symptom, different cause — the health check **detects**, `curl -v` / `s_client` **diagnose**. Browsers may hide this bug.

### 10. Broken systemd service
- **Setup:** test unit `fleetops-heartbeat.service`; `ExecStart` changed to a non-existent binary.
- **Trap observed:** `restart` without `daemon-reload` → warning *"changed on disk"*, service still runs the old config.
- **Symptom after `daemon-reload`:** `failed`, `status=203/EXEC`, *Start request repeated too quickly*.
- **Investigation:** `systemctl status` → state and code; `journalctl -u fleetops-heartbeat -n 15` → executable not found.
- **Fix:** correct the path → `daemon-reload` → `reset-failed` → `restart` → `active (running)`.
- **Lesson:** unit edits do nothing without `daemon-reload`; `203/EXEC` = cannot execute; `start` ≠ `enable`.

---

## Quick reference

| Signal | Meaning |
|---|---|
| curl `HTTP 000` | no HTTP response at all (connection or TLS failure) |
| `certificate has expired` / s_client `10` | past `notAfter` |
| `unable to get local issuer certificate` / s_client `20` | missing intermediate |
| `self-signed certificate in certificate chain` | root not trusted (`--cacert`) |
| `Errno -2 Name or service not known` | hostname not resolvable |
| `password authentication failed` | wrong password — check for an old volume |
| systemd `203/EXEC` | `ExecStart` cannot be executed |
| HTTP 502 / 503 / 504 | upstream unreachable / not ready / too slow |
