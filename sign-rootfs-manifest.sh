#!/usr/bin/env bash
# Sign an existing rootfs manifest locally; keep the private key off GitHub.
set -Eeuo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: $0 PRIVATE_KEY UNSIGNED_MANIFEST SIGNED_MANIFEST" >&2
  exit 2
fi
key="$1"
input="$2"
output="$3"
[ -r "$key" ] && [ -r "$input" ] || { echo "[X] Key or manifest is unreadable" >&2; exit 1; }
[ "$input" != "$output" ] || { echo "[X] Input and output must differ" >&2; exit 1; }
[ "$(head -n 1 "$input")" = '{' ] || { echo "[X] Unsupported manifest format" >&2; exit 1; }
if grep -q '"signature"[[:space:]]*:' "$input"; then
  echo "[X] Manifest already contains a signature" >&2
  exit 1
fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/tcpquality-sign.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
openssl dgst -sha256 -sign "$key" -out "$tmp/signature" "$input"
encoded=$(openssl base64 -A -in "$tmp/signature")
{
  printf '{\n  "signature": "%s",\n' "$encoded"
  tail -n +2 "$input"
} > "$output"
echo "[√] Manifest signed locally: $output"
