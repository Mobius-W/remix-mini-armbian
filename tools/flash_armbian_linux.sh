#!/bin/bash
# Linux: write an Armbian image through UMS and install TOC0-DTB at LBA 16.
set -euo pipefail

die(){ echo "ERROR: $*" >&2; exit 1; }

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
IMG="${IMG:-}"
BOOT="${BOOT:-$ROOT/../remix-mini-ums-uboot/release/uboot-toc0-dtb.bin}"
DISK="${DISK:-}"
EXPECT_SHA256="${EXPECT_SHA256:-}"
EXPECT_BOOT_SHA256="${EXPECT_BOOT_SHA256:-3319177bae410fafa164264af06438f822119eb51eef3d98c9f9929fc7b95fad}"
EXPECT_DISK_BYTES="${EXPECT_DISK_BYTES:-}"
BACKUP="${BACKUP:-}"
MODEL=""

[ "$(id -u)" -eq 0 ] || die "run as root"
[ -n "$DISK" ] || die "set DISK=/dev/sdX explicitly"
[ -b "$DISK" ] || die "$DISK is not a block device"
[ -f "$IMG" ] && [ -s "$IMG" ] || die "IMG does not exist or is empty"
[ -f "$BOOT" ] && [ -s "$BOOT" ] || die "BOOT does not exist or is empty"
[ -n "$EXPECT_SHA256" ] || die "set EXPECT_SHA256 from a trusted SHA256SUMS file"
[ -n "$EXPECT_DISK_BYTES" ] || die "set EXPECT_DISK_BYTES"
[[ "$EXPECT_SHA256" =~ ^[0-9a-fA-F]{64}$ ]] || die "EXPECT_SHA256 must be 64 hex characters"
[[ "$EXPECT_BOOT_SHA256" =~ ^[0-9a-fA-F]{64}$ ]] || die "EXPECT_BOOT_SHA256 must be 64 hex characters"
[[ "$EXPECT_DISK_BYTES" =~ ^[0-9]+$ ]] || die "EXPECT_DISK_BYTES must be numeric"
for cmd in sha256sum lsblk python3 od tr sed stat dd; do
  command -v "$cmd" >/dev/null || die "$cmd is required"
done

IMG_SHA=$(sha256sum "$IMG" | awk '{print $1}')
BOOT_SHA=$(sha256sum "$BOOT" | awk '{print $1}')
[ "$IMG_SHA" = "$EXPECT_SHA256" ] || die "image SHA256 mismatch: $IMG_SHA"
[ "$BOOT_SHA" = "$EXPECT_BOOT_SHA256" ] || die "bootloader SHA256 mismatch: $BOOT_SHA"
IMG_SIZE=$(stat -c%s "$IMG")
BOOT_SIZE=$(stat -c%s "$BOOT")
[ $((IMG_SIZE % 512)) -eq 0 ] || die "image size is not 512-byte aligned"
[ "$(od -An -tx1 -N8 "$BOOT" | tr -d ' \n')" = "544f43302e474c48" ] || die "bootloader is not TOC0.GLH"

check_target(){
  local disk_size mounts
  disk_size=$(lsblk -b -dn -o SIZE "$DISK" | tr -d ' ')
  MODEL=$(lsblk -dn -o MODEL "$DISK" | sed 's/^ *//;s/ *$//')
  [ "$disk_size" = "$EXPECT_DISK_BYTES" ] || die "capacity mismatch: $disk_size != $EXPECT_DISK_BYTES"
  printf '%s' "$MODEL" | grep -q 'UMS disk 0' || die "not UMS disk 0 (model: $MODEL)"
  mounts=$(lsblk -nr -o MOUNTPOINT "$DISK")
  [ -z "$mounts" ] || die "target has mounted partitions; unmount them first"
  [ "$IMG_SIZE" -le "$EXPECT_DISK_BYTES" ] || die "image is larger than target"
}
check_target

echo "Target : $DISK ($MODEL)"
echo "Capacity: $EXPECT_DISK_BYTES bytes"
echo "Image  : $IMG ($IMG_SIZE bytes, $IMG_SHA)"
echo "Boot   : $BOOT ($BOOT_SIZE bytes, $BOOT_SHA)"
echo "Backup : ${BACKUP:-<none>}"
if [ -t 0 ]; then
  printf 'Type ERASE-REMIX-MINI to continue: '
  read -r answer
else
  answer="${CONFIRM_ERASE:-}"
fi
[ "$answer" = "ERASE-REMIX-MINI" ] || die "confirmation mismatch; nothing written"
if [ -z "$BACKUP" ]; then
  if [ -t 0 ]; then
    printf 'No backup requested. Type NO-BACKUP-ACK to continue: '
    read -r answer
  else
    answer="${NO_BACKUP_ACK:-}"
  fi
  [ "$answer" = "NO-BACKUP-ACK" ] || die "set BACKUP or explicitly acknowledge no backup"
else
  [ ! -e "$BACKUP" ] || die "backup path already exists: $BACKUP"
fi

TMP=$(mktemp -d /tmp/remix-flash.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
python3 - "$BOOT" "$TMP/boot.padded" <<'PY'
import pathlib, sys
src, dst = map(pathlib.Path, sys.argv[1:])
data = src.read_bytes()
pad = (-len(data)) % 512
dst.write_bytes(data + b"\0" * pad)
print(f"padded bootloader: {len(data)} -> {dst.stat().st_size} bytes (+{pad})")
PY
PADDED_SIZE=$(stat -c%s "$TMP/boot.padded")

if [ -n "$BACKUP" ]; then
  echo "== Full eMMC backup =="
  check_target
  dd if="$DISK" of="$BACKUP" bs=4M status=progress conv=fsync
  [ "$(stat -c%s "$BACKUP")" -eq "$EXPECT_DISK_BYTES" ] || die "backup size mismatch"
  echo "Backup SHA256: $(sha256sum "$BACKUP" | awk '{print $1}')"
  check_target
fi

echo "== Write Armbian image =="
check_target
dd if="$IMG" of="$DISK" bs=4M status=progress conv=fsync

echo "== Verify complete image readback =="
python3 - "$DISK" "$IMG" <<'PY'
import pathlib, sys
raw, ref = sys.argv[1], pathlib.Path(sys.argv[2])
size = ref.stat().st_size
with open(raw, 'rb', buffering=0) as r, ref.open('rb') as f:
    off = 0
    while off < size:
        n = min(4 << 20, size - off)
        if r.read(n) != f.read(n):
            raise SystemExit(f"readback mismatch near offset {off}")
        off += n
print(f"image readback PASS ({size} bytes)")
PY

echo "== Write TOC0-DTB at LBA 16 =="
check_target
dd if="$TMP/boot.padded" of="$DISK" bs=512 seek=16 conv=notrunc,fsync status=progress

echo "== Verify complete bootloader readback =="
python3 - "$DISK" "$TMP/boot.padded" "$PADDED_SIZE" <<'PY'
import pathlib, sys
raw, ref = sys.argv[1], pathlib.Path(sys.argv[2])
size = int(sys.argv[3])
with open(raw, 'rb', buffering=0) as r, ref.open('rb') as f:
    r.seek(16 * 512)
    off = 0
    while off < size:
        n = min(4 << 20, size - off)
        if r.read(n) != f.read(n):
            raise SystemExit(f"bootloader readback mismatch near offset {off}")
        off += n
print(f"bootloader readback PASS ({size} bytes)")
PY

sync
echo "PASS: unplug OTG, power off for 3 seconds, then power on normally."
