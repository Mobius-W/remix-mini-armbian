<div align="center">

# Armbian Packaging

**Board patches for official Armbian on Remix mini**

[简体中文](README.md)

![Upstream](https://img.shields.io/badge/Upstream-armbian%2Fbuild-2EA043?style=flat-square)
![Kernel](https://img.shields.io/badge/Kernel-6.18.64-5E5CE6?style=flat-square)
![Family](https://img.shields.io/badge/Family-sunxi64-0A84FF?style=flat-square)
![DTS](https://img.shields.io/badge/DTS-dt__64-30363D?style=flat-square)

[Layout](#layout) · [Board requirements](#board-requirements) · [Local preflight](#local-preflight) · [CI acceptance](#ci-acceptance) · [Hardware boundary](#hardware-boundary) · [Credits](#credits)

</div>

---

This directory adds the Remix mini board configuration, DTS and AC200 driver backports to official `armbian/build` through userpatches. It does not fork the build framework.

[Installation entry](../README.md) · [Flashing guide](docs/引导说明.en.md) · [Latest Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest)

> **Status (2026-12-07):** AC200 100 Mb/s Full, 320 MiB CMA, 3.5 mm + HDMI audio, and H.264 hardware decode inside Kodi are all verified on hardware.
> Deep Chinese docs: [`docs/新刷机者成功路径.md`](docs/新刷机者成功路径.md) (start here),
> [`docs/适配过程-音频与硬解.md`](docs/适配过程-音频与硬解.md) (problem → root cause → fix → acceptance),
> [`docs/CI-编译与两条路径.md`](docs/CI-编译与两条路径.md) (`full` vs `minimal` profiles).
> CI is pinned to `armbian/build` and `armbian/os` at the 12-05 known-good commits: a newer upstream DTS
> patch does not apply on 6.18.64 and used to break the build before the kernel stage.

**Two build profiles.** `full` (`remix-mini`) keeps the whole Armbian `sunxi64-current` config and publishes
`armbian-latest`; `minimal` (`remix-mini-minimal`) disables camera sensors, external DRM panels,
unused sensors/RTC/touchscreen chips, unused filesystems and network offloads, and publishes
`armbian-minimal-latest`. Both share the same DTS, AC200 backports and hard assertions.
`minimal` measured 17.5% fewer `CC` and 27.8% fewer `LD`. Trigger with
Actions → `Build Armbian image` → `profile`.

> [!WARNING]
> The sunxi-6.18 patch rules copy bare DTS files only from `dt_64/`. Putting the file in `dt/` silently uses the same-named mainline DTS and leaves the AC200 node missing.

## Layout

<details>
<summary><b>Expand directory</b></summary>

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

## Board requirements

The AC200 24 MHz reference comes from R_PWM channel 0 / PL10 through `pwm-clock`, with a 42 ns period. The device tree enables `pwm@1f03800`, and AC200 consumes that clock.

| Configuration | Requirement |
| --- | --- |
| PWM | `CONFIG_PWM=y`, `CONFIG_COMMON_CLK_PWM=y`, `CONFIG_PWM_SUN4I=y` |
| AC200 | `CONFIG_MFD_AC200=m`, `CONFIG_XPOWERS_ACX00_PHY=m` |
| Legacy driver | Disable `CONFIG_AC200_PHY` |

For compatibility with the verified Release bootloader's legacy path, the image must contain byte-identical DTBs at both paths:

```text
/boot/dtb/allwinner/sun50i-h64-remix-mini.dtb
/boot/dtb/allwinner/sun50i-h64-remix-mini-pc.dtb
```

## Local preflight

```sh
bash armbian/tools/preflight.sh
DTC_HOST=user@host bash armbian/tools/preflight.sh   # optional remote dtc
```

The check applies the backports in order, validates the 6.18 API, PWM-clock constraints and DTB compilation, and writes only temporary files.

## CI acceptance

Baseline: `trixie / current / tag:v6.18.64 / minimal`.

CI verifies the kernel configuration, required modules, DTB nodes and paths, absence of legacy `ac200-phy.ko`, and SSH autostart. Before publication it extracts the real rootfs from the final image and checks that the initramfs excludes the legacy module and includes `xpowers-acx00.ko`. Only a fully verified image is published as `armbian-latest`.

<details>
<summary><b>Independent read-only image check</b></summary>

```sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

</details>

## Hardware boundary

The tested baseline is 2 GB RAM + 16 GB eMMC. The 1+8G variant uses the same SoC, DTS, boot chain and drivers but has not been hardware-tested.

## Credits

[Armbian build](https://github.com/armbian/build), [Armbian os](https://github.com/armbian/os), the Linux sunxi / U-Boot / TF-A communities, and the upstream AC200 MFD/PHY authors.

## Support the author

This README was completed by the author's AI assistant. If this project helped you, you are welcome to support the author with the QR code below.

![WeChat Pay QR code](../assets/wechat-pay.png)
