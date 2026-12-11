# Case journal

`INCIDENTS.md` records **what happened and how it was fixed**.
This journal records **how I thought about it** — and above all **what I hadn't thought of**.

For each case:
- **Symptom** — what I saw, word for word.
- **My initial hypothesis** — my first guess, *before* investigating (honest, even if wrong).
- **Root cause** — what it actually was.
- **What I hadn't thought of** — the blind spot this case revealed.
- **Lesson** — the reflex to keep.

Add an entry every time something breaks, and every time I read about a tool's failure mode.

---

## Template

```
### <date> — <short title>
- Symptom:
- My initial hypothesis:
- Root cause:
- What I hadn't thought of:
- Lesson:
```

---

## Project 1 — secure-api-container

### Build context — `"/alembic.ini": not found`
- **Symptom:** `COPY alembic.ini .` failed although the file existed.
- **My initial hypothesis:** *(write it in my own words)*
- **Root cause:** Dockerfile inside `app/`, build launched from `app/` → the build context didn't contain the file.
- **What I hadn't thought of:** Docker only sees the folder passed as `.`, not my whole project; and `CACHED` lines can come from an earlier build and look like "it worked".
- **Lesson:** Dockerfile at the root, build from the root.

### `localhost` inside a container
- **Symptom:** `/ready` → `Name or service not known` for `db`.
- **My initial hypothesis:**
- **Root cause:** no `db` container on a shared user-defined network.
- **What I hadn't thought of:** each container has its own network namespace — its `localhost` is itself, and names only resolve on networks Docker created for them.
- **Lesson:** reach services by service name on a shared network.

### Docker Desktop and WSL
- **Symptom:** `failed to connect ... npipe:////./pipe/dockerDesktopLinuxEngine`, `OS/Arch: windows/amd64`.
- **My initial hypothesis:**
- **Root cause:** Docker Desktop stopped and WSL integration off → WSL used the Windows `docker.exe`.
- **What I hadn't thought of:** WSL has no Docker engine of its own; `which -a docker` shows *which* binary is really used.
- **Lesson:** start Docker Desktop after each reboot; check `which -a docker` when Docker behaves oddly.

### Another person's name on my commits
- **Symptom:** 2 contributors on GitHub.
- **My initial hypothesis:** delete the commit.
- **Root cause:** global Git identity of `root` on the VPS.
- **What I hadn't thought of:** deleting the commit would have deleted the Dockerfile — the fix is to rewrite the **author**, not the content; and Git identity is per machine/user unless set per repo.
- **Lesson:** `git config user.email` on every new machine; `--force-with-lease` when history is rewritten.

### Postgres ignores the new password
- **Symptom:** `password authentication failed` with a freshly generated `.env`.
- **My initial hypothesis:**
- **Root cause:** an existing `pgdata` volume initialised with an old password.
- **What I hadn't thought of:** `POSTGRES_PASSWORD` is only applied when the volume is empty — config and data have different lifetimes.
- **Lesson:** after changing DB credentials, check whether the volume pre-existed.

### Uvicorn ignores Nginx's headers
- **Symptom:** API logs show Nginx's IP as the client.
- **My initial hypothesis:**
- **Root cause:** Uvicorn only trusts forwarded headers from `127.0.0.1`.
- **What I hadn't thought of:** ignoring headers is a **security feature** — otherwise anyone could fake their IP.
- **Lesson:** trust forwarded headers only from the proxy, and only when the app is unreachable otherwise.

### Expired certificate
- **Symptom:** health check `FAIL 000`.
- **My initial hypothesis:**
- **Root cause:** served certificate past `notAfter`.
- **What I hadn't thought of:** `nginx -t` passes and the server runs perfectly — nothing warns on the server side.
- **Lesson:** monitor expiry; diagnose with `curl -v` and `openssl s_client` (code 10).

### Missing intermediate
- **Symptom:** health check `FAIL 000` — identical to the expired case.
- **My initial hypothesis:**
- **Root cause:** Nginx served the leaf certificate without the intermediate.
- **What I hadn't thought of:** two different causes can produce exactly the same symptom; browsers may even hide this one.
- **Lesson:** the script detects, `openssl s_client -showcerts` diagnoses (1 cert instead of 2, code 20).

### systemd edit not applied
- **Symptom:** edited the unit, restarted, nothing changed (warning "changed on disk").
- **My initial hypothesis:**
- **Root cause:** systemd keeps units in memory until `daemon-reload`.
- **What I hadn't thought of:** a running service can be using a config that no longer matches the file on disk.
- **Lesson:** edit → `daemon-reload` → `restart` → `status`; `203/EXEC` = can't execute the binary.
