# Remix mini — 自建 Armbian 打包板配置
#
# 目标：X-Powers AC200 百兆 PHY 在 mainline 6.18 下可驱动。
# 方法：官方 armbian/build + armbian/os + 本仓库 userpatches；不 fork 构建框架。
#
# 硬件基线：
#   - SoC = Allwinner H64，与 A64 同 die，family 用 sun50iw1
#   - eMMC 在 Android 5.1 为 mmcblk0、Armbian 为 mmcblk1；Wi-Fi = rtl8723bs
#   - 串口 = UART1 (PG6/PG7)
#   - 以太网 PHY = X-Powers AC200 @ I2C0 0x10，EMAC@1c30000，RMII
#   - BootROM 要求 TOC0；精确安全熔丝状态未取得安全世界直读证据
#
# eMMC 引导链：TOC0 U-Boot 写 sector16 → Android 5.1 root → UMS 写盘。
# Armbian 标准 eGON 镜像写盘后必须补 TOC0-DTB。

BOARD_NAME="Remix mini"
BOARD_VENDOR="remix"
BOARDFAMILY="sun50iw1"
BOARD_MAINTAINER="Remix"
INTRODUCED="2015"

# ---- 内核 ---------------------------------------------------------------
KERNEL_TARGET="current"
KERNEL_TEST_TARGET="current"

# ---- U-Boot -------------------------------------------------------------
# 标准 Armbian U-Boot 出 eGON；eMMC 使用 UMS 仓库已验证的 TOC0 引导件。
BOOTCONFIG="pine64_plus_defconfig"
CRUSTCONFIG="a64_defconfig"

# ---- 内核设备树 ---------------------------------------------------------
# 目录必须叫 dt_64：Armbian sunxi-6.18 的 0000.patching_config.yaml
# 只从 dt_64 复制 bare DTS。放 dt/ 会静默使用主线 DTS，AC200 不会使能。
BOOT_FDT_FILE="allwinner/sun50i-h64-remix-mini.dtb"

# 已验证 TOC0-DTB 固定读取历史 -pc 路径。镜像打包时显式复制一份，
# 不依赖软链接或后续手工补文件；两条路径都必须存在且逐字节一致。
function config_pre_umount_final_image() {
	local new_dtb="$MOUNT/boot/dtb/allwinner/sun50i-h64-remix-mini.dtb"
	local legacy_dtb="$MOUNT/boot/dtb/allwinner/sun50i-h64-remix-mini-pc.dtb"
	local candidate
	if [ ! -f "$new_dtb" ]; then
		for candidate in "$MOUNT"/boot/dtb-*/allwinner/sun50i-h64-remix-mini.dtb; do
			[ -f "$candidate" ] || continue
			install -D -m 0644 "$candidate" "$new_dtb"
			break
		done
	fi
	[ -f "$new_dtb" ] || { display_alert "Remix mini DTB missing: $new_dtb" "err"; return 1; }
	install -D -m 0644 "$new_dtb" "$legacy_dtb"
	cmp -s "$new_dtb" "$legacy_dtb" || { display_alert "Remix mini DTB compatibility copy mismatch" "err"; return 1; }
	display_alert "Installed Remix mini DTB compatibility copy" "$legacy_dtb" "info"
}

# ---- AC200 以太网驱动 ---------------------------------------------------
# 旧 AC200_PHY 与新 XPOWERS_ACX00_PHY 匹配同一个 0044:1400 PHY。旧驱动
# 不控制 package 的 EPHY 电源/RMII 寄存器；实机强制绑定旧驱动会稳定复现
# sun8i DMA reset 100 ms 超时，切回新驱动立即恢复。必须从内核配置层关闭
# 旧驱动，使旧 .ko 不进入 deb/rootfs/initramfs；只在 rootfs blacklist 不够，
# 因为 initramfs 可能先加载两个模块并发生驱动绑定竞争。
# CKI_24M 来自 R_PWM ch0/PL10；PWM-clock 与 sun4i PWM 必须内建。
function custom_kernel_config__remix_ac200() {
	opts_y+=(
		CONFIG_PWM
		CONFIG_COMMON_CLK_PWM
		CONFIG_PWM_SUN4I
	)
	opts_m+=(
		CONFIG_MFD_AC200
		CONFIG_XPOWERS_ACX00_PHY
	)
	opts_n+=(
		CONFIG_AC200_PHY
	)
	kernel_config_modifying_hashes+=("remix_ac200=$(declare -f custom_kernel_config__remix_ac200 | sha256sum | cut -d ' ' -f1)")
}

