#!/bin/bash
# Download-time verification of a CI Armbian image on a read-only Linux helper.
# Usage: IMG=/path/to/Armbian.img HOST=user@host bash tools/verify_armbian_ci.sh
# Only the rootfs partition is streamed to the helper; the Remix mini is never accessed.
set -euo pipefail

HOST="${HOST:-wf7000a}"
IMG="${IMG:-}"
REMOTE_BASE="${REMOTE_BASE:-/tmp/remix-armbian-verify-$(id -u)-$$}"
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
VERIFY_SCRIPT="$SCRIPT_DIR/verify_image_boot.sh"

case "$REMOTE_BASE" in
  /tmp/remix-armbian-verify-*) ;;
  *) echo "REMOTE_BASE must start with /tmp/remix-armbian-verify-" >&2; exit 2 ;;
esac
case "$REMOTE_BASE" in
  *[!A-Za-z0-9_./-]*) echo "REMOTE_BASE contains unsafe characters" >&2; exit 2 ;;
esac
[ -n "$IMG" ] && [ -s "$IMG" ] || { echo "set IMG=<non-empty armbian.img>" >&2; exit 2; }
[ -f "$VERIFY_SCRIPT" ] || { echo "missing verifier: $VERIFY_SCRIPT" >&2; exit 2; }
for cmd in python3 ssh scp; do
  command -v "$cmd" >/dev/null || { echo "required command missing: $cmd" >&2; exit 2; }
done

