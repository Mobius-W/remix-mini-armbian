<div align="center">

# Remix mini Armbian

**No-SD-card Armbian installation for the Jide Remix mini RM1G (Allwinner H64)**

[简体中文](README.md)

[![CI](https://img.shields.io/github/actions/workflow/status/Mobius-W/remix-mini-armbian/build-armbian.yml?branch=production-main&style=flat-square)](https://github.com/Mobius-W/remix-mini-armbian/actions/workflows/build-armbian.yml)
![Device](https://img.shields.io/badge/Device-Allwinner%20H64-0A84FF?style=flat-square)
![Kernel](https://img.shields.io/badge/Kernel-6.18.64-5E5CE6?style=flat-square)
![Release](https://img.shields.io/badge/Release-trixie-30363D?style=flat-square)
![Host](https://img.shields.io/badge/Host-macOS%20%2B%20Linux%20%2B%20Windows-30363D?style=flat-square)
![Ethernet](https://img.shields.io/badge/Ethernet-AC200%20100%20Mb%2Fs-2EA043?style=flat-square)
![Audio](https://img.shields.io/badge/Audio-3.5mm%20%2B%20HDMI-2EA043?style=flat-square)
![Decode](https://img.shields.io/badge/H.264-cedrus%20hardware-2EA043?style=flat-square)

[Quick start](#quick-start) · [Hardware and status](#hardware-and-status) · [Images and builds](#images-and-builds) · [Ethernet driver](#ethernet-driver) · [Capacity variants](#capacity-variants) · [Safety](#safety) · [Credits](#credits)

</div>

---

This repository provides board patches, host flashing scripts, and Armbian images verified by CI. The installation path is Android 5.1 Root → UMS → full-image Armbian write, with no SD card required.

> [!NOTE]
> The project is **closed as of 2026-12-08**. `armbian-latest` (run `47839955377`) is the official baseline.
> Kodi hardware decode (shim / rebuilt Kodi) and the eth0/DLNA setup are post-flash configuration, not part of the firmware build. See [`armbian/docs/结项-2026-12-08.md`](armbian/docs/结项-2026-12-08.md).

**Start with [`armbian/docs/新刷机者成功路径.md`](armbian/docs/新刷机者成功路径.md)** (Chinese): the four flashing steps, the working audio + Kodi hardware-decode configuration, the pitfall list, and acceptance commands. Background on how the audio and decode fixes were derived is in [`armbian/docs/适配过程-音频与硬解.md`](armbian/docs/适配过程-音频与硬解.md). Full index: [`armbian/docs/README.md`](armbian/docs/README.md).

[Download latest Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest) · [Flashing guide](armbian/docs/引导说明.en.md) · [Packaging notes](armbian/README.en.md)

> [!WARNING]
> Flashing replaces the existing system. Back up important data first. Use only SHA256-pinned TOC0 files and keep Jide's `burn_key=1` in the Android Root image unchanged.

## Quick start

1. [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root): flash on Windows with PhoenixUSBPro, or skip if complete root is already available.
2. [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot): write the UMS bootloader from Android root, then cold boot to `UMS disk 0`.
3. Download this repository's image and `SHA256SUMS`, plus `uboot-toc0-dtb.bin` from the UMS Release.
4. Follow the [flashing guide](armbian/docs/引导说明.en.md) for the matching macOS, Linux, or Windows host script.
5. After cold boot, complete Armbian first-login setup on the local console, create a root password and regular user, then confirm `eth0` is 100 Mb/s Full with an IP address and default route.
6. Finish audio and decode per [`新刷机者成功路径.md`](armbian/docs/新刷机者成功路径.md) §3–§5 (BL31 `DMA_SEC` fix, switch the DTB to `sun9i-hdmi-audio`, install the v4l2request shim). Skip these and the image still boots, but HDMI stays silent and Kodi falls back to software decode.

> Writing the UMS bootloader works from **both Android root and Armbian root** (`sector16`): the former writes the UMS bootloader to `/dev/block/mmcblk0`, the latter writes the TOC0-DTB to `/dev/mmcblk2`. See the [U-Boot / UMS repository](https://github.com/Mobius-W/remix-mini-ums-uboot).

## Hardware and status

| Component | Hardware | Driver | Status |
| --- | --- | --- | --- |
| SoC | Allwinner H64 / A64 (`sun50iw1p1`), 4× Cortex-A53 | mainline 6.18.64 + Armbian sunxi patches | Working on the tested 2+16G unit |
| GPU | ARM Mali-400 MP2 | `lima` (GBM) | 1080p60 Kodi UI |
| Video decode | Allwinner VE (H.264/H.265/MPEG2) | `cedrus` + V4L2 request API | H.264 hardware decode in Kodi; IPTV 1080i CPU 331–373% → 24–35% |
| RAM / eMMC | 1 or 2 GB LPDDR3; 8 or 16 GB eMMC | `sun6i-mmc` | 2+16G tested; 1+8G not tested |
| Wired Ethernet | X-Powers AC200, 10/100 Mbps, RMII | `ac200.ko` (MFD) + `xpowers-acx00.ko` (PHY) | 100 Mb/s Full; legacy `ac200-phy.ko` disabled |
| Wi-Fi / Bluetooth | Realtek RTL8723BS (SDIO) | `r8723bs.ko` | Wi-Fi connected; Bluetooth controller and firmware OK |
| Analog audio | SoC internal codec (3.5 mm) | `sun8i-codec` + `sun4i-i2s` | `rc=0`, requires the BL31 `DMA_SEC` fix |
| HDMI audio | Allwinner HDMI audio (i2s2) | `sun9i-hdmi-audio` (builtin) | `rc=0`; the board DTS ships `sound_hdmi=okay` / `hdmi-sound=disabled`, works right after flashing |
| Display | DesignWare HDMI TX | `dw-hdmi` | 1080p60; 4K limited to 30 Hz, some TVs show artifacts |
| DMA | Allwinner DMA (8 channels) | `sun6i-dma` | Needs `DMA_SEC=0xff` from BL31, otherwise `-EIO` |
| Power | X-Powers AXP803 | `axp20x` | OK |
| Other | IR, RTC, USB Host/OTG, microSD | drivers present | remote, peripherals and microSD not tested |
| Wake-on-LAN | — | — | Not supported by hardware |

> The BL31 `DMA_SEC` fix ships with the UMS bootloader FIT, not with the CI image. See [`armbian/firmware/tf-a/README.md`](armbian/firmware/tf-a/README.md).

## Images and builds

CI keeps **two build profiles**. Both share the same board DTS, AC200 backports, image finalisation scripts and hard assertions; only the kernel symbol range differs:

| Profile | Board config | Kernel scope | Release tag | Use |
| --- | --- | --- | --- | --- |
| `full` | `remix-mini` | full Armbian `sunxi64-current` config | `armbian-latest` | fallback / maximum compatibility |
| `minimal` | `remix-mini-minimal` | drops camera sensors, external DRM panels, sensors/RTC/touchscreen, unused filesystems and network offloads (list: `armbian/userpatches/config/remix-mini-minimal.disable`) | `armbian-minimal-latest` | **recommended for flashing** |

`minimal` measured 17.5% fewer `CC` and 27.8% fewer `LD` than `full`; every decode/audio/network symbol is kept and asserted. Trigger: Actions → `Build Armbian image` → choose `profile`. Artifacts and Releases are kept separate per profile.

Current baseline (2026-12-07): `minimal` / `trixie` / `current` / `6.18.64`,
[run 47803176645](https://github.com/Mobius-W/remix-mini-armbian/actions/runs/47803176645) succeeded,
Release [`armbian-minimal-latest`](https://github.com/Mobius-W/remix-mini-armbian/releases/tag/armbian-minimal-latest),
`.img.zst` 722,541,852 B, decompressed `.img` SHA256 `07329d11…50ab`.
The previous verified `full` image is [run 47509821078](https://github.com/Mobius-W/remix-mini-armbian/actions/runs/47509821078) / `armbian-latest`.

Before publishing, CI asserts kernel symbols, the actual `ac200.ko` / `xpowers-acx00.ko` / `r8723bs.ko` outputs, absence of legacy `ac200-phy.ko`, DTB nodes (AC200/EMAC/PWM/CMA/HDMI audio), `reserved-memory` cells matching the root node (otherwise the kernel drops the node and CMA falls back to 64 MiB), DTB path consistency inside the final rootfs, initramfs contents and SSH enablement. Any failure aborts the release.

<details>
<summary><b>Local preflight and independent image check</b></summary>

```sh
DTC_HOST=user@host bash armbian/tools/preflight.sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

See [Armbian packaging notes](armbian/README.en.md) for layout and acceptance details, and
[`armbian/docs/CI-编译与两条路径.md`](armbian/docs/CI-编译与两条路径.md) for the profiles and ccache.

</details>

## Ethernet driver

> [!IMPORTANT]
> The production configuration disables the competing legacy `CONFIG_AC200_PHY` driver and enables `CONFIG_XPOWERS_ACX00_PHY`. A newly built kernel/image containing this configuration is required; runtime driver rebinding is not persistent. CI confirms that legacy `ac200-phy.ko` is absent from the kernel deb, rootfs and initramfs.

Use only a Release that passes these checks. Wired cold-boot regression of that image still requires physical confirmation; U-Boot does not need rebuilding for the driver-competition fix.

## Capacity variants

- **2 GB + 16 GB:** tested end to end; current Release baseline.
- **1 GB + 8 GB:** same SoC, DTS, boot chain and driver set; expected to be compatible but not hardware-tested. The image enables Armbian's first-boot resize service, which attempts to expand the root partition and ext4 filesystem; the result on an 8 GB unit still requires physical confirmation.

## Safety

Keep the Android Root image and Jide `burn_key=1` unchanged. Use only SHA256-pinned TOC0 files; do not rebuild the signed chain, burn `rotpk.bin` or eFuse, or write eMMC hardware `boot0`/`boot1`/`boot2`.

## Credits

[ayufan-pine64/boot-tools](https://github.com/ayufan-pine64/boot-tools), [r4nd3l/revived_remix_mini_pc](https://github.com/r4nd3l/revived_remix_mini_pc), [Armbian build](https://github.com/armbian/build), [Armbian os](https://github.com/armbian/os), and the Linux sunxi, U-Boot, TF-A and AC200 driver communities.

## Support the author

This README was completed by the author's AI assistant. If this project helped you, you are welcome to support the author with the QR code below.

![WeChat Pay QR code](assets/wechat-pay.png)
