# Build guide: a production-style Compose stack, step by step

This guide builds the stack in this repo one piece at a time and explains each
choice. You need about an hour. At each step you run something and see it work.

You need:

- Docker with Compose v2 (`docker compose version` should print 2.x or later).
  On Windows and macOS, Docker Desktop includes it.
- `make`, `curl`, `openssl` and `bash`. On Windows, use Git Bash or WSL.
- Python 3.11 only if you want to run the unit tests outside Docker.

---

## Step 1. Run the app on its own

The app is a tiny notes API in [`app/src/stackapp/main.py`](app/src/stackapp/main.py).
It has four endpoints:

| Endpoint | Purpose |
|---|---|
| `GET /` | name and version |
| `GET /healthz` | **liveness**: the process is up. Never touches the database. |
| `GET /readyz` | **readiness**: returns 503 if Postgres does not answer |
| `GET/POST /notes` | read and add notes |

Why two health endpoints? If liveness checked the database, a short database outage
would make an orchestrator restart every healthy app container for no reason. Readiness
is the right signal for "send me traffic".

Run the unit tests. They use a fake store, so no database is needed:

```bash
cd app
pip install -r requirements-dev.txt
python -m pytest -q        # 13 passed
cd ..
```

## Step 2. Build the image as a non-root user

Read [`app/Dockerfile`](app/Dockerfile). Three things matter:

1. `python:3.11-slim-bookworm` keeps the image small (about 58 MB here).
2. `useradd --uid 10001` and `USER 10001:10001`: if someone breaks into the app, they
   are not root inside the container.
3. `CMD [...]` in exec form, so uvicorn is PID 1 and receives `SIGTERM` on
   `docker stop`.

```bash
docker build -t prodstack-app:local app
docker run --rm prodstack-app:local id -u      # 10001
```

## Step 3. Configuration in `.env`

Compose reads `.env` in the project folder and substitutes `${VAR}` in `compose.yaml`.

```bash
cp .env.example .env
# edit .env and set a new POSTGRES_PASSWORD
```

`.env` is in `.gitignore`. Only `.env.example`, with a placeholder, is committed.
In `compose.yaml` the password is written as `${POSTGRES_PASSWORD:?...}`: the `:?`
makes Compose stop with an error if it is missing, instead of starting a database
with an empty password. Try it:

```bash
POSTGRES_PASSWORD= docker compose --env-file /dev/null config --quiet
# error ... required variable POSTGRES_PASSWORD is missing a value
```

## Step 4. Postgres with a named volume and an init script

In [`compose.yaml`](compose.yaml), the `db` service has:

- `pgdata:/var/lib/postgresql/data`: a **named volume**. Docker manages it, and it
  survives `docker compose down`. Only `down -v` deletes it.
- `./db/init:/docker-entrypoint-initdb.d:ro`: the official image runs every `.sql` file
  here **once, when the data directory is empty**. Edit the script later and nothing
  happens until you delete the volume. This surprises everyone once.
- A healthcheck: `pg_isready`. Note the `$$` in `$${POSTGRES_USER}`: it stops Compose
  from substituting the variable, so the shell inside the container does it.

Start only the database and watch it become healthy:

```bash
docker compose up -d db
docker compose ps          # STATUS shows (healthy) after a few seconds
docker compose exec db psql -U app -d app -c "select * from notes;"
```

## Step 5. Start the app only when the database is ready

```yaml
depends_on:
  db:
    condition: service_healthy
```

Plain `depends_on` only waits for the container to *start*, not for Postgres to accept
connections. `service_healthy` waits for the healthcheck to pass.

The app's own healthcheck calls `/readyz`, so the app is "healthy" only when it can
reach the database. The app also has:

- `read_only: true` plus `tmpfs: /tmp`: the root filesystem cannot be written; `/tmp`
  is an in-memory scratch area.
- `cap_drop: [ALL]` and `no-new-privileges`: no Linux capabilities, and no way to gain
  them through setuid binaries.
- `deploy.resources.limits`: CPU, memory and PID caps. A memory leak gets the container
  killed (exit 137) instead of the whole host.
- `restart: unless-stopped`: crashed containers come back; ones you stopped by hand stay
  stopped.

```bash
docker compose up -d app
docker compose ps
```

## Step 6. Nginx with TLS

Generate a self-signed certificate:

```bash
make certs     # runs scripts/gen-certs.sh
```

This writes `nginx/certs/tls.crt` and `nginx/certs/tls.key`, valid for `localhost` for
30 days. Both are gitignored. **Never commit a private key**, even a test one: scanners
and attackers both look for them.

