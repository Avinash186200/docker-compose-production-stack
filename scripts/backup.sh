#!/usr/bin/env bash
# Back up the Postgres database with pg_dump (custom format, compressed).
#
#   scripts/backup.sh               # writes backups/<db>-<UTC timestamp>.dump
#   KEEP=7 scripts/backup.sh        # also keep only the newest 7 dumps
#
# pg_dump runs inside the db container, so no Postgres tools are needed on the
# host and no database port is published.
set -euo pipefail

cd "$(dirname "$0")/.."
mkdir -p backups
if [[ -f .env ]]; then
  set -a
  # shellcheck source=/dev/null
  source .env
  set +a
fi

db="${POSTGRES_DB:-app}"
ts="$(date -u +%Y%m%dT%H%M%SZ)"
out="backups/${db}-${ts}.dump"
tmp="${out}.partial"

# Write to a temp name first, so a failed dump never looks like a good one.
trap 'rm -f -- "$tmp"' EXIT
docker compose exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$tmp"

# A custom-format dump starts with the magic bytes "PGDMP".
if [[ "$(head -c 5 "$tmp")" != "PGDMP" ]]; then
  echo "backup failed: output is not a pg_dump custom-format file" >&2
  exit 1
fi
mv -- "$tmp" "$out"
trap - EXIT
echo "backup written: $out ($(wc -c < "$out") bytes)"

if [[ -n "${KEEP:-}" ]]; then
  # Timestamped names sort by age, oldest first.
  mapfile -t old < <(find backups -maxdepth 1 -name "${db}-*.dump" | sort | head -n -"$KEEP")
  for f in "${old[@]}"; do
    rm -f -- "$f"
    echo "pruned: $f"
  done
fi
