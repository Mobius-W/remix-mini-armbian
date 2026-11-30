# Remix mini Armbian

面向 Jide Remix mini（Allwinner H64）的无 SD 卡 Armbian 适配。生产源码、设备树、AC200 驱动 backport、CI 和主机端刷写脚本都在本仓库。

## 仓库分工

- [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root)：安全发布版 Android 5.1 root 镜像，仅用于建立初始 Root/UMS 通道。
- [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot)：UMS TOC0 与 Armbian TOC0-DTB 引导件、Android 端写 sector16 工具。
- [本仓库](https://github.com/Mobius-W/remix-mini-armbian)：Armbian userpatches、AC200 修复、CI 镜像和主机端整盘刷写工具。

下载优先使用各仓库 Releases，不要混用历史 artifact。

## 硬件与实测状态

| 部件 | 硬件 | 2026-11-29 实机结果 |
|---|---|---|
| SoC / GPU | Allwinner H64 / Mali-400 MP2 | 正常 |
| 内存 | 1 GB 或 2 GB LPDDR3 | 2 GB 实机正常；1 GB 无实机 |
| eMMC | 8 GB 或 16 GB | 16 GB 实机正常；8 GB 无实机 |
| 有线网 | X-Powers AC200，10/100 Mbps，RMII，PHY 1 | 正常运行已验证 100 Mb/s Full、DHCP 与双向流量；冷启动 reset timeout 根因已定位为旧 PHY 驱动竞争，生产配置关闭旧驱动，待新镜像回归 |
| Wi-Fi / 蓝牙 | Realtek RTL8723BS | Wi-Fi 已联网；蓝牙控制器和固件初始化正常 |
| 显示 / 音频 | HDMI、sun50i-a64-audio | 控制器/声卡已注册；未接显示器，未做音频输出听测 |
| 其他 | IR、RTC、USB Host/OTG、microSD 插槽 | IR/RTC 驱动存在；未按实体遥控器、未测 USB 外设和 microSD |

当前未发现 probe failure 或 NETDEV WATCHDOG。带网线冷启动的 reset timeout 已定位为 PHY 驱动竞争：旧 `Allwinner AC200 EPHY` 与新 `X-Powers AC200/AC300 EPHY` 匹配同一个 `0044:1400` PHY。运行时强制绑定旧驱动后，`sun8i_dwmac_dma_reset()` 稳定复现 100 ms 超时；切回新驱动后立即恢复 100 Mb/s Full。当前实机仍是早期镜像的 `CONFIG_AC200_PHY=m`，所以冷启动仍可能抽中旧驱动；仓库生产配置已关闭旧驱动，CI 会硬校验旧 `.ko` 不进入 deb、rootfs 和 initramfs。先前未证实的 500 ms RXC 候选补丁已从生产补丁序列移除。需要物理附件才能确认的项目已明确标注，不把“未测试”写成“故障”。

## 刷写入口

详细步骤只在对应仓库维护，本页不重复子仓库说明：

1. [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root)：Windows PhoenixUSBPro 刷入，或确认设备已有完整 root。
2. [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot)：从 Android 5.1 root 写 sector16，冷启挂载 `UMS disk 0`。
3. 从[本仓库 Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest)下载镜像与 `SHA256SUMS`，从 UMS Release 下载 `uboot-toc0-dtb.bin`，按主机运行 [macOS](tools/flash_armbian_macos.sh)、[Linux](tools/flash_armbian_linux.sh) 或 [Windows](tools/flash_armbian_windows.ps1) 刷写脚本。
4. 冷启后按[引导与验收说明](armbian/docs/引导说明.md)检查 AC200 有线网。

Windows 支持初始 root 与 PowerShell 刷写；macOS/Linux 支持从已有 root 开始的原生 ADB → UMS → Armbian 流程。Linux 的初始 IMAGEWTY 刷写未实机复测。所有主机脚本都要求正确盘号、容量、独立发布的 SHA256 和二次确认；跳过备份必须单独确认。

## 两个容量版本

- **2 GB + 16 GB**：完整流程和驱动已在实机通过，是当前发布基线。
- **1 GB + 8 GB**：同一 H64 板型和同一驱动/引导链，U-Boot 不含容量专用内存参数，工程判定可通刷；但没有 1+8G 实机，不能写成已实测。镜像分区表不自动扩展到整盘，8 GB 机型会保留未分配空间。

## 关键实现

AC200 没有板载 24 MHz 晶振。原厂 BSP 用 R_PWM ch0 / PL10 输出 CKI_24M；主线 DTS 只写 `osc24M` 不会产生波形。本仓库用 `pwm-clock`（42 ns 周期）启用真实参考时钟，并关闭会抢占 PHY 的旧 `CONFIG_AC200_PHY`。实机已排除 `x-powers,xmii-rx-clock-inverted`，该属性不再使用。

Armbian 标准镜像是 eGON 引导件，不能替代本机要求的 TOC0；写盘后必须补 UMS 仓库的 TOC0-DTB。已验证引导件仍读取历史 `-pc` DTB 路径，当前 Armbian 镜像同时提供该兼容副本和 `Remix mini` 新路径；CI 对两条路径都做硬校验。

针对带网线冷启动的 EMAC 软复位超时，根因是旧 `AC200_PHY` 与新 `XPOWERS_ACX00_PHY` 竞争同一个 PHY ID，而不是 RXC 等待不足。旧驱动不控制 AC200 package 的 EPHY 电源和 RMII 寄存器；一旦它先绑定，MAC reset 就稳定超时。只在 rootfs 写 `blacklist ac200_phy` 不够，因为 initramfs 可以先加载两个模块并完成绑定。生产修复是从内核配置层关闭 `CONFIG_AC200_PHY`，让旧 `.ko` 根本不进入 deb、rootfs 和 initramfs；CI 对三层都做硬校验。运行时 A/B 已证明：强制旧驱动立即复现 100 ms timeout，切回新驱动立即恢复 100 Mb/s Full。

## 构建与验证

```sh
# Linux/macOS；DTC_HOST 可选，用于远程 dtc 编译
DTC_HOST=user@host bash armbian/tools/preflight.sh

# CI 产物离线检查（默认只读使用 SSH 别名 wf7000a，可覆盖 HOST）
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

GitHub Actions 构建 `trixie / current / 6.18.64 / minimal`，硬校验内核符号、模块和 DTB 节点；发布前还会从最终 `.img` 提取真实 rootfs，校验两条 `/boot` DTB 路径逐字节一致、AC200/PWM-clock 节点、模块、内核配置、initramfs 中不含旧 `ac200-phy.ko` 以及 SSH 自启，全部通过后才发布 `armbian-latest` Release。

## 安全边界

Android Root 发布件是 RemixTV v1.8 的原样镜像，保留 Jide 的 `burn_key=1`；不要改成 `burn_key=0`，否则 FEL 阶段无法刷入。UMS/Armbian 阶段只使用带哈希的精确 TOC0 文件，不修改 `sys_config.fex`、不重签启动链。刷写脚本默认要求显式盘号、容量、镜像/引导件 SHA256 和二次确认；跳过备份必须单独确认。

## 社区致谢

- [ayufan-pine64/boot-tools](https://github.com/ayufan-pine64/boot-tools)
- [r4nd3l/revived_remix_mini_pc](https://github.com/r4nd3l/revived_remix_mini_pc)
- [Armbian build](https://github.com/armbian/build) 与 [Armbian os](https://github.com/armbian/os)
- Linux mainline sunxi/U-Boot/TF-A 社区，以及 AC200 MFD/PHY 驱动的上游作者
