#!/bin/sh
# Build a test BL31 for the Remix Mini (A64/H64) with:
#   1. the DMA bus gate opened before DMA_SEC is programmed
#   2. the vendor SiP service (0xC000FF05/06) restricted to DMA_SEC
#
# Run on the box itself (native aarch64), e.g.
#   sh /root/tfa_patch/build_bl31.sh
#
# Nothing here touches eMMC: it only produces build/sun50i_a64/**/bl31.bin.

set -e

PATCH_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="${1:-/root/tf-a}"
PLAT="${PLAT:-sun50i_a64}"

echo "== patch dir: $PATCH_DIR"
echo "== source  : $SRC"

if [ ! -d "$SRC" ]; then
	echo "== cloning TF-A (shallow) ..."
	git clone --depth 1 https://github.com/ARM-software/arm-trusted-firmware.git "$SRC"
fi

cd "$SRC"
echo "== TF-A version: $(git describe --always --dirty 2>/dev/null || echo unknown)"

install -m 644 "$PATCH_DIR/sunxi_security.c" plat/allwinner/common/sunxi_security.c
install -m 644 "$PATCH_DIR/sunxi_sip_svc.c"   plat/allwinner/common/sunxi_sip_svc.c

MK=plat/allwinner/common/allwinner-common.mk
if ! grep -q sunxi_sip_svc "$MK"; then
	echo "== adding sunxi_sip_svc.c to BL31_SOURCES"
	sed -i 's#^\(\s*\)\${AW_PLAT}/common/sunxi_security.c#\1${AW_PLAT}/common/sunxi_security.c \\\n\1${AW_PLAT}/common/sunxi_sip_svc.c#' "$MK"
fi
grep -n "sunxi_sip_svc\|sunxi_security" "$MK"

echo "== building BL31 ..."
make PLAT="$PLAT" bl31 -j"$(nproc)" 2>&1 | tail -30

echo "== artifacts"
find build -name 'bl31.bin' -o -name 'bl31.elf' | while read -r f; do
	ls -l "$f"
done
