# Armbian Packaging / Armbian 打包层

This directory supplies Remix mini board patches to official Armbian; it does not fork `armbian/build`.
本目录为官方 Armbian 提供 Remix mini 板级补丁，不 fork `armbian/build`。

- Installation entry / 安装入口：[Main README](../README.md)
- Host flashing guide / 主机刷写说明：[引导说明](docs/引导说明.md)
- Download / 下载：[Latest Release](https://github.com/Mobius-W/remix-mini-armbian/releases/latest)

## Layout / 目录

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

`dt_64` is required by the sunxi-6.18 patch rules. / `dt_64` 是 sunxi-6.18 补丁规则要求的目录名。

## Board requirements / 板级要求

AC200 receives its 24 MHz reference from R_PWM channel 0 / PL10 through `pwm-clock` (42 ns period). The device tree enables `pwm@1f03800` and uses the AC200 clock as a consumer.
AC200 的 24 MHz 参考时钟来自 R_PWM channel 0 / PL10，通过 `pwm-clock`（42 ns 周期）提供。设备树启用 `pwm@1f03800`，并由 AC200 消费该时钟。

Required kernel configuration / 必需内核配置：

- `CONFIG_PWM=y`, `CONFIG_COMMON_CLK_PWM=y`, `CONFIG_PWM_SUN4I=y`
- `CONFIG_MFD_AC200=m`, `CONFIG_XPOWERS_ACX00_PHY=m`
- `CONFIG_AC200_PHY` disabled

The image must contain byte-identical DTB files at both paths so the verified Release bootloader can load its required legacy path.
镜像必须在两条路径提供逐字节一致的 DTB，以满足已验证 Release 引导件对兼容路径的要求：

```text
/boot/dtb/allwinner/sun50i-h64-remix-mini.dtb
/boot/dtb/allwinner/sun50i-h64-remix-mini-pc.dtb
```

## Preflight / 本地预检

```sh
bash armbian/tools/preflight.sh
DTC_HOST=user@host bash armbian/tools/preflight.sh   # optional remote dtc
```

The check applies the backports in order, validates the 6.18 API, PWM-clock constraints, and DTB compilation. It writes only temporary files.
检查按顺序应用 backport，校验 6.18 API、PWM-clock 约束和 DTB 编译，只写临时文件。

## CI acceptance / CI 验收

Baseline / 基线：`trixie / current / tag:v6.18.64 / minimal`.

CI verifies the kernel configuration, required modules, DTB nodes and paths, absence of the legacy `ac200-phy.ko`, and SSH autostart. It extracts the rootfs from the final image and also checks that the old module is absent from the initramfs and the new `xpowers-acx00.ko` is present. Only a fully verified image is published as `armbian-latest`.
CI 校验内核配置、必需模块、DTB 节点与路径、旧 `ac200-phy.ko` 不存在，以及 SSH 自启；发布前还会从最终镜像提取真实 rootfs，检查 initramfs 不含旧模块且包含新 `xpowers-acx00.ko`。全部通过后才发布 `armbian-latest`。

Independent read-only image check / 独立只读镜像复核：

```sh
HOST=user@host IMG=/path/to/Armbian.img bash armbian/tools/verify_armbian_ci.sh
```

## Boundary / 边界

The tested hardware baseline is 2 GB RAM + 16 GB eMMC. The 1+8G variant uses the same SoC, DTS, boot chain, and drivers but is not hardware-tested.
已测硬件基线为 2 GB 内存 + 16 GB eMMC。1+8G 使用相同 SoC、DTS、引导链和驱动，但无实机验证。

## Credits / 致谢

[Armbian build](https://github.com/armbian/build), [Armbian os](https://github.com/armbian/os), the Linux sunxi/U-Boot/TF-A communities, and the upstream AC200 MFD/PHY authors.