Read [`nginx/nginx.conf`](nginx/nginx.conf):

- We use `nginxinc/nginx-unprivileged`, which runs as uid 101. Non-root processes
  cannot bind ports below 1024, so it listens on 8080 and 8443.
- Port 8080 serves `/nginx-health` (for the healthcheck) and redirects everything else to
  HTTPS with a `308`.
- Port 8443 terminates TLS (1.2 and 1.3 only) and proxies to `app:8000`. `app` resolves
  through Docker's DNS on the shared `frontend` network.
- Temp paths and the PID file point at `/tmp`, so the container can run with a read-only
  root filesystem.

The two networks matter: `backend` is `internal: true`, so Postgres has no route to the
outside world, and Nginx is not even on that network. Only the app is on both.

Ports are published as `127.0.0.1:8443:8443`, so the stack is reachable from your
machine only, not from your whole Wi-Fi network.

## Step 7. Bring everything up

```bash
make up
```

This runs `docker compose up -d --build --wait`. `--wait` returns only when every
service is healthy, so scripts can rely on it. Then:

```bash
curl --cacert nginx/certs/tls.crt https://localhost:8443/
curl --cacert nginx/certs/tls.crt -X POST -H 'content-type: application/json' \
     -d '{"text":"hello"}' https://localhost:8443/notes
curl --cacert nginx/certs/tls.crt https://localhost:8443/notes
curl -i http://localhost:8080/          # 308 redirect to https
```

Use `--cacert` rather than `-k`/`--insecure`: it proves the certificate actually matches,
which `-k` would hide. In a browser you will see a warning, because your browser does
not trust our self-made certificate. That is expected.

Watch logs with `make logs`. Logs rotate at 10 MB, three files per container
(`x-logging` in `compose.yaml`), so they cannot fill the disk.

## Step 8. See readiness at work

```bash
docker compose stop db
curl -s -o /dev/null -w '%{http_code}\n' --cacert nginx/certs/tls.crt https://localhost:8443/readyz   # 503
curl -s -o /dev/null -w '%{http_code}\n' --cacert nginx/certs/tls.crt https://localhost:8443/healthz  # 200
docker compose start db
# a few seconds later /readyz is 200 again, with no app restart
```

## Step 9. Back up and restore

```bash
make backup
# backup written: backups/app-20261208T061838Z.dump (2766 bytes)
```

[`scripts/backup.sh`](scripts/backup.sh) runs `pg_dump -Fc` *inside* the db container
and streams the result to the host. No Postgres tools are needed on your machine, and
no database port is published. It writes to a `.partial` file first and checks the
`PGDMP` header, so a failed dump never looks like a good one. `KEEP=7 make backup` also
deletes all but the newest 7.

Restore:

```bash
make restore                          # newest dump, asks for confirmation
make restore FILE=backups/app-....dump
```

[`scripts/restore.sh`](scripts/restore.sh) runs `pg_restore --clean --if-exists
--single-transaction`. If anything fails, the whole restore rolls back and the database
stays as it was.

**A backup you have never restored is not a backup.** The smoke test (next step) restores
on every CI run.

## Step 10. The smoke test

```bash
make smoke            # or: DOWN=1 scripts/smoke-test.sh to clean up afterwards
```

[`scripts/smoke-test.sh`](scripts/smoke-test.sh) checks, in order:

1. all three services are `healthy`;
2. `GET /` and `/readyz` work through Nginx over HTTPS, with the certificate verified;
3. the HSTS header is present;
4. plain HTTP returns `308`;
5. a `POST` through the proxy works;
6. the app runs as uid 10001 on a read-only filesystem;
7. backup, insert one more note, restore: the count goes back to what it was.

It ends with `SMOKE OK`. CI runs the same script.

## Step 11. CI

[`.github/workflows/ci.yml`](.github/workflows/ci.yml) has three jobs on `ubuntu-latest`:

| Job | Runs |
|---|---|
| `lint` | ruff, shellcheck, hadolint |
| `unit` | pytest |
| `compose` | `docker compose config`, a check that a missing password fails, the full smoke test, and a check that no key or `.env` is tracked |

It needs no cloud credentials. It copies `.env.example` to `.env` and generates a fresh
certificate on the runner.

## Clean up

```bash
make down             # stop; data stays in the pgdata volume
make down-volumes     # stop and DELETE the data
```

## Where to go next

See [ROADMAP.md](ROADMAP.md): Compose secrets, scheduled and off-host backups, real
certificates, image scanning.
