#!/usr/bin/env bash
# Restore the Postgres database from a pg_dump custom-format file.
#
#   scripts/restore.sh backups/app-20260101T000000Z.dump
#   scripts/restore.sh            # restores the newest dump in backups/
#
# This REPLACES the current contents of the tables in the dump. Set YES=1 to
# skip the confirmation prompt (CI and scripts do this).
set -euo pipefail

cd "$(dirname "$0")/.."

file="${1:-}"
if [[ -z "$file" ]]; then
  # Timestamped names sort by age; the last one is the newest.
  file="$(find backups -maxdepth 1 -name "*.dump" | sort | tail -n 1)"
fi
if [[ -z "$file" || ! -f "$file" ]]; then
  echo "usage: $0 <backup.dump>   (no backup file found)" >&2
  exit 2
fi
if [[ "$(head -c 5 "$file")" != "PGDMP" ]]; then
  echo "$file is not a pg_dump custom-format file" >&2
  exit 2
fi

if [[ "${YES:-}" != "1" ]]; then
  read -r -p "Restore $file over the current database? [y/N] " answer
  [[ "$answer" == "y" || "$answer" == "Y" ]] || { echo "aborted"; exit 1; }
fi

# --clean --if-exists drops each object before recreating it; one transaction
# means a failed restore leaves the database as it was.
docker compose exec -T db sh -c \
  'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists --no-owner --single-transaction --exit-on-error' \
  < "$file"
echo "restored from $file"
