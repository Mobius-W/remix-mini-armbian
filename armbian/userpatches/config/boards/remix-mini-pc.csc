# Jide Remix Mini PC (RM1G) — 自建 Armbian 打包板配置
#
# ★ 目标：以太网（X-Powers AC200 百兆 PHY）在 mainline 6.18 下可驱动。
#   方法论完全对齐 rk3399-mid-linux 的成功路径：
#     - 官方 armbian/build + armbian/os 源码，本仓库只提供 userpatches（免 fork）
#     - 板级 DTS 自己写、驱动自己 backport（AC200 新驱动主线 6.18 尚未合入）
#     - GitHub Actions 云端打包 + 产物硬校验
#
# 硬件基线（2026-11-28 取证）：
#   - SoC = Allwinner H64 (sun50i-h64)，与 A64 同 die，family 用 sun50iw1
#   - 主线 DTS 自 v6.9 起已有 arch/arm64/boot/dts/allwinner/sun50i-h64-remix-mini-pc.dts
#   - eMMC = mmcblk2（sdc2），Wi-Fi = rtl8723bs (mmc1)，串口 = UART1 (PG6/PG7)
#   - 以太网 PHY = X-Powers AC200 @ I2C0 0x34，EMAC@1c30000，RMII
#   - SoC secure-boot fuse 已烧 ⇒ BootROM 只认 TOC0 包装的 SPL（8KiB 处）
#
# 引导链（两条，镜像都带）：
#   - microSD：官方 sunxi eGON SPL（社区 magic blob）或本仓库 TOC0 U-Boot
#   - eMMC：TOC0 U-Boot 写 8KiB（tools/ 下脚本，沿用已实测成功的 UMS 路径）
#   Armbian 官方 pine64 镜像 + 换 fdtfile 已在本机跑通（SSH 10.26.88.103），
#   本配置在此基础上把 DTS/驱动固化进镜像，不再依赖烧录后手工改 armbianEnv.txt。

BOARD_NAME="Remix Mini PC"
BOARD_VENDOR="jide"
BOARDFAMILY="sun50iw1"
BOARD_MAINTAINER="Mobius-W"
INTRODUCED="2015"

# ---- 内核 ---------------------------------------------------------------
# 只跟 current（6.18 LTS）。edge 不碰：AC200 backport 是按 6.18 上下文做的。
KERNEL_TARGET="current"
KERNEL_TEST_TARGET="current"

# ---- U-Boot -------------------------------------------------------------
# sun50iw1 family 官方 pine64_plus_defconfig 出 eGON SPL（MicroSD 用）。
# Remix 的 eMMC 需要 TOC0：见 armbian/u-boot/v2026.10/ 与 docs/引导说明.md。
BOOTCONFIG="pine64_plus_defconfig"
CRUSTCONFIG="a64_defconfig"

# ---- 内核设备树：本板专用，替换官方 pine64 -------------------------------
# 源码：userpatches/kernel/archive/sunxi-6.18/dt_64/sun50i-h64-remix-mini-pc.dts
# ★ 目录必须叫 dt_64：Armbian sunxi-6.18 官方 0000.patching_config.yaml 里
#   dts-directories 的 source 名是 dt_64，copy_bare_files 只认这个名字，
#   放 dt/ 不会被复制进内核树（主线同名 DTS 无 ac200 节点 → 以太网失效）。
# 在主线 remix DTS 基础上加了 AC200 + EMAC + PHY package 节点（ ethernet 使能）。
BOOT_FDT_FILE="allwinner/sun50i-h64-remix-mini-pc.dtb"

# ---- AC200 以太网驱动：主线 6.18 尚未合入，需增量开符号 -------------------
# 背景（2026-11-28 实测主线源码）：
#   - v6.18.64 的 drivers/mfd/Kconfig / drivers/net/phy/Kconfig 完全没有 AC200
#     新驱动符号；Armbian 自带 config 里那条 CONFIG_AC200_PHY=m 是旧驱动残留，
#     在新内核里会被 olddefconfig 静默丢弃（同名符号不存在）。
#   - 新驱动符号：MFD_AC200 + XPOWERS_ACX00_PHY（主线 master 2026-09 合入）。
#   - 依赖 CONFIG_COMMON_CLK / NVMEM / OF_MDIO / REGULATOR / PHY_PACKAGE 均已在
#     Armbian sunxi config 中打开（2026-11-28 核对）。
# 用 custom_kernel_config hook 增量开，不整份覆盖 .config（对齐 3399mid 教训）。
function custom_kernel_config__remix_ac200() {
	opts_m+=(
		CONFIG_MFD_AC200
		CONFIG_XPOWERS_ACX00_PHY
	)
	kernel_config_modifying_hashes+=("remix_ac200=$(declare -f custom_kernel_config__remix_ac200 | sha256sum | cut -d ' ' -f1)")
}
