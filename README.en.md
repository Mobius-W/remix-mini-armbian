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

[Quick start](#quick-start) · [Hardware and status](#hardware-and-status) · [Ethernet driver](#ethernet-driver) · [Capacity variants](#capacity-variants) · [Build checks](#build-checks) · [Safety](#safety) · [Credits](#credits)

</div>

---

This repository provides board patches, host flashing scripts, and Armbian images verified by CI. The installation path is Android 5.1 Root → UMS → full-image Armbian write, with no SD card required.

[Download latest Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest) · [Flashing guide](armbian/docs/引导说明.en.md) · [Packaging notes](armbian/README.en.md)

> [!WARNING]
> Flashing replaces the existing system. Back up important data first. Use only SHA256-pinned TOC0 files and keep Jide's `burn_key=1` in the Android Root image unchanged.

## Quick start

1. [Android 5.1 Root](https://github.com/Mobius-W/remix-mini-android51-root): flash on Windows with PhoenixUSBPro, or skip if complete root is already available.
2. [U-Boot / UMS](https://github.com/Mobius-W/remix-mini-ums-uboot): write the UMS bootloader from Android root, then cold boot to `UMS disk 0`.
3. Download this repository's image and `SHA256SUMS`, plus `uboot-toc0-dtb.bin` from the UMS Release.
4. Follow the [flashing guide](armbian/docs/引导说明.en.md) for the matching macOS, Linux, or Windows host script.
5. After cold boot, complete Armbian first-login setup on the local console, create a root password and regular user, then confirm `eth0` is 100 Mb/s Full with an IP address and default route.

## Hardware and status

| Component | Hardware | Status |
| --- | --- | --- |
| SoC / GPU | Allwinner H64 (`sun50iw1`), Mali-400 MP2 | Working on the tested 2+16G unit |
| RAM / eMMC | 1 or 2 GB LPDDR3; 8 or 16 GB eMMC | 2+16G tested; 1+8G not tested |
| Wired Ethernet | X-Powers AC200, 10/100 Mbps, RMII, PHY 1 | 100 Mb/s and traffic verified; new-image cold boot pending |
| Wi-Fi / Bluetooth | Realtek RTL8723BS | Wi-Fi connected; Bluetooth controller and firmware initialized |
| Display / audio | HDMI, sun50i-a64-audio | Drivers registered; monitor and audio output not tested |
| Other | IR, RTC, USB Host/OTG, microSD | Drivers present; remote, USB peripherals and microSD not tested |

## Ethernet driver

> [!IMPORTANT]
> The production configuration disables the competing legacy `CONFIG_AC200_PHY` driver and enables `CONFIG_XPOWERS_ACX00_PHY`. A newly built kernel/image containing this configuration is required; runtime driver rebinding is not persistent. CI confirms that legacy `ac200-phy.ko` is absent from the kernel deb, rootfs and initramfs.

Use only a Release that passes these checks. Wired cold-boot regression of that image still requires physical confirmation; U-Boot does not need rebuilding for the driver-competition fix.

## Capacity variants

- **2 GB + 16 GB:** tested end to end; current Release baseline.
- **1 GB + 8 GB:** same SoC, DTS, boot chain and driver set; expected to be compatible but not hardware-tested. The image enables Armbian's first-boot resize service, which attempts to expand the root partition and ext4 filesystem; the result on an 8 GB unit still requires physical confirmation.

## Build checks

The baseline is `trixie / current / 6.18.64 / minimal`. `armbian-latest` is published only after the final image passes rootfs, DTB, module, kernel-config, initramfs and SSH checks.

Baseline verified on 2026-11-30: [CI 46369988346](https://github.com/Mobius-W/remix-mini-armbian/actions/runs/46369988346) succeeded, and the [Release image](https://github.com/Mobius-W/remix-mini-armbian/releases/tag/armbian-latest) has SHA256 `bf30896cd26b1ab2e876f5a118d5dc1a7f341ed0cd983c968c860420f3bb0643`. The downloaded image was independently checked for its full-image hash, ext4 integrity, identical DTB copies, rootfs/initramfs driver selection, and enabled first-boot resize and SSH services.

<details>
<summary><b>Local preflight and independent image check</b></summary>

```sh
DTC_HOST=user@host bash armbian/tools/preflight.sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

See [Armbian packaging notes](armbian/README.en.md) for layout and acceptance details.

</details>

## Safety

Keep the Android Root image and Jide `burn_key=1` unchanged. Use only SHA256-pinned TOC0 files; do not rebuild the signed chain, burn `rotpk.bin` or eFuse, or write eMMC hardware `boot0`/`boot1`/`boot2`.

## Credits

[ayufan-pine64/boot-tools](https://github.com/ayufan-pine64/boot-tools), [r4nd3l/revived_remix_mini_pc](https://github.com/r4nd3l/revived_remix_mini_pc), [Armbian build](https://github.com/armbian/build), [Armbian os](https://github.com/armbian/os), and the Linux sunxi, U-Boot, TF-A and AC200 driver communities.

## Support the author

This README was completed by the author's AI assistant. If this project helped you, you are welcome to support the author with the QR code below.

![WeChat Pay QR code](assets/wechat-pay.png)
