# Changelog

## 1.0.0 - 2026-12-08

- FastAPI notes service with liveness (`/healthz`) and readiness (`/readyz`) endpoints.
- Postgres 16 with a named volume and an init script.
- Nginx (unprivileged image) terminating TLS with a script-generated self-signed cert.
- Healthchecks on every service; startup ordered with `condition: service_healthy`.
- Resource limits, restart policies, log rotation, non-root app, read-only filesystems
  for app and Nginx, internal backend network.
- `pg_dump` backup and `pg_restore` restore scripts with Make targets.
- Unit tests, an end-to-end HTTPS smoke test, and CI on GitHub Actions.
