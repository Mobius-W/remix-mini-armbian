#!/bin/bash
# 本地预检：验证 AC200 backport 补丁能按序应用到 6.18.64，且 DTS 语法正确。
# 全部只读 + 临时目录，不碰设备。用 .66 的 dtc（本机无 dtc）。
set -uo pipefail

ROOT="$(cd "$(cd "$(dirname "$0")/../.." && pwd)" && pwd)"   # .../remixmini
PATCHDIR="$ROOT/armbian/userpatches/kernel/archive/sunxi-6.18"
# Armbian 官方 sunxi-6.18 的 0000.patching_config.yaml 里 dts-directories
# source 名是 dt_64（arm64），copy_bare_files 只认这个名字；放 dt/ 不会被复制。
DTS="$PATCHDIR/dt_64/sun50i-h64-remix-mini.dts"
BOARDCFG="$ROOT/armbian/userpatches/config/boards/remix-mini.csc"
KVER=6.18.64
DTC_HOST="${DTC_HOST:-}"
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
echo "=== [3] DTS 语法与 PWM-clock 约束（.66 的 dtc）==="
# 属性写在子节点之后，dtc 只在内核构建里报 "Properties must precede subnodes"
# （run 47836371940 就是这么白烧一轮）。这条不依赖 dtc，本地先卡住。
if python3 "$(dirname "$0")/lint_dts.py" "$DTS"; then
  ok "DTS 属性/子节点顺序、括号平衡"
else
  bad "DTS 静态 lint 失败（见上）"
fi
grep -qF 'compatible = "pwm-clock"' "$DTS" && ok "AC200 pwm-clock 节点" || bad "DTS 缺 pwm-clock"
grep -qF 'pwms = <&r_pwm 0 42 0>' "$DTS" && ok "R_PWM ch0/PL10 42ns 周期" || bad "DTS 缺 R_PWM ch0/PL10 42ns 周期"
grep -qF 'clocks = <&ac200_clk>' "$DTS" && ok "AC200 消费 pwm-clock" || bad "AC200 未消费 pwm-clock"
if grep -qF 'x-powers,xmii-rx-clock-inverted' "$DTS"; then
  bad "DTS 仍含已实机证伪的 RX inversion"
else
  ok "无 RX inversion"
fi
opts_y_block=$(sed -n '/^[[:space:]]*opts_y+=(/,/^[[:space:]]*)/p' "$BOARDCFG" | grep -vE '^[[:space:]]*#' || true)
opts_m_block=$(sed -n '/^[[:space:]]*opts_m+=(/,/^[[:space:]]*)/p' "$BOARDCFG" | grep -vE '^[[:space:]]*#' || true)
opts_n_block=$(sed -n '/^[[:space:]]*opts_n+=(/,/^[[:space:]]*)/p' "$BOARDCFG" | grep -vE '^[[:space:]]*#' || true)
for sym in CONFIG_PWM CONFIG_COMMON_CLK_PWM CONFIG_PWM_SUN4I; do
  if grep -qxE "[[:space:]]*$sym[[:space:]]*" <<< "$opts_y_block" \
      && ! grep -qxE "[[:space:]]*$sym[[:space:]]*" <<< "$opts_m_block" \
      && ! grep -qxE "[[:space:]]*$sym[[:space:]]*" <<< "$opts_n_block"; then
    ok "板配置内建 $sym"
  else
    bad "板配置未在 opts_y 唯一内建 $sym"
  fi
done
for sym in CONFIG_MFD_AC200 CONFIG_XPOWERS_ACX00_PHY; do
  if grep -qxE "[[:space:]]*$sym[[:space:]]*" <<< "$opts_m_block" \
      && ! grep -qxE "[[:space:]]*$sym[[:space:]]*" <<< "$opts_y_block" \
      && ! grep -qxE "[[:space:]]*$sym[[:space:]]*" <<< "$opts_n_block"; then
    ok "板配置启用模块 $sym"
  else
    bad "板配置未在 opts_m 唯一启用 $sym"
  fi
done
if grep -qxE '[[:space:]]*CONFIG_AC200_PHY[[:space:]]*' <<< "$opts_n_block" \
    && ! grep -qxE '[[:space:]]*CONFIG_AC200_PHY[[:space:]]*' <<< "$opts_y_block" \
    && ! grep -qxE '[[:space:]]*CONFIG_AC200_PHY[[:space:]]*' <<< "$opts_m_block"; then
  ok "板配置禁用旧 CONFIG_AC200_PHY"
else
  bad "板配置未在 opts_n 唯一禁用旧 CONFIG_AC200_PHY"
