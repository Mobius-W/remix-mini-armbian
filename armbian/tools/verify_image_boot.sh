#!/bin/bash
# Verify the actual rootfs inside an Armbian image, not just kernel build outputs.
# Usage: bash verify_image_boot.sh /path/to/rootfs.ext4
# Read-only: debugfs is used without -w.
set -euo pipefail

# Minimal SSH services often omit sbin from PATH even though debugfs is installed.
export PATH="$PATH:/usr/sbin:/sbin"

ROOTFS="${1:-}"
[ -n "$ROOTFS" ] || { echo "usage: $0 /path/to/rootfs.ext4" >&2; exit 2; }
[ -f "$ROOTFS" ] || [ -b "$ROOTFS" ] || { echo "rootfs image not found: $ROOTFS" >&2; exit 2; }
for cmd in debugfs dtc gzip find cmp sed grep lsinitramfs od dd tr python3; do
  command -v "$cmd" >/dev/null || { echo "required command missing: $cmd" >&2; exit 2; }
done

WORK=$(mktemp -d /tmp/remix-image-verify.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
cd "$WORK"

fail(){ echo "  FAIL $*" >&2; exit 1; }
ok(){ echo "  OK   $*"; }
debugfs_read(){
  local path="$1" output="$2" resolved
  resolved=$(resolve_path "$path") || return 1
  debugfs -R "cat $resolved" "$ROOTFS" > "$output" 2>/dev/null || return 1
  [ -s "$output" ]
}
resolve_path(){
  local path="$1" stat_out target parent depth=0
  while [ "$depth" -lt 8 ]; do
    stat_out=$(debugfs -R "stat $path" "$ROOTFS" 2>/dev/null) || return 1
    if ! grep -q 'Type: symlink' <<< "$stat_out"; then
      printf '%s\n' "$path"
      return 0
    fi
    target=$(sed -n 's/^.*Fast link dest: "\(.*\)"$/\1/p' <<< "$stat_out")
    [ -n "$target" ] || return 1
    case "$target" in
      /*) path="$target" ;;
      *)
        parent=${path%/*}
        path="${parent:+$parent/}$target"
        ;;
    esac
    depth=$((depth + 1))
  done
  return 1
}
path_exists(){
  local out resolved
  resolved=$(resolve_path "$1") || return 1
  out=$(debugfs -R "stat $resolved" "$ROOTFS" 2>/dev/null) || return 1
  grep -q 'Size:' <<< "$out"
}
list_dir(){
  debugfs -R "ls -p $1" "$ROOTFS" 2>/dev/null \
    | sed -n 's#^[^/]*/[^/]*/[^/]*/[^/]*/[^/]*/\([^/][^/]*\)/.*$#\1#p'
}

echo "=== rootfs ==="
ROOT_STAT=$(debugfs -R "stat /" "$ROOTFS" 2>/dev/null) || fail "not a readable ext4 rootfs"
grep -q 'Inode:' <<< "$ROOT_STAT" || fail "ext4 root inode missing"
ok "$ROOTFS is a readable ext4 rootfs"

LEGACY=/boot/dtb/allwinner/sun50i-h64-remix-mini-pc.dtb
NEW=/boot/dtb/allwinner/sun50i-h64-remix-mini.dtb
for path in /boot/Image /boot/uInitrd "$LEGACY" "$NEW" /boot/armbianEnv.txt; do
  path_exists "$path" || fail "required boot path missing: $path"
  ok "$path exists"
done

debugfs_read "$LEGACY" legacy.dtb || fail "cannot extract $LEGACY"
debugfs_read "$NEW" new.dtb || fail "cannot extract $NEW"
cmp -s legacy.dtb new.dtb || fail "legacy and current DTB copies differ"
ok "legacy and current DTB copies are byte-identical"

dtc -I dtb -O dts legacy.dtb > legacy.dts 2>dtc.err || {
  sed -n '1,8p' dtc.err >&2
  fail "dtc cannot decompile the DTB loaded by the verified bootloader"
}
for token in \
    'compatible = "x-powers,ac200"' \
    'compatible = "x-powers,ac200-ephy-package"' \
    'compatible = "allwinner,sun50i-a64-emac"' \
    'compatible = "ethernet-phy-id0044.1400"' \
    'compatible = "pwm-clock"' \
    'pwm@1f03800'; do
  grep -qF "$token" legacy.dts || fail "DTB missing required token: $token"
  ok "DTB contains $token"
done
python3 - legacy.dts <<'PY'
import re
import sys

text = open(sys.argv[1], encoding="utf-8").read()


def node(name):
    match = re.search(r"(?ms)^(\t+)" + re.escape(name) + r" \{\n(.*?)^\1\};", text)
    if not match:
        raise SystemExit(f"missing DTB node: {name}")
    return match.group(2)


def cells(block, prop):
    match = re.search(r"(?m)^\s*" + re.escape(prop) + r" = <([^>]+)>;", block)
    if not match:
        raise SystemExit(f"missing DTB property: {prop}")
    return [int(value, 0) for value in match.group(1).split()]


clock = node("ac200-clk")
pwm = node("pwm@1f03800")
if 'compatible = "pwm-clock"' not in clock:
    raise SystemExit("ac200-clk is not a pwm-clock")
if cells(clock, "clock-frequency") != [0x16E3600]:
    raise SystemExit("ac200-clk is not configured for 24 MHz")
pwms = cells(clock, "pwms")
if len(pwms) != 4 or pwms[1:] != [0, 42, 0]:
    raise SystemExit(f"unexpected ac200-clk PWM specifier: {pwms}")
if cells(pwm, "phandle") != [pwms[0]]:
    raise SystemExit("ac200-clk does not reference the R_PWM controller")
if 'status = "okay"' not in pwm:
    raise SystemExit("R_PWM controller is not enabled")
print("  OK   ac200-clk uses enabled R_PWM channel 0 with a 42 ns period at 24 MHz")

# HDMI audio: the legacy sound_hdmi node is the only description that makes
# sound on this board (sun9i-hdmi-audio machine driver, card1 = sun9ihdmi).
# The simple-audio-card hdmi-sound node registers a card but stays silent, so
# it must be disabled. Both claim i2s2 + hdmi, only one may be okay.
sound_hdmi = node("sound_hdmi")
if "allwinner,sun9i-a80-hdmi-audio" not in sound_hdmi:
    raise SystemExit("sound_hdmi node is not the sun9i-a80-hdmi-audio card")
if 'status = "okay"' not in sound_hdmi:
    raise SystemExit("sound_hdmi is not enabled (HDMI audio would be silent)")
if 'status = "disabled"' not in node("hdmi-sound"):
    raise SystemExit("hdmi-sound simple-card node is enabled and will steal i2s2+hdmi")
if 'status = "okay"' not in node("i2s@1c22800"):
    raise SystemExit("i2s2 is not enabled")
print("  OK   HDMI audio: sound_hdmi = okay, hdmi-sound = disabled, i2s2 = okay")
PY
if grep -qF 'x-powers,xmii-rx-clock-inverted' legacy.dts; then
  fail "DTB contains the physically disproven RX-clock inversion property"
fi
ok "DTB does not contain RX-clock inversion"

debugfs_read /boot/armbianEnv.txt armbianEnv.txt || fail "cannot read armbianEnv.txt"
grep -qxF 'fdtfile=allwinner/sun50i-h64-remix-mini.dtb' armbianEnv.txt \
  || fail "armbianEnv.txt does not select the current Remix mini DTB"
ok "armbianEnv.txt selects the current Remix mini DTB"

echo "=== kernel modules ==="
MODULE_NAMES=$(list_dir /usr/lib/modules)
VERSION_COUNT=$(grep -Ec '^[0-9][0-9A-Za-z.+_-]*$' <<< "$MODULE_NAMES" || true)
[ "$VERSION_COUNT" -eq 1 ] \
  || fail "expected exactly one versioned /usr/lib/modules directory, found $VERSION_COUNT"
KVER=$(grep -E '^[0-9][0-9A-Za-z.+_-]*$' <<< "$MODULE_NAMES")
ok "kernel version directory: $KVER"
path_exists "/usr/lib/modules/$KVER/modules.dep" || fail "modules.dep missing"
mkdir -p modules
debugfs -R "rdump /usr/lib/modules/$KVER $WORK/modules" "$ROOTFS" >/dev/null 2>&1
for pattern in ac200.ko xpowers-acx00.ko '*8723bs*.ko'; do
  FOUND=$(find modules -type f -name "$pattern" -print -quit)
  [ -n "$FOUND" ] || fail "required kernel module missing: $pattern"
  ok "$pattern exists"
done
LEGACY_KO=$(find modules -type f -name 'ac200-phy.ko' -print -quit)
[ -z "$LEGACY_KO" ] || fail "legacy ac200-phy.ko is present in the rootfs"
ok "legacy ac200-phy.ko is absent from the rootfs"

echo "=== initramfs PHY driver selection ==="
debugfs_read /boot/uInitrd uInitrd || fail "cannot extract /boot/uInitrd"
if ! lsinitramfs uInitrd > initramfs.list 2>/dev/null; then
  MAGIC=$(od -An -tx1 -N4 uInitrd | tr -d ' \n')
  [ "$MAGIC" = "27051956" ] || fail "/boot/uInitrd is neither a plain initramfs nor a U-Boot legacy image"
  dd if=uInitrd of=initrd.raw bs=64 skip=1 status=none
  lsinitramfs initrd.raw > initramfs.list 2>/dev/null || fail "cannot list the initramfs payload"
fi
if grep -qE '/ac200-phy\.ko$' initramfs.list; then
  fail "legacy ac200-phy.ko is present in the initramfs and can win early PHY binding"
fi
ok "legacy ac200-phy.ko is absent from the initramfs"
grep -qE '/xpowers-acx00\.ko$' initramfs.list \
  || fail "xpowers-acx00.ko is missing from the initramfs"
ok "xpowers-acx00.ko is present in the initramfs"

echo "=== kernel configuration ==="
BOOT_NAMES=$(list_dir /boot)
CFG_NAME=
CFG_COUNT=0
while IFS= read -r name; do
  case "$name" in
    "config-$KVER"|"config-$KVER.gz")
      CFG_NAME="$name"
      CFG_COUNT=$((CFG_COUNT + 1))
      ;;
  esac
