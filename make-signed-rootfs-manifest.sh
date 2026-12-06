#!/usr/bin/env bash
# Create a signed manifest for prebuilt amd64 and arm64 rootfs archives.
set -Eeuo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: $0 v1.00001 ARTIFACT_DIR PRIVATE_KEY" >&2
  exit 2
fi
tag="$1"
dir="$2"
key="$3"
[[ "$tag" =~ ^v1\.[0-9]{5}$ ]] || { echo "[X] Invalid release tag" >&2; exit 1; }
[ -d "$dir" ] && [ -r "$key" ] || { echo "[X] Artifact directory or private key missing" >&2; exit 1; }
script_dir=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/tcpquality-manifest.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
openssl pkey -in "$key" -pubout -out "$tmp/public.pem" 2>/dev/null
sed -n '/^-----BEGIN PUBLIC KEY-----$/,/^-----END PUBLIC KEY-----$/p' \
  "$script_dir/runTcpQuality-rootfs.sh" > "$tmp/expected-public.pem"
cmp -s "$tmp/public.pem" "$tmp/expected-public.pem" || {
  echo "[X] Private key does not match the trusted rootfs verification key" >&2
  exit 1
}
python3 - "$tag" "$dir" "$tmp/unsigned.json" <<'PY'
import hashlib, json, pathlib, sys
tag, directory, output = sys.argv[1:]
directory = pathlib.Path(directory)
manifest = {"version": tag, "architectures": {}}
for arch in ("amd64", "arm64"):
    values = []
    for fmt in ("xz", "gz"):
        path = directory / f"tcpquality-rootfs-{arch}.tar.{fmt}"
        h = hashlib.sha256()
        with path.open("rb") as f:
            for block in iter(lambda: f.read(1024 * 1024), b""):
                h.update(block)
        size = path.stat().st_size
        if size <= 0:
            raise ValueError(f"empty archive: {path}")
        values.append((path.name, h.hexdigest(), size))
    primary, fallback = values
    manifest["architectures"][arch] = {
        "file": primary[0], "sha256": primary[1], "size": primary[2],
        "fallbackFile": fallback[0], "fallbackSha256": fallback[1], "fallbackSize": fallback[2],
    }
pathlib.Path(output).write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
PY
bash "$script_dir/sign-rootfs-manifest.sh" "$key" "$tmp/unsigned.json" "$dir/rootfs-manifest.json"