cleanup(){
  ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" "rm -rf '$REMOTE_BASE'" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "=== [1] local image SHA256 ==="
IMG_SHA=$(python3 - "$IMG" <<'PY'
import hashlib
import sys

h = hashlib.sha256()
with open(sys.argv[1], "rb") as f:
    for chunk in iter(lambda: f.read(1024 * 1024), b""):
        h.update(chunk)
print(h.hexdigest())
PY
)
echo "  $IMG_SHA  $(basename "$IMG")"

echo "=== [2] locate the actual final-image rootfs ==="
PARTITION_INFO=$(python3 - "$IMG" <<'PY'
import json
import shutil
import struct
import subprocess
import sys
import uuid
import zlib

img = sys.argv[1]


def from_sfdisk():
    table = json.loads(subprocess.check_output(["sfdisk", "--json", img]))
    return table["partitiontable"]["partitions"]


def from_mbr(f):
    f.seek(0)
    sector = f.read(512)
    if len(sector) != 512 or sector[510:512] != b"\x55\xaa":
        raise RuntimeError("invalid MBR signature")

    def entry(raw):
        if len(raw) != 16 or raw[4] == 0:
            return None
        start, size = struct.unpack_from("<II", raw, 8)
        if not start or not size:
            return None
        return {"start": start, "size": size,
                "type": f"{raw[4]:02x}", "name": ""}

    parts = [p for i in range(4) if (p := entry(sector[446 + i * 16:462 + i * 16]))]
    base = next((int(p["start"]) for p in parts
                 if p["type"].lower() in {"05", "0f", "85"}), None)
    if base is not None:
        lba = base
        seen = set()
        while lba and lba not in seen:
            seen.add(lba)
            f.seek(lba * 512)
            ebr = f.read(512)
            if len(ebr) != 512 or ebr[510:512] != b"\x55\xaa":
                break
            logical = entry(ebr[446:462])
            if logical:
                logical["start"] = int(logical["start"]) + lba
                parts.append(logical)
            link = entry(ebr[462:478])
            lba = base + int(link["start"]) if link else 0
    return parts


def from_gpt(f):
    f.seek(512)
    header = f.read(512)
    if len(header) != 512 or header[:8] != b"EFI PART":
        raise RuntimeError("invalid GPT header")
    header_size = struct.unpack_from("<I", header, 12)[0]
    if not 92 <= header_size <= 512:
        raise RuntimeError("invalid GPT header size")
    expected_crc = struct.unpack_from("<I", header, 16)[0]
    actual_header = bytearray(header[:header_size])
    actual_header[16:20] = b"\0\0\0\0"
    if zlib.crc32(actual_header) & 0xffffffff != expected_crc:
        raise RuntimeError("GPT header checksum mismatch")
    entries_lba, count, entry_size, entries_crc = struct.unpack_from("<QIII", header, 72)
    if not 128 <= entry_size <= 4096 or count > 16384:
        raise RuntimeError("invalid GPT entry array geometry")
    f.seek(entries_lba * 512)
    data = f.read(count * entry_size)
    if len(data) != count * entry_size:
        raise RuntimeError("truncated GPT entry array")
    if zlib.crc32(data) & 0xffffffff != entries_crc:
        raise RuntimeError("GPT entry array checksum mismatch")
    parts = []
    for index in range(count):
        raw = data[index * entry_size:(index + 1) * entry_size]
        if raw[:16] == b"\0" * 16:
            continue
        start, end = struct.unpack_from("<QQ", raw, 32)
        if end < start:
            raise RuntimeError("invalid GPT partition extent")
        parts.append({
            "start": start,
            "size": end - start + 1,
            "type": str(uuid.UUID(bytes_le=raw[:16])),
            "name": raw[56:128].decode("utf-16-le", errors="replace").split("\0", 1)[0],
        })
    return parts


try:
    with open(img, "rb") as f:
        if shutil.which("sfdisk"):
            parts = from_sfdisk()
        else:
            f.seek(512)
            parts = from_gpt(f) if f.read(8) == b"EFI PART" else from_mbr(f)
        if not parts:
            f.seek(0)
            parts = from_mbr(f)
except (OSError, ValueError, KeyError, subprocess.SubprocessError, RuntimeError) as exc:
    raise SystemExit(f"cannot read partition table: {exc}")

linux_types = {"83", "0fc63daf-8483-4772-8e79-3d69d8477de4"}
roots = [p for p in parts
         if p.get("name") == "rootfs" or str(p.get("type", "")).lower() in linux_types]
if not roots:
    roots = parts
if not roots:
    raise SystemExit("no partitions found")
p = max(roots, key=lambda item: int(item["size"]))
print(int(p["start"]), int(p["size"]))
PY
)
read -r START SECTORS <<< "$PARTITION_INFO"
[ "$START" -ge 0 ] && [ "$SECTORS" -gt 0 ]
ROOTFS_BYTES=$((SECTORS * 512))
echo "  rootfs partition: start=$START sectors=$SECTORS bytes=$ROOTFS_BYTES"

echo "=== [3] prepare read-only helper $HOST ==="
ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" "mkdir -p '$REMOTE_BASE'"
AVAILABLE=$(ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" \
  "python3 -c 'import os,sys; s=os.statvfs(sys.argv[1]); print(s.f_bavail*s.f_frsize)' '$REMOTE_BASE'")
[ "$AVAILABLE" -ge $((ROOTFS_BYTES + 268435456)) ] \
  || { echo "helper needs $((ROOTFS_BYTES + 268435456)) bytes free, has $AVAILABLE" >&2; exit 2; }
scp -o BatchMode=yes -q "$VERIFY_SCRIPT" "$HOST:$REMOTE_BASE/verify_image_boot.sh"

echo "=== [4] stream rootfs to helper (no full-image copy) ==="
python3 - "$IMG" "$START" "$SECTORS" <<'PY' | ssh -o BatchMode=yes -o ConnectTimeout=15 "$HOST" \
  "dd of='$REMOTE_BASE/rootfs.ext4' bs=1M status=none && sync && stat -c%s '$REMOTE_BASE/rootfs.ext4'"
import sys

with open(sys.argv[1], "rb") as f:
    f.seek(int(sys.argv[2]) * 512)
    remaining = int(sys.argv[3]) * 512
    while remaining:
        chunk = f.read(min(1024 * 1024, remaining))
        if not chunk:
            raise SystemExit("image ended before rootfs partition")
        sys.stdout.buffer.write(chunk)
        remaining -= len(chunk)
PY
REMOTE_BYTES=$(ssh -o BatchMode=yes -o ConnectTimeout=8 "$HOST" "stat -c%s '$REMOTE_BASE/rootfs.ext4'")
[ "$REMOTE_BYTES" -eq "$ROOTFS_BYTES" ] || { echo "short remote rootfs: $REMOTE_BYTES" >&2; exit 1; }

echo "=== [5] inspect actual final-image rootfs ==="
ssh -o BatchMode=yes -o ConnectTimeout=15 "$HOST" bash -s -- "$REMOTE_BASE" <<'REMOTE'
set -euo pipefail
BASE="$1"
bash "$BASE/verify_image_boot.sh" "$BASE/rootfs.ext4"
REMOTE

echo "===== VERIFY PASS ====="
