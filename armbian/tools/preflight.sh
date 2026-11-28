#!/bin/bash
# 本地预检：验证 AC200 backport 补丁能按序应用到 6.18.64，且 DTS 语法正确。
# 全部只读 + 临时目录，不碰设备。用 .66 的 dtc（本机无 dtc）。
set -uo pipefail

ROOT="$(cd "$(cd "$(dirname "$0")/../.." && pwd)" && pwd)"   # .../remixmini
PATCHDIR="$ROOT/armbian/userpatches/kernel/archive/sunxi-6.18"
# Armbian 官方 sunxi-6.18 的 0000.patching_config.yaml 里 dts-directories
# source 名是 dt_64（arm64），copy_bare_files 只认这个名字；放 dt/ 不会被复制。
DTS="$PATCHDIR/dt_64/sun50i-h64-remix-mini-pc.dts"
KVER=6.18.64
BASE="https://raw.githubusercontent.com/gregkh/linux/v${KVER}"
TMP=$(mktemp -d /tmp/remix-preflight.XXXXXX)
trap 'rm -rf "$TMP"' EXIT

fail=0
ok()   { echo "  OK   $*"; }
bad()  { echo "  FAIL $*"; fail=1; }

echo "=== [1] 补丁按序应用到 linux ${KVER} ==="
mkdir -p "$TMP/k/drivers/mfd" "$TMP/k/drivers/net/phy"
for f in drivers/mfd/Kconfig drivers/mfd/Makefile drivers/net/phy/Kconfig drivers/net/phy/Makefile; do
  curl -fsSL --max-time 25 --noproxy '*' "$BASE/$f" -o "$TMP/k/$f" || bad "下载 $f 失败"
