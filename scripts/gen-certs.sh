#!/usr/bin/env bash
# Generate a self-signed TLS certificate for local use.
#
#   scripts/gen-certs.sh            # creates nginx/certs/tls.crt and tls.key
#   scripts/gen-certs.sh --force    # replaces existing files
#
# The key is gitignored and must never be committed. For a real host, use a
# certificate from a CA (for example Let's Encrypt) instead.
set -euo pipefail

cd "$(dirname "$0")/.."
dir=nginx/certs
crt="$dir/tls.crt"
key="$dir/tls.key"

if [[ -f "$crt" && -f "$key" && "${1:-}" != "--force" ]]; then
  echo "certs already exist in $dir (use --force to replace)"
  exit 0
fi

mkdir -p "$dir"
# MSYS_NO_PATHCONV stops Git Bash on Windows rewriting "/CN=..." into a path.
if ! err="$(MSYS_NO_PATHCONV=1 openssl req -x509 -newkey rsa:2048 -sha256 -nodes -days 30 \
  -keyout "$key" -out "$crt" \
  -subj "/CN=localhost" \
  -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" \
  -addext "basicConstraints=critical,CA:FALSE" \
  -addext "extendedKeyUsage=serverAuth" 2>&1)"; then
  echo "$err" >&2
  exit 1
fi

# nginx runs as uid 101 inside its container and reads the key through a
# read-only bind mount, so the key must be readable by that uid. 0644 is
# acceptable only because this is a throwaway, 30-day, localhost-only key.
chmod 0644 "$key" "$crt"

echo "wrote $crt and $key (self-signed, CN=localhost, 30 days)"
openssl x509 -in "$crt" -noout -subject -enddate