fi
if [ -n "$DTC_HOST" ] && ssh -o BatchMode=yes -o ConnectTimeout=8 "$DTC_HOST" true 2>/dev/null; then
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
            [ -f "$TMP/dts/allwinner/$inc" ] || curl -fsSL --max-time 25 --retry 3 --retry-delay 4 --noproxy '*' "$BASE/arch/arm64/boot/dts/allwinner/$inc" -o "$TMP/dts/allwinner/$inc" 2>/dev/null
            ;;
          dt-bindings/*)
            mkdir -p "$TMP/dts/bindings/$(dirname "$inc")"
            [ -f "$TMP/dts/bindings/$inc" ] || curl -fsSL --max-time 25 --retry 3 --retry-delay 4 --noproxy '*' "$BASE/include/$inc" -o "$TMP/dts/bindings/$inc" 2>/dev/null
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
            [ -f "$TMP/dts/bindings/$inc" ] || curl -fsSL --max-time 25 --retry 3 --retry-delay 4 --noproxy '*' "$BASE/include/$inc" -o "$TMP/dts/bindings/$inc" 2>/dev/null
            ;;
        esac
      done
    done < <(find "$TMP/dts/bindings" -type f -name '*.h')
  done
  echo "  收集到 $(find "$TMP/dts" -type f | wc -l | tr -d ' ') 个 include 文件"
  # 板级 DTS 用了 &sound_hdmi，这个 label 只存在于 Armbian 的 megous/hdmi-audio-6.18
  # 0012 patch 里（往 sun50i-a64.dtsi 注入 sound_hdmi 节点 + hdmi #sound-dai-cells）。
  # 这里按同一内容往下载下来的 dtsi 里注入一份，否则本地编译会假失败
  # "label or path sound_hdmi not found"。
  python3 - "$TMP/dts/allwinner/sun50i-a64.dtsi" <<'PY'
import sys

path = sys.argv[1]
text = open(path, encoding="utf-8").read()
if "sound_hdmi:" in text:
    sys.exit(0)
stub = '''
	sound_hdmi: sound_hdmi {
		compatible = "allwinner,sun9i-a80-hdmi-audio",
			     "allwinner,sun50i-a64-hdmi-audio";
		status = "disabled";

		codec {
			sound-dai = <&hdmi>;
		};

		cpu {
			sound-dai = <&i2s2>;
		};
	};
'''
idx = text.rstrip().rfind("\n};")
if idx < 0:
    sys.exit("cannot find root node end in %s" % path)
text = text[:idx] + stub + text[idx:]
marker = '\t\thdmi: hdmi@1ee0000 {\n'
if marker in text and "#sound-dai-cells" not in text.split(marker, 1)[1][:200]:
    text = text.replace(marker, marker + "\t\t\t#sound-dai-cells = <0>;\n", 1)
open(path, "w", encoding="utf-8").write(text)
print("  inject     sound_hdmi (Armbian 0012 equivalent) into sun50i-a64.dtsi")
PY
  tar czf "$TMP/dts.tgz" -C "$TMP/dts" allwinner bindings
  remote_dir="/tmp/${TMP##*/}"
  scp -o BatchMode=yes -q "$TMP/dts.tgz" "$DTC_HOST:$remote_dir.tgz" 2>/dev/null
  ssh -o BatchMode=yes "$DTC_HOST" "
    set -e
    d='$remote_dir'
    rm -rf \"\$d\"
    mkdir -p \"\$d\"
    tar xzf '$remote_dir.tgz' -C \"\$d\"
    cd \"\$d\"
    gcc -E -P -nostdinc -Iallwinner -Ibindings -x assembler-with-cpp \
      allwinner/sun50i-h64-remix-mini.dts -o pre.dts 2>cpp-err.txt || exit 2
    dtc -I dts -O dtb -o pre-out.dtb pre.dts >/dev/null 2>dtc-err.txt || exit 3
    dtc -I dtb -O dts pre-out.dtb 2>/dev/null | grep -F 'x-powers,ac200' >/dev/null || exit 4
    exit 0" 2>/dev/null
  rc=$?
  case $rc in
    0) ok "DTS 编译通过且含 x-powers,ac200 节点" ;;
    2) bad "DTS cpp 预处理失败: $(ssh -o BatchMode=yes "$DTC_HOST" "head -3 '$remote_dir/cpp-err.txt'" 2>/dev/null)" ;;
    3) bad "DTS dtc 编译失败: $(ssh -o BatchMode=yes "$DTC_HOST" "head -3 '$remote_dir/dtc-err.txt'" 2>/dev/null)" ;;
    4) bad "DTB 里没有 x-powers,ac200 节点" ;;
    *) bad "DTS 校验异常 rc=$rc" ;;
  esac
else
  echo "  SKIP DTS 编译（本机无 dtc；设置 DTC_HOST=user@host 可远程校验）"
fi

echo
if [ "$fail" = "0" ]; then
  echo "===== PREFLIGHT PASS ====="
else
  echo "===== PREFLIGHT FAIL ====="
fi
exit "$fail"