done
( cd "$TMP/k" && git init -q && git add -A && git -c user.email=a@b -c user.name=ci commit -qm base )
for p in "$PATCHDIR"/*.patch; do
  [ -e "$p" ] || continue
  printf '  --- %s ... ' "$(basename "$p")"
  if ( cd "$TMP/k" && git apply "$p" 2>"$TMP/apply.err" ); then
    echo OK
  else
    echo FAIL; cat "$TMP/apply.err"; bad "$(basename "$p") apply 失败"
  fi
done
[ -f "$TMP/k/drivers/mfd/ac200.c" ] && ok "MFD 驱动落地" || bad "MFD 驱动缺失"
[ -f "$TMP/k/drivers/net/phy/xpowers/acx00.c" ] && ok "PHY 驱动落地" || bad "PHY 驱动缺失"
grep -qE '^config MFD_AC200' "$TMP/k/drivers/mfd/Kconfig" && ok "MFD Kconfig 符号" || bad "MFD Kconfig 符号缺失"
grep -qE '^config XPOWERS_ACX00_PHY' "$TMP/k/drivers/net/phy/Kconfig" && ok "PHY Kconfig 符号" || bad "PHY Kconfig 符号缺失"

echo
echo "=== [2] 6.18 兼容性（不应出现 6.19+ 才有的 API）==="
if grep -rq 'devm_kzalloc_obj\|devm_kmalloc_obj' "$TMP/k/drivers"; then
  bad "补丁用了 6.18 不存在的 devm_k*_obj API"
else
  ok "无 devm_k*_obj，6.18 兼容"
fi
# struct phy_driver.disable_autonomous_eee 是 6.19+ 才加的成员，
# 6.18 编译会报 "has no member named 'disable_autonomous_eee'"（CI run 46160640574 教训）。
if grep -rq 'disable_autonomous_eee' "$TMP/k/drivers"; then
  bad "补丁用了 6.18 phy_driver 不存在的 disable_autonomous_eee"
else
  ok "无 disable_autonomous_eee，6.18 兼容"
fi

echo
echo "=== [3] DTS 语法（.66 的 dtc）==="
if ssh -o BatchMode=yes -o ConnectTimeout=8 -i ~/.ssh/id_ed25519_wbnet root@10.26.88.66 true 2>/dev/null; then
  # 递归收集 include（dtsi 还会 include 别的 dtsi / dt-bindings），最多 4 轮
  mkdir -p "$TMP/dts/allwinner" "$TMP/dts/bindings"
  cp "$DTS" "$TMP/dts/allwinner/"
  for round in 1 2; do
    for f in "$TMP/dts/allwinner/"*.dts "$TMP/dts/allwinner/"*.dtsi; do
      [ -f "$f" ] || continue
      grep -h '#include' "$f" 2>/dev/null | sed -E 's/.*[<"]([^>"]+)[>"].*/\1/' | sort -u | while read -r inc; do
        [ -n "$inc" ] || continue
        case "$inc" in
          *.dtsi)
            [ -f "$TMP/dts/allwinner/$inc" ] || curl -fsSL --max-time 20 --noproxy '*' "$BASE/arch/arm64/boot/dts/allwinner/$inc" -o "$TMP/dts/allwinner/$inc" 2>/dev/null
            ;;
          dt-bindings/*)
            mkdir -p "$TMP/dts/bindings/$(dirname "$inc")"
            [ -f "$TMP/dts/bindings/$inc" ] || curl -fsSL --max-time 20 --noproxy '*' "$BASE/include/$inc" -o "$TMP/dts/bindings/$inc" 2>/dev/null
            ;;
        esac
      done
    done
  done
  # 头文件之间还有 include（如 arm-gic.h -> irq.h），对 bindings 也递归几轮
  for round in 1; do
    while IFS= read -r f; do
      [ -f "$f" ] || continue
      grep -h '#include' "$f" 2>/dev/null | sed -E 's/.*[<"]([^>"]+)[>"].*/\1/' | sort -u | while read -r inc; do
        case "$inc" in
          dt-bindings/*)
            mkdir -p "$TMP/dts/bindings/$(dirname "$inc")"
            [ -f "$TMP/dts/bindings/$inc" ] || curl -fsSL --max-time 20 --noproxy '*' "$BASE/include/$inc" -o "$TMP/dts/bindings/$inc" 2>/dev/null
            ;;
        esac
      done
    done < <(find "$TMP/dts/bindings" -type f -name '*.h')
  done
  echo "  收集到 $(find "$TMP/dts" -type f | wc -l | tr -d ' ') 个 include 文件"
  tar czf "$TMP/dts.tgz" -C "$TMP/dts" allwinner bindings
  scp -o BatchMode=yes -i ~/.ssh/id_ed25519_wbnet -q "$TMP/dts.tgz" root@10.26.88.66:/tmp/dts.tgz 2>/dev/null
  ssh -o BatchMode=yes -i ~/.ssh/id_ed25519_wbnet root@10.26.88.66 '
    cd /tmp && rm -rf dc-pre && mkdir dc-pre && tar xzf /tmp/dts.tgz -C dc-pre && cd dc-pre
    gcc -E -P -nostdinc -Iallwinner -Ibindings -x assembler-with-cpp \
      allwinner/sun50i-h64-remix-mini-pc.dts -o pre.dts 2>/tmp/cpp-err.txt || exit 2
    dtc -I dts -O dtb -o /tmp/pre-out.dtb pre.dts >/dev/null 2>/tmp/dtc-err.txt || exit 3
    dtc -I dtb -O dts /tmp/pre-out.dtb 2>/dev/null | grep -q "x-powers,ac200" || exit 4
    exit 0' 2>/dev/null
  rc=$?
  case $rc in
    0) ok "DTS 编译通过且含 x-powers,ac200 节点" ;;
    2) bad "DTS cpp 预处理失败: $(ssh -o BatchMode=yes -i ~/.ssh/id_ed25519_wbnet root@10.26.88.66 'head -3 /tmp/cpp-err.txt' 2>/dev/null)" ;;
    3) bad "DTS dtc 编译失败: $(ssh -o BatchMode=yes -i ~/.ssh/id_ed25519_wbnet root@10.26.88.66 'head -3 /tmp/dtc-err.txt' 2>/dev/null)" ;;
    4) bad "DTB 里没有 x-powers,ac200 节点" ;;
    *) bad "DTS 校验异常 rc=$rc" ;;
  esac
else
  echo "  SKIP .66 不可达（本机无 dtc，跳过 DTS 校验）"
fi

echo
if [ "$fail" = "0" ]; then
  echo "===== PREFLIGHT PASS ====="
else
  echo "===== PREFLIGHT FAIL ====="
fi
exit "$fail"
