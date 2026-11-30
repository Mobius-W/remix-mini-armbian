<div align="center">

# Remix mini Armbian

**Jide Remix mini RM1G（Allwinner H64）的无 SD 卡 Armbian 安装方案**

[English](README.en.md)

[![CI](https://img.shields.io/github/actions/workflow/status/Mobius-W/remix-mini-armbian/build-armbian.yml?branch=production-main&style=flat-square)](https://github.com/Mobius-W/remix-mini-armbian/actions/workflows/build-armbian.yml)
![Device](https://img.shields.io/badge/Device-Allwinner%20H64-0A84FF?style=flat-square)
![Kernel](https://img.shields.io/badge/Kernel-6.18.64-5E5CE6?style=flat-square)
![Release](https://img.shields.io/badge/Release-trixie-30363D?style=flat-square)
![Host](https://img.shields.io/badge/Host-macOS%20%2B%20Linux%20%2B%20Windows-30363D?style=flat-square)
![Ethernet](https://img.shields.io/badge/Ethernet-AC200%20100%20Mb%2Fs-2EA043?style=flat-square)

[快速开始](#快速开始) · [硬件与状态](#硬件与状态) · [以太网驱动](#以太网驱动) · [容量版本](#容量版本) · [构建校验](#构建校验) · [安全边界](#安全边界) · [致谢](#致谢)

</div>

---

本仓库提供板级补丁、主机刷写脚本和经过 CI 校验的 Armbian 镜像。安装路径为 Android 5.1 Root → UMS → 整盘写入 Armbian，无需 SD 卡。

[下载最新 Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest) · [详细刷写说明](armbian/docs/引导说明.md) · [打包说明](armbian/README.md)

> [!WARNING]
> 刷写会替换现有系统，请先备份重要数据。只使用带 SHA256 校验的 TOC0 文件，并保持 Android Root 镜像中的 Jide `burn_key=1` 不变。

## 快速开始

1. [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root)：在 Windows 用 PhoenixUSBPro 刷入；已有完整 Root 可跳过。
2. [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot)：从 Android Root 写入 UMS 引导件，冷启挂载 `UMS disk 0`。
3. 下载本仓库镜像与 `SHA256SUMS`，以及 UMS Release 的 `uboot-toc0-dtb.bin`。
4. 按[刷写说明](armbian/docs/引导说明.md)使用对应的 macOS、Linux 或 Windows 主机脚本。
5. 冷启后通过本地控制台完成 Armbian 首次登录设置，创建 Root 密码与普通用户，再确认 `eth0` 为 100 Mb/s Full、取得 IP 与默认路由。

## 硬件与状态

| 部件 | 硬件 | 状态 |
| --- | --- | --- |
| SoC / GPU | Allwinner H64 (`sun50iw1`)，Mali-400 MP2 | 2+16G 实机正常 |
| RAM / eMMC | 1 或 2 GB LPDDR3；8 或 16 GB eMMC | 2+16G 已测；1+8G 未测 |
| 有线网卡 | X-Powers AC200，10/100 Mbps，RMII，PHY 1 | 百兆与流量已验证；新镜像冷启动待验 |
| Wi-Fi / 蓝牙 | Realtek RTL8723BS | Wi-Fi 已联网；蓝牙控制器与固件初始化正常 |
| 显示 / 音频 | HDMI、sun50i-a64-audio | 驱动已注册；显示与音频输出未实测 |
| 其他 | IR、RTC、USB Host/OTG、microSD | 驱动存在；遥控器、USB 外设与 microSD 未实测 |

## 以太网驱动

> [!IMPORTANT]
> 生产配置关闭竞争的旧 `CONFIG_AC200_PHY`，启用 `CONFIG_XPOWERS_ACX00_PHY`。必须刷入包含该配置的新内核/镜像；运行时重新绑定驱动不能持久生效。CI 会确认旧 `ac200-phy.ko` 不在内核 deb、rootfs 和 initramfs 中。

只使用通过上述校验的 Release。该镜像的网线冷启动回归仍需实机确认；U-Boot 不需要为驱动竞争修复重新编译。

## 容量版本

- **2 GB + 16 GB：** 已完整实测，当前发布基线。
- **1 GB + 8 GB：** 同 SoC、DTS、引导链和驱动集，工程判定兼容，但无实机验证。镜像已启用 Armbian 首次启动扩容服务，会尝试扩展 Root 分区与 ext4 文件系统；8 GB 机型上的实际结果仍需实机确认。

## 构建校验

基线为 `trixie / current / 6.18.64 / minimal`。最终镜像通过 rootfs、DTB、模块、内核配置、initramfs 与 SSH 校验后才发布 `armbian-latest`。

2026-11-30 基线：[CI 46369988346](https://github.com/Mobius-W/remix-mini-armbian/actions/runs/46369988346) 成功，[Release 镜像](https://github.com/Mobius-W/remix-mini-armbian/releases/tag/armbian-latest) 的 SHA256 为 `bf30896cd26b1ab2e876f5a118d5dc1a7f341ed0cd983c968c860420f3bb0643`。下载件已独立复核整镜像哈希、ext4 完整性、双 DTB 一致性、rootfs/initramfs 驱动选择，以及首次扩容和 SSH 服务。

<details>
<summary><b>本地预检与独立镜像复核</b></summary>

```sh
DTC_HOST=user@host bash armbian/tools/preflight.sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

打包结构与验收项见 [Armbian 打包说明](armbian/README.md)。

</details>

## 安全边界

保持 Android Root 镜像与 Jide `burn_key=1` 不变。只使用带哈希校验的 TOC0 文件；不要重建签名链、烧写 `rotpk.bin` 或 eFuse，或写 eMMC 硬件 `boot0`/`boot1`/`boot2`。

## 致谢

[ayufan-pine64/boot-tools](https://github.com/ayufan-pine64/boot-tools)、[r4nd3l/revived_remix_mini_pc](https://github.com/r4nd3l/revived_remix_mini_pc)、[Armbian build](https://github.com/armbian/build)、[Armbian os](https://github.com/armbian/os)，以及 Linux sunxi、U-Boot、TF-A 与 AC200 驱动社区。

## 支持作者

本 README 内容均由作者的 AI 助手完成。如果这个项目帮到了你，欢迎通过下方二维码支持作者。

![微信收款码](assets/wechat-pay.png)
