# Remix mini Armbian

No-SD-card Armbian installation for the Jide Remix mini RM1G (Allwinner H64).
适用于 Jide Remix mini RM1G（全志 H64）的无 SD 卡 Armbian 安装方案。

- Download / 下载：[Latest Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest)
- Detailed flashing guide / 详细刷写说明：[引导说明](armbian/docs/引导说明.md)
- Build and verification / 构建与校验：[Armbian packaging notes](armbian/README.md)

## Installation path / 安装路径

1. [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root) — flash on Windows with PhoenixUSBPro, or skip if complete root is already available.
   [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root)：用 Windows PhoenixUSBPro 刷入；若已有完整 Root 可跳过。
2. [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot) — write the UMS bootloader from Android root, then cold-boot to `UMS disk 0`.
   [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot)：从 Android Root 写入 UMS 引导件，冷启后挂载 `UMS disk 0`。
3. Download this repository's image and `SHA256SUMS`, plus `uboot-toc0-dtb.bin` from the UMS Release.
   下载本仓库镜像与 `SHA256SUMS`，以及 UMS Release 的 `uboot-toc0-dtb.bin`。
4. Use the matching [macOS](tools/flash_armbian_macos.sh), [Linux](tools/flash_armbian_linux.sh), or [Windows](tools/flash_armbian_windows.ps1) host script.
   使用对应的 [macOS](tools/flash_armbian_macos.sh)、[Linux](tools/flash_armbian_linux.sh) 或 [Windows](tools/flash_armbian_windows.ps1) 主机脚本。
5. Cold-boot, log in with the image's initial root credentials, change the password, and verify `eth0`.
   冷启后用镜像初始 Root 凭据登录、修改密码，并检查 `eth0`。

## Hardware and verification / 硬件与验证状态

| Component / 部件 | Hardware / 硬件 | Status / 状态 |
|---|---|---|
| SoC / GPU | Allwinner H64 (`sun50iw1`), Mali-400 MP2 | Working on the 2+16G unit / 2+16G 实机正常 |
| RAM / eMMC | 1 or 2 GB LPDDR3; 8 or 16 GB eMMC | 2+16G tested; 1+8G not tested / 2+16G 已测，1+8G 未测 |
| Wired Ethernet | X-Powers AC200, 10/100 Mbps, RMII, PHY 1 | 100 Mb/s Full and traffic verified; new-image cold boot pending / 百兆与流量已验证，新镜像冷启动待验 |
| Wi-Fi / Bluetooth | Realtek RTL8723BS | Wi-Fi connected; Bluetooth controller/firmware initialized / Wi-Fi 已联网；蓝牙控制器与固件初始化正常 |
| Display / audio | HDMI, sun50i-a64-audio | Drivers registered; monitor and audio output not tested / 驱动已注册；显示与音频输出未实测 |
| Other / 其他 | IR, RTC, USB Host/OTG, microSD | Drivers present; IR remote, USB peripherals and microSD not tested / 驱动存在；遥控器、USB 外设与 microSD 未实测 |

### Ethernet driver requirement / 以太网驱动要求

The production configuration disables the competing legacy `CONFIG_AC200_PHY` driver and enables `CONFIG_XPOWERS_ACX00_PHY`. A newly built kernel/image containing this configuration is required; runtime driver rebinding is not persistent. CI checks that the old `ac200-phy.ko` is absent from the kernel deb, rootfs, and initramfs.
生产配置关闭竞争的旧 `CONFIG_AC200_PHY` 驱动并启用 `CONFIG_XPOWERS_ACX00_PHY`。必须刷入包含该配置的新内核/镜像；运行时重新绑定驱动不能持久生效。CI 会校验旧 `ac200-phy.ko` 不在内核 deb、rootfs 和 initramfs 中。

Use only a Release that passes these checks. Its wired cold-boot regression remains to be verified on the device.
只使用通过上述校验的 Release；该镜像的网线冷启动回归仍需实机确认。

## Capacity variants / 容量版本

- **2 GB + 16 GB:** tested end-to-end; current release baseline. / 已完整实测，当前发布基线。
- **1 GB + 8 GB:** same SoC, DTS, boot chain, and driver set; expected to be compatible but not hardware-tested. The image does not automatically expand its partition table, leaving unused space. / 同 SoC、DTS、引导链和驱动集，工程判定兼容，但无实机验证；镜像不会自动扩展分区表，8 GB 机型会保留未分配空间。

## Build checks / 构建校验

```sh
DTC_HOST=user@host bash armbian/tools/preflight.sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

GitHub Actions builds `trixie / current / 6.18.64 / minimal` and publishes `armbian-latest` only after the final image passes rootfs, DTB, module, kernel-config, initramfs, and SSH checks.
GitHub Actions 构建 `trixie / current / 6.18.64 / minimal`；最终镜像通过 rootfs、DTB、模块、内核配置、initramfs 和 SSH 校验后才发布 `armbian-latest`。

## Safety / 安全边界

Keep the Android Root image unchanged, including Jide's `burn_key=1`. Use only checksum-pinned TOC0 files; do not rebuild the signed chain, burn `rotpk.bin` or eFuse, or write eMMC hardware `boot0`/`boot1`/`boot2`.
保持 Android Root 镜像原样，包括 Jide 的 `burn_key=1`。只使用带哈希校验的 TOC0 文件；不要重建签名链、烧写 `rotpk.bin` 或 eFuse，或写 eMMC 硬件 `boot0`/`boot1`/`boot2`。

## Credits / 致谢

[ayufan-pine64/boot-tools](https://github.com/ayufan-pine64/boot-tools), [r4nd3l/revived_remix_mini_pc](https://github.com/r4nd3l/revived_remix_mini_pc), [Armbian build](https://github.com/armbian/build), [Armbian os](https://github.com/armbian/os), and the Linux sunxi, U-Boot, TF-A, and AC200 driver communities.
