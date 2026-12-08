# docker-compose-production-stack

[![ci](https://github.com/Avinash186200/docker-compose-production-stack/actions/workflows/ci.yml/badge.svg)](https://github.com/Avinash186200/docker-compose-production-stack/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![Python 3.11](https://img.shields.io/badge/python-3.11-blue.svg)

A small but production-shaped Docker Compose stack: an API behind an Nginx TLS
proxy, Postgres with a named volume, healthchecks that gate startup, backups you can
restore, and a smoke test that proves it all works end to end.

## Scenario

A small team runs one internal service on one VM. They do not need Kubernetes, but
"`docker compose up` and hope" has bitten them: the app started before the database
was ready, a disk filled with logs, and nobody had ever tested a restore. This repo is
the template they would want: every service is health-checked, limited and restarted,
and backup and restore are tested in CI on every push.

## What it does

| Concern | How |
|---|---|
| TLS | Nginx terminates HTTPS with a self-signed cert from [`scripts/gen-certs.sh`](scripts/gen-certs.sh). HTTP redirects to HTTPS. No key is committed. |
| Startup order | Every service has a healthcheck; `depends_on: condition: service_healthy` chains db, then app, then nginx. |
| Readiness | The app's healthcheck calls `/readyz`, which fails if Postgres does not answer. |
| Data | Postgres on a named volume `pgdata`; [`db/init/01-schema.sql`](db/init/01-schema.sql) runs on first start. |
| Backups | [`backup.sh`](scripts/backup.sh) runs `pg_dump -Fc` inside the db container; [`restore.sh`](scripts/restore.sh) runs `pg_restore` in one transaction. |
| Hardening | Non-root app (uid 10001) and Nginx (uid 101), read-only root filesystems, `cap_drop: ALL`, `no-new-privileges`, CPU / memory / PID limits, log rotation, internal backend network, ports bound to 127.0.0.1. |
| Config | `.env.example` only; compose refuses to start without `POSTGRES_PASSWORD`. |

## How it works

```mermaid
flowchart LR
  U[curl / browser] -->|HTTPS :8443| N[nginx<br/>TLS, uid 101, read-only]
  U -->|HTTP :8080| N
  N -->|308 redirect| U
  subgraph frontend network
    N -->|HTTP :8000| A[app<br/>FastAPI, uid 10001, read-only]
  end
  subgraph backend network, internal
    A --> D[(postgres 16<br/>volume: pgdata)]
  end
  B[make backup] -.->|pg_dump -Fc| D
  B -.-> F[backups/*.dump]
```

Startup is gated: `db` healthy (`pg_isready`), then `app` healthy (`/readyz`), then
`nginx` healthy (`/nginx-health`). `docker compose up --wait` returns only when all
three are healthy.

## Results

Measured on one Windows laptop, Docker Desktop (engine 29.7.2, Compose 5.5.1),
with the images already pulled. Data is the stack's own demo rows, nothing else.

| Check | Command | Result |
|---|---|---|
| Smoke test (TLS verified with the generated cert, redirect, write, hardening, backup and restore round-trip) | `DOWN=1 scripts/smoke-test.sh` | `SMOKE OK`; notes before backup: 2, after restore: 2 |
| Time from `up` to all three services healthy, empty volume | `docker compose up -d --build --wait` | 22.9 s |
| Memory at idle vs limit | `docker stats --no-stream` | nginx 18.8 MiB / 128 MiB, app 53.1 MiB / 256 MiB, db 56.5 MiB / 512 MiB |
| App image size | `docker image inspect prodstack-app:local -f '{{.Size}}'` | 57.9 MB |
| Database stopped | `curl .../readyz` and `.../healthz` | readyz 503, healthz 200 (liveness does not depend on the DB) |
| Database started again | `curl .../readyz` | 200, with no app restart |
| Unit tests | `make test` | 13 passed |

## Key concepts

Liveness vs readiness · `depends_on` with `service_healthy` · `up --wait` · named
volumes vs bind mounts · init scripts run only on an empty volume · TLS termination at
a reverse proxy · self-signed certs and `--cacert` instead of `--insecure` · unprivileged
Nginx on high ports · read-only root filesystem plus `tmpfs` · capabilities and
`no-new-privileges` · `internal` networks · `pg_dump` custom format and
`pg_restore --single-transaction` · log rotation with `json-file` options.

## Quick start

```bash
git clone https://github.com/Avinash186200/docker-compose-production-stack.git
cd docker-compose-production-stack

cp .env.example .env        # then change POSTGRES_PASSWORD
make up                     # certs + build + start, waits for healthy
curl --cacert nginx/certs/tls.crt https://localhost:8443/notes

make backup                 # writes backups/app-<UTC time>.dump
make restore                # restores the newest dump (asks first)
make smoke                  # full end-to-end test
make down                   # stop, keep data
```

New to Docker Compose? Follow [BUILD_GUIDE.md](BUILD_GUIDE.md), which builds the
stack one piece at a time.

## Layout

```
app/                     FastAPI service, Dockerfile, unit tests
db/init/01-schema.sql    runs once on an empty volume
nginx/nginx.conf         TLS proxy config; certs/ is generated and gitignored
scripts/                 gen-certs, backup, restore, smoke-test
compose.yaml             the stack
Makefile                 up, down, logs, test, backup, restore, certs, smoke, ...
.env.example             copy to .env; .env is gitignored
.github/workflows/ci.yml lint, unit tests, compose config, compose up + smoke test
BUILD_GUIDE.md           step-by-step guide for beginners
ROADMAP.md               what comes next
```

## Limitations

- Single host only. Compose restarts crashed containers but cannot move them to another
  machine. For that, see the Kubernetes repo on the roadmap.
- The certificate is self-signed and valid for `localhost` for 30 days. A real host needs a
  CA-issued cert (for example Let's Encrypt). The key file is world-readable so the
  unprivileged Nginx can read it through a bind mount; acceptable for a throwaway local
  key only.
- The database password is passed as an environment variable, which `docker inspect` shows.
  Compose file-based secrets are the next step (see the roadmap).
- Backups are local files on the same machine as the database. Copy them somewhere else,
  and encrypt them, before you rely on them.
- The HTTP-to-HTTPS redirect targets port 8443. If you change `HTTPS_PORT`, change
  `nginx/nginx.conf` too.
- Postgres keeps a writable filesystem and its default capabilities; it needs them to
  manage its data directory.
- Numbers above come from one laptop. Your timings will differ.

## License

MIT. See [LICENSE](LICENSE).
