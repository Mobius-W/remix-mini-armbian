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

BOARD_NAME="Remix mini minimal"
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
# 与 remix-mini.csc 中同名函数保持一致（两个 profile 都要 binder）。
# 6.18.64 armbian/linux 主线 C binder：ANDROID_BINDER_IPC / ANDROID_BINDERFS
# 都是 bool，只能内建；依赖 MMU && NET 均满足。binder 不在 minimal.disable
# 裁剪清单里（清单只裁 =m 模块，binder 基线默认 n、不在其中）。
function custom_kernel_config__remix_binder() {
	opts_y+=(
		CONFIG_ANDROID_BINDER_IPC
		CONFIG_ANDROID_BINDERFS
	)
	kernel_config_modifying_hashes+=("remix_binder=$(declare -f custom_kernel_config__remix_binder | sha256sum | cut -d ' ' -f1)")
}

# ---- 32 位 compat（redroid 跑 32 位 APK 的前提）----------------------------
# 与 remix-mini.csc 中同名函数保持一致（两个 profile 都要能跑 32 位 APK）。
# 根因见 remix-mini.csc 注释：redroid init 需要
# /proc/sys/vm/mmap_rnd_compat_bits（仅 CONFIG_COMPAT=y 时存在），且
# armeabi-v7a ELF 执行依赖 COMPAT。
function custom_kernel_config__remix_compat32() {
	opts_y+=(
		CONFIG_COMPAT
	)
	kernel_config_modifying_hashes+=("remix_compat32=$(declare -f custom_kernel_config__remix_compat32 | sha256sum | cut -d ' ' -f1)")
}

# ---- PSI pressure stall info（redroid 内 Android lmkd 存活的前提）-----------
# 与 remix-mini.csc 中同名函数保持一致（两个 profile 都要 PSI）。
# 本板 cgroup-v2 only，lmkd 无法走 cgroup-v1 vmpressure 回退；主线 6.18 也没有
# ANDROID_LOW_MEMORY_KILLER。唯一有效开关是 CONFIG_PSI=y（/proc/pressure/memory）。
# 不开 PSI：lmkd 启动即退出、每 5 秒重启刷屏（2026-12-21 实机 HDMI 日志）。
# 详见 remix-mini.csc 同名函数的完整根因说明。
function custom_kernel_config__remix_psi() {
	opts_y+=(
		CONFIG_PSI
	)
	kernel_config_modifying_hashes+=("remix_psi=$(declare -f custom_kernel_config__remix_psi | sha256sum | cut -d ' ' -f1)")
}

# ---- 最小内核：只关掉本盒子完全用不到的模块 -------------------------------
# 由 workflow_dispatch 的 profile=minimal 选择本板配置。full 路径仍用 remix-mini.csc，
# 行为与 2026-12-05 成功镜像完全一致；这里不改任何“必须驱动”的符号，只裁剪
# 摄像头传感器 / 外置 DRM 屏与桥 / 无关传感器 / 不用的文件系统与网络协议 663 个 =m。
# 保留项由 CI 的 Verify artifacts 步骤逐条 assert，Kconfig 依赖若悄悄关掉必需项会直接 fail。
function custom_kernel_config__remix_minimal() {
	local disable_file="${USERPATCHES_PATH:-}/config/remix-mini-minimal.disable"
	local sym
	if [[ -f "$disable_file" ]]; then
		while IFS= read -r sym; do
			case "$sym" in ''|'#'*) continue ;; esac
			opts_n+=("$sym")
		done < "$disable_file"
		kernel_config_modifying_hashes+=("remix_minimal=$(sha256sum < "$disable_file" | cut -d ' ' -f1)")
	else
		echo "::error::minimal profile 缺裁剪清单 $disable_file"
		return 1
	fi
}