done <<< "$BOOT_NAMES"
[ "$CFG_COUNT" -eq 1 ] \
  || fail "expected exactly one /boot/config-$KVER[.gz] file, found $CFG_COUNT"
CFG_PATH=$(resolve_path "/boot/$CFG_NAME") || fail "cannot resolve /boot/$CFG_NAME"
case "$CFG_NAME" in
  *.gz)
    gzip -dc < <(debugfs -R "cat $CFG_PATH" "$ROOTFS" 2>/dev/null) > kernel.config \
      || fail "cannot decompress /boot/$CFG_NAME"
    ;;
  *)
    debugfs -R "cat $CFG_PATH" "$ROOTFS" > kernel.config 2>/dev/null \
      || fail "cannot read /boot/$CFG_NAME"
    ;;
esac
[ -s kernel.config ] || fail "decompressed kernel configuration is empty"
for want in \
    CONFIG_MFD_AC200=m CONFIG_XPOWERS_ACX00_PHY=m \
    CONFIG_PWM=y CONFIG_COMMON_CLK_PWM=y CONFIG_PWM_SUN4I=y \
    CONFIG_STMMAC_ETH=y CONFIG_DWMAC_SUN8I=m \
    CONFIG_RTL8723BS=m CONFIG_CFG80211=m CONFIG_MAC80211=m; do
  grep -qxF "$want" kernel.config || fail "kernel configuration missing $want"
  ok "$want"
done
grep -qxF '# CONFIG_AC200_PHY is not set' kernel.config \
  || fail "legacy CONFIG_AC200_PHY is not disabled"
ok "CONFIG_AC200_PHY is disabled"

echo "=== SSH service ==="
SSH_LIST=$(debugfs -R "ls -p /etc/systemd/system/multi-user.target.wants" "$ROOTFS" 2>/dev/null || true)
if grep -qE 'ssh\.service|sshd\.service' <<< "$SSH_LIST"; then
  ok "ssh.service is enabled for multi-user.target"
else
  fail "ssh.service is not enabled for multi-user.target"
fi

echo "IMAGE-BOOT-VERIFY-PASS"
