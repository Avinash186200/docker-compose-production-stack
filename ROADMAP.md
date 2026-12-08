# Roadmap

Done in 1.0.0: see [CHANGELOG.md](CHANGELOG.md).

## Next

- **Compose secrets for the database password.** Mount it as a file
  (`POSTGRES_PASSWORD_FILE`; the app already reads it) so it no longer shows in
  `docker inspect`.
- **Scheduled backups.** A backup sidecar that runs `pg_dump` on a timer, keeps the
  newest N, and has its own healthcheck based on the age of the last good dump.
- **Off-host backup copy.** Push dumps to an S3-compatible bucket, tested in CI
  against a local MinIO container (no cloud credentials).
- **Restore drill in CI against a fresh volume**, not only the running database.
- **Connection pooling** in the app (psycopg pool) and a short load test with the
  numbers in the README.
- **Real certificates.** A documented Let's Encrypt profile with a renewal container.
- **Image scanning** (Trivy) and pinned image digests.
- **Metrics.** Nginx stub status and app metrics, feeding the observability-starter repo.

## Later

- Zero-downtime app deploys on one host (two app replicas behind Nginx, rolling
  restart).
- A Kubernetes version of the same stack in the kubernetes-from-scratch repo.
