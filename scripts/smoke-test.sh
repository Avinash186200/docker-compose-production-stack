#!/usr/bin/env bash
# End-to-end smoke test: bring the stack up, call the API through nginx over
# HTTPS (verifying the certificate), then prove backup and restore round-trip.
#
#   scripts/smoke-test.sh           # leaves the stack running
#   DOWN=1 scripts/smoke-test.sh    # tears it down (and its volume) at the end
set -euo pipefail

cd "$(dirname "$0")/.."

[[ -f .env ]] || { echo "no .env; run: cp .env.example .env" >&2; exit 2; }
set -a
# shellcheck source=/dev/null
source .env
set +a
port="${HTTPS_PORT:-8443}"
http_port="${HTTP_PORT:-8080}"
base="https://localhost:${port}"
# Verify TLS against our own self-signed cert instead of using --insecure.
curl_tls=(curl -fsS --max-time 5 --cacert nginx/certs/tls.crt)

fail() { echo "SMOKE FAIL: $*" >&2; docker compose ps >&2 || true; docker compose logs --tail 50 >&2 || true; exit 1; }
cleanup() { if [[ "${DOWN:-}" == "1" ]]; then docker compose down -v --remove-orphans >/dev/null 2>&1 || true; fi; }
trap cleanup EXIT

scripts/gen-certs.sh
docker compose up -d --build --wait --wait-timeout 120 || fail "stack did not become healthy"

echo "== services"
docker compose ps
for svc in db app nginx; do
  state="$(docker inspect -f '{{.State.Health.Status}}' "$(docker compose ps -q "$svc")")"
  [[ "$state" == healthy ]] || fail "$svc is $state"
done

echo "== HTTPS through nginx"
grep -q '"service":"stackapp"' <<<"$("${curl_tls[@]}" "$base/")" || fail "GET / did not reach the app"
grep -q '"ready"' <<<"$("${curl_tls[@]}" "$base/readyz")" || fail "readyz not ready"
hdrs="$("${curl_tls[@]}" -D - -o /dev/null "$base/healthz")"
grep -qi '^strict-transport-security:' <<<"$hdrs" || fail "missing HSTS header"

echo "== HTTP redirects to HTTPS"
code="$(curl -s -o /dev/null -w '%{http_code}' "http://localhost:${http_port}/")"
[[ "$code" == "308" ]] || fail "expected 308 from plain HTTP, got $code"

echo "== write through the proxy"
"${curl_tls[@]}" -X POST -H 'content-type: application/json' \
  -d '{"text":"before backup"}' "$base/notes" >/dev/null || fail "POST /notes"

echo "== hardening"
app_id="$(docker compose ps -q app)"
[[ "$(docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' "$app_id")" == "true" ]] || fail "app rootfs not read-only"
[[ "$(docker compose exec -T app id -u)" == "10001" ]] || fail "app not running as uid 10001"
if docker compose exec -T app sh -c 'touch /srv/x' 2>/dev/null; then fail "app filesystem is writable"; fi

echo "== backup and restore round-trip"
count() { "${curl_tls[@]}" "$base/notes?limit=100" | grep -o '"id":' | wc -l | tr -d ' '; }
before="$(count)"
backup_out="$(scripts/backup.sh)"
echo "$backup_out"
dump="$(sed -n 's/^backup written: \([^ ]*\).*/\1/p' <<<"$backup_out")"
[[ -f "$dump" ]] || fail "backup file not found"
"${curl_tls[@]}" -X POST -H 'content-type: application/json' \
  -d '{"text":"after backup"}' "$base/notes" >/dev/null
[[ "$(count)" == "$((before + 1))" ]] || fail "insert after backup not visible"
YES=1 scripts/restore.sh "$dump"
after="$(count)"
[[ "$after" == "$before" ]] || fail "restore gave $after notes, expected $before"
echo "notes before backup: $before, after restore: $after"

echo "SMOKE OK"
