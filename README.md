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
![Audio](https://img.shields.io/badge/Audio-3.5mm%20%2B%20HDMI-2EA043?style=flat-square)
![Decode](https://img.shields.io/badge/H.264-cedrus%20hardware-2EA043?style=flat-square)

[快速开始](#快速开始) · [硬件与状态](#硬件与状态) · [镜像与构建](#镜像与构建) · [以太网驱动](#以太网驱动) · [容量版本](#容量版本) · [安全边界](#安全边界) · [致谢](#致谢)

</div>

---

本仓库提供板级补丁、主机刷写脚本和经过 CI 校验的 Armbian 镜像。安装路径为 Android 5.1 Root → UMS → 整盘写入 Armbian，无需 SD 卡。

> [!NOTE]
> 项目已于 **2026-12-08 结项**。`armbian-latest`（run `47839955377`）为**正式基线**。
> Kodi 硬解（shim / 重编 Kodi）与 eth0/DLNA 是刷机后配置，不在固件编译阶段；
> 详见 [`armbian/docs/结项-2026-12-08.md`](armbian/docs/结项-2026-12-08.md)。

**首次刷机从 [`armbian/docs/新刷机者成功路径.md`](armbian/docs/新刷机者成功路径.md) 开始**：四步刷机、双音频与 Kodi 硬解的成功配置、避坑清单、验收命令。
想了解"为什么这么修"看 [`armbian/docs/适配过程-音频与硬解.md`](armbian/docs/适配过程-音频与硬解.md)。全部文档索引：[`armbian/docs/README.md`](armbian/docs/README.md)。

[下载最新 Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest) · [刷写说明](armbian/docs/引导说明.md) · [打包说明](armbian/README.md)

> [!WARNING]
> 刷写会替换现有系统，请先备份重要数据。只使用带 SHA256 校验的 TOC0 文件，并保持 Android Root 镜像中的 Jide `burn_key=1` 不变。

## 快速开始

1. [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root)：在 Windows 用 PhoenixUSBPro 刷入；已有完整 Root 可跳过。
2. [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot)：从 Android Root 写入 UMS 引导件，冷启挂载 `UMS disk 0`。
3. 下载本仓库镜像与 `SHA256SUMS`，以及 UMS Release 的 `uboot-toc0-dtb.bin`。
4. 按[刷写说明](armbian/docs/引导说明.md)使用对应的 macOS、Linux 或 Windows 主机脚本。
5. 冷启后通过本地控制台完成 Armbian 首次登录设置，创建 Root 密码与普通用户，再确认 `eth0` 为 100 Mb/s Full、取得 IP 与默认路由。
6. 出声与硬解按 [`新刷机者成功路径.md`](armbian/docs/新刷机者成功路径.md) §3–§5 收尾（BL31 补 `DMA_SEC`、DTB 切 `sun9i-hdmi-audio`、v4l2request shim）。不做这几步，镜像能开机，但 HDMI 无声、Kodi 走软解。

> 写 UMS 引导件的环节，**Android root 与 Armbian root 两种环境都实测可写** `sector16` 完成刷机（前者写 UMS 引导器到 `/dev/block/mmcblk0`，后者写 TOC0-DTB 到 `/dev/mmcblk2`），细节见 [U-Boot / UMS 仓库](https://github.com/Mobius-W/remix-mini-ums-uboot)。

## 硬件与状态

| 部件 | 硬件型号 | 驱动 | 状态 |
| --- | --- | --- | --- |
| SoC | Allwinner H64 / A64（`sun50iw1p1`），4×Cortex-A53 | 主线 6.18.64 + Armbian sunxi 补丁 | ✅ 2+16G 实机运行 |
| GPU | ARM Mali-400 MP2 | `lima`（GBM） | ✅ Kodi 1080p60 前台 |
| 视频解码 | 全志 VE（H.264/H.265/MPEG2） | `cedrus` + V4L2 request API | ✅ Kodi 内 H.264 硬解，IPTV 1080i CPU 331–373% → 24–35% |
| 内存 / 存储 | 1 或 2 GB LPDDR3；8 或 16 GB eMMC | `sun6i-mmc` | ✅ 2+16G 已测；1+8G 未测 |
| 有线网卡 | X-Powers AC200，10/100 Mbps，RMII | `ac200.ko`（MFD）+ `xpowers-acx00.ko`（PHY） | ✅ 100 Mb/s Full；旧 `ac200-phy.ko` 禁用 |
| Wi-Fi / 蓝牙 | Realtek RTL8723BS（SDIO） | `r8723bs.ko` | ✅ Wi-Fi 联网；蓝牙控制器与固件正常 |
| 模拟音频 | 全志内置 codec（3.5 mm） | `sun8i-codec` + `sun4i-i2s` | ✅ `rc=0`，需 BL31 补 `DMA_SEC` |
| HDMI 音频 | 全志 HDMI audio（i2s2） | `sun9i-hdmi-audio`（machine driver，内建） | ✅ `rc=0`；板级 DTS 已内建 `sound_hdmi=okay` / `hdmi-sound=disabled`，刷完即可用 |
| 显示 | DesignWare HDMI TX | `dw-hdmi` | ✅ 1080p60；⚠️ 4K 上限 30 Hz，部分电视花屏 |
| DMA | 全志 DMA（8 通道） | `sun6i-dma` | ✅ 需 BL31 写 `DMA_SEC=0xff`，否则 `-EIO` |
| 电源 | X-Powers AXP803 | `axp20x` | ✅ |
| 其他 | IR、RTC、USB Host/OTG、microSD | 对应驱动存在 | 驱动在；遥控器/外设/microSD 未实测 |
| 网络唤醒 | — | — | ❌ 硬件不支持 |

> “BL31 补 `DMA_SEC`”指刷 UMS 引导件时一并刷入打了补丁的 FIT（见 [`armbian/firmware/tf-a/README.md`](armbian/firmware/tf-a/README.md)），不是本仓库 CI 镜像的一部分。

## 以太网驱动

> [!IMPORTANT]
> 生产配置关闭竞争的旧 `CONFIG_AC200_PHY`，启用 `CONFIG_XPOWERS_ACX00_PHY`。必须刷入包含该配置的新内核/镜像；运行时重新绑定驱动不能持久生效。CI 会确认旧 `ac200-phy.ko` 不在内核 deb、rootfs 和 initramfs 中。

只使用通过上述校验的 Release。带网线冷启动的 100 ms DMA reset 超时由旧驱动抢占同一 PHY 引起，生产配置关闭旧驱动后已在实机验证 100 Mb/s Full、DHCP、默认路由与双向流量；U-Boot 不需要为驱动竞争修复重新编译。

## 容量版本

- **2 GB + 16 GB：** 已完整实测，当前发布基线。
- **1 GB + 8 GB：** 同 SoC、DTS、引导链和驱动集，工程判定兼容，但无实机验证。镜像已启用 Armbian 首次启动扩容服务，会尝试扩展 Root 分区与 ext4 文件系统；8 GB 机型上的实际结果仍需实机确认。

## 镜像与构建

CI 保留**两条编译路径**，共用同一套板级 DTS、AC200 驱动 backport、WoC 收尾脚本与产物硬校验，差别只在内核编译范围：

| 路径 | 板配置 | 内核范围 | Release 标签 | 用途 |
| --- | --- | --- | --- | --- |
| `full` | `remix-mini` | Armbian 完整 `sunxi64-current` 配置 | `armbian-latest` | 排查/兼容性兜底 |
| `minimal` | `remix-mini-minimal` | 关掉摄像头 sensor、外置 DRM panel、传感器/RTC/触摸、无关文件系统与网络卸载模块（裁剪清单见 `armbian/userpatches/config/remix-mini-minimal.disable`） | `armbian-minimal-latest` | **日常刷机推荐** |

`minimal` 实测比 `full` 少 17.5% 的 `CC`、27.8% 的 `LD`，硬解/音频/网络相关符号全部保留并由 CI 断言。触发方式：Actions → `Build Armbian image` → 选 `profile`；两条路径的 artifact 与 Release 分开存放。

当前基线（2026-12-07）：`minimal` / `trixie` / `current` / `6.18.64`，
[run 47803176645](https://github.com/Mobius-W/remix-mini-armbian/actions/runs/47803176645) 成功，
Release [`armbian-minimal-latest`](https://github.com/Mobius-W/remix-mini-armbian/releases/tag/armbian-minimal-latest)，
`.img.zst` 722,541,852 B，解压后 `.img` SHA256 `07329d11…50ab`。镜像下载与校验见
[`armbian/docs/新刷机者成功路径.md`](armbian/docs/新刷机者成功路径.md) §1.1。

`full` 路径的上一份已验产物为 [run 47509821078](https://github.com/Mobius-W/remix-mini-armbian/actions/runs/47509821078) / `armbian-latest`。

发布前硬校验：`.config` 符号、`ac200.ko` / `xpowers-acx00.ko` / `r8723bs.ko` 实际产出、
旧 `ac200-phy.ko` 必须缺席、DTB 节点（AC200/EMAC/PWM/CMA/HDMI 音频）、
`reserved-memory` 的 cells 必须与根节点一致（否则内核丢弃整块、CMA 退回 64 MiB）、
最终 rootfs 的双 DTB 路径一致性、initramfs 与 SSH 自启。任一项不满足直接 fail，不产出"看起来成功"的镜像。

<details>
<summary><b>本地预检与独立镜像复核</b></summary>

```sh
DTC_HOST=user@host bash armbian/tools/preflight.sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

打包结构与验收项见 [Armbian 打包说明](armbian/README.md)，两条路径与 ccache 细节见
[`armbian/docs/CI-编译与两条路径.md`](armbian/docs/CI-编译与两条路径.md)。

</details>

## 安全边界

保持 Android Root 镜像与 Jide `burn_key=1` 不变。只使用带哈希校验的 TOC0 文件；不要重建签名链、烧写 `rotpk.bin` 或 eFuse，或写 eMMC 硬件 `boot0`/`boot1`/`boot2`。

## 致谢

[ayufan-pine64/boot-tools](https://github.com/ayufan-pine64/boot-tools)、[r4nd3l/revived_remix_mini_pc](https://github.com/r4nd3l/revived_remix_mini_pc)、[Armbian build](https://github.com/armbian/build)、[Armbian os](https://github.com/armbian/os)，以及 Linux sunxi、U-Boot、TF-A 与 AC200 驱动社区。

## 支持作者

本 README 内容均由作者的 AI 助手完成。如果这个项目帮到了你，欢迎通过下方二维码支持作者。

![微信收款码](assets/wechat-pay.png)