# ---- Android binder（redroid 容器化 Android 的内核侧要求）------------------
# 6.18.64 armbian/linux 主线 C binder（drivers/android: binder.c + binderfs.c，
# 已对 tag v6.18.64 核实 Kconfig）。ANDROID_BINDER_IPC / ANDROID_BINDERFS 都是
# bool——只能内建，不能 =m；依赖 MMU && NET，arm64 sunxi64 均满足。设备名列表
# CONFIG_ANDROID_BINDER_DEVICES 默认 "binder,hwbinder,vndbinder"，正是 redroid
# 所需，无需改动。内建 = 零新增 .ko：内核更新只换 Image，modules 目录不变。
# ashmem 主线不存在：redroid 侧须用 androidboot.use_memfd=true。
function custom_kernel_config__remix_binder() {
	opts_y+=(
		CONFIG_ANDROID_BINDER_IPC
		CONFIG_ANDROID_BINDERFS
	)
	kernel_config_modifying_hashes+=("remix_binder=$(declare -f custom_kernel_config__remix_binder | sha256sum | cut -d ' ' -f1)")
}

# ---- 32 位 compat（redroid 跑 32 位 APK 的前提）----------------------------
# 2026-12-19 实机证认：redroid:12 容器 init 读不到
# /proc/sys/vm/mmap_rnd_compat_bits 即 signal 6 abort（该 sysctl 仅在
# CONFIG_COMPAT=y 时存在），且 32 位 ELF exec 直接 Exec format error
# （boringssl_self_test32）。设备内核配置为 # CONFIG_COMPAT is not set。
# 目标 mytv APK 纯 armeabi-v7a，无 COMPAT 则装不上也跑不了。A53 硬件原生
# 支持 AArch32 EL0，开启纯属增量，对启动链无风险。
function custom_kernel_config__remix_compat32() {
	opts_y+=(
		CONFIG_COMPAT
	)
	kernel_config_modifying_hashes+=("remix_compat32=$(declare -f custom_kernel_config__remix_compat32 | sha256sum | cut -d ' ' -f1)")
}

# ---- PSI pressure stall info（redroid 内 Android lmkd 存活的前提）-----------
# 2026-12-21 实机根因：redroid:9 容器里 Android 的 lmkd 反复 exit，HDMI 刷
# "No kernel memory.pressure_level support (errno=2)"。lmkd 启动时要向内核注册
# 内存压力监控，二选一：
#   (a) PSI  -> /proc/pressure/memory（主线 CONFIG_PSI，无 depends，只 select KERNFS）
#   (b) vmpressure -> cgroup-v1 的 memory.pressure_level
# 本板 rootfs 是 cgroup-v2 only，没有 v1 的 memory.pressure_level，路线 (b) 不成立；
# 内核 LMK 驱动（CONFIG_ANDROID_LOW_MEMORY_KILLER）主线 6.18 也不存在。
# 所以唯一能开、也真正生效的是 CONFIG_PSI=y。不开 PSI：lmkd 进程启动即退出，
# init 每 5 秒重启一次并刷屏，system_server 反复崩溃（Android 12 表现更剧烈）。
# PSI_DEFAULT_DISABLED 保持默认 n -> PSI 开机即启用，无需 cmdline psi=1。
# 与 remix-mini-minimal.csc 中同名函数保持一致（两个 profile 都要 PSI）。
function custom_kernel_config__remix_psi() {
	opts_y+=(
		CONFIG_PSI
	)
	kernel_config_modifying_hashes+=("remix_psi=$(declare -f custom_kernel_config__remix_psi | sha256sum | cut -d ' ' -f1)")
}
