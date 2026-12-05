<div align="center">

# Armbian 打包层

**为官方 Armbian 提供 Remix mini 板级补丁**

[English](README.en.md)

![Upstream](https://img.shields.io/badge/Upstream-armbian%2Fbuild-2EA043?style=flat-square)
![Kernel](https://img.shields.io/badge/Kernel-6.18.64-5E5CE6?style=flat-square)
![Family](https://img.shields.io/badge/Family-sunxi64-0A84FF?style=flat-square)
![DTS](https://img.shields.io/badge/DTS-dt__64-30363D?style=flat-square)

[目录结构](#目录结构) · [板级要求](#板级要求) · [本地预检](#本地预检) · [CI 验收](#ci-验收) · [硬件边界](#硬件边界) · [致谢](#致谢)

</div>

---

本目录通过 userpatches 为官方 `armbian/build` 增加 Remix mini 板配置、DTS 与 AC200 驱动 backport，不 fork 构建框架。

[安装入口](../README.md) · [刷写说明](docs/引导说明.md) · [最新 Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest)

> [!WARNING]
> sunxi-6.18 的补丁规则只从 `dt_64/` 复制裸 DTS。放到 `dt/` 会静默使用主线同名 DTS，导致 AC200 节点缺失。

## 目录结构

<details>
<summary><b>展开目录</b></summary>

```text
armbian/
├── userpatches/
│   ├── config/boards/remix-mini.csc
│   └── kernel/archive/sunxi-6.18/
│       ├── 0001-mfd-add-ac200.patch
│       ├── 0002-net-phy-add-xpowers-acx00.patch
│       └── dt_64/sun50i-h64-remix-mini.dts
└── tools/
    ├── gen_ac200_patches.py
    ├── preflight.sh
    ├── verify_image_boot.sh
    └── verify_armbian_ci.sh
```

</details>

## 板级要求

AC200 的 24 MHz 参考时钟来自 R_PWM channel 0 / PL10，通过 `pwm-clock` 提供，周期为 42 ns。设备树启用 `pwm@1f03800`，并由 AC200 消费该时钟。

| 配置 | 要求 |
| --- | --- |
| PWM | `CONFIG_PWM=y`、`CONFIG_COMMON_CLK_PWM=y`、`CONFIG_PWM_SUN4I=y` |
| AC200 | `CONFIG_MFD_AC200=m`、`CONFIG_XPOWERS_ACX00_PHY=m` |
| 旧驱动 | 关闭 `CONFIG_AC200_PHY` |

为兼容已验证 Release 引导件的旧路径，镜像必须在以下两条路径提供逐字节一致的 DTB：

```text
/boot/dtb/allwinner/sun50i-h64-remix-mini.dtb
/boot/dtb/allwinner/sun50i-h64-remix-mini-pc.dtb
```

## 本地预检

```sh
bash armbian/tools/preflight.sh
DTC_HOST=user@host bash armbian/tools/preflight.sh   # 可选远程 dtc
```

检查按顺序应用 backport，校验 6.18 API、PWM-clock 约束与 DTB 编译，只写临时文件。

## CI 验收

基线：`trixie / current / tag:v6.18.64 / minimal`。

CI 校验内核配置、必需模块、DTB 节点与路径、旧 `ac200-phy.ko` 不存在，以及 SSH 自启。发布前还会从最终镜像提取真实 rootfs，检查 initramfs 不含旧模块且包含新 `xpowers-acx00.ko`。全部通过后才发布 `armbian-latest`。

<details>
<summary><b>独立只读镜像复核</b></summary>

```sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

</details>

## 硬件边界

已测基线为 2 GB 内存 + 16 GB eMMC。1+8G 使用相同 SoC、DTS、引导链和驱动，但无实机验证。

## 板载能力（2026-12-05 实测）

| 能力 | 状态 |
| --- | --- |
| 硬件解码（cedrus） | ✅ GStreamer `v4l2slh264dec`/`v4l2slh265dec`，720p H.264 10s ≈ 0.8 s（Kodi 同时在前台） |
| Kodi 21.2（GBM） | ✅ 需 320 MiB CMA + `HOME` 环境变量，`kodi.service` 见文档 |
| HDMI 声卡 | ✅ 注册成功（`card 1: sun50ia64hdmi`，`simple-audio-card`）；❌ 播放仍 EIO |
| 以太网 | ✅ AC200 100 Mb/s Full |

细节与复现命令见 [docs/机顶盒能力-硬解与音频.md](docs/机顶盒能力-硬解与音频.md)。

## 致谢

[Armbian build](https://github.com/armbian/build)、[Armbian os](https://github.com/armbian/os)、Linux sunxi / U-Boot / TF-A 社区，以及上游 AC200 MFD/PHY 作者。

## 支持作者

本 README 内容均由作者的 AI 助手完成。如果这个项目帮到了你，欢迎通过下方二维码支持作者。

![微信收款码](../assets/wechat-pay.png)
