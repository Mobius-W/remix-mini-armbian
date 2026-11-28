# Remix Mini (Jide RM1G, Allwinner H64) — Armbian 自建镜像

用官方 `armbian/build` + `armbian/os`，本仓库只提供 `userpatches`（板配置 / DTS / 驱动 backport），
经 GitHub Actions 云端打包。方法论对齐 `rk3399-mid-linux` 的成功路径。

## 目标

产出 Remix Mini 可用的**最新 Armbian（主线 6.18 LTS）**，以太网卡（X-Powers AC200 百兆 PHY）在
主线内核下可驱动，且 Wi-Fi（rtl8723bs）作为联网兜底 —— 至少其一可用，保证 SSH 可联网调试。

## 关键实现

- **板配置** `armbian/userpatches/config/boards/remix-mini-pc.csc`
  - family `sun50iw1`（H64 与 A64 同 die），`BOOT_FDT_FILE=allwinner/sun50i-h64-remix-mini-pc.dtb`
  - `custom_kernel_config__remix_ac200` hook 增量开 `CONFIG_MFD_AC200` + `CONFIG_XPOWERS_ACX00_PHY`
- **驱动 backport** `armbian/userpatches/kernel/archive/sunxi-6.18/00{01,02}-*.patch`
  - 主线 2026-09 新 AC200 MFD/PHY 驱动（6.18 未合入），由 `tools/gen_ac200_patches.py` 生成
  - 用初版 commit 源码避免 6.18 没有的 `devm_kzalloc_obj` API
- **DTS** `armbian/userpatches/kernel/archive/sunxi-6.18/dt/sun50i-h64-remix-mini-pc.dts`
  - 主线 Remix DTS + AC200@i2c0 0x34 + EMAC(RMII) + mdio/ethernet-phy-package
- **CI** `.github/workflows/build-armbian.yml`
  - Preflight: 按序 git apply 补丁到 6.18.64 + DTS 编译（用 .66 的 dtc 1.7.2 本地预检）
  - Verify: 硬校验内核 config 符号 + `.ko` + DTB 节点（以太网 + Wi-Fi 双保险）
  - 产物上传 artifact

## 刷入（关键：BROM 只认 TOC0）

Armbian 镜像自带标准 eGON U-Boot，直接刷 eMMC 会因 secure-boot fuse 卡在 TOC0。
必须走已验证的 UMS 路径，引导件来自 `Mobius-W/remix-mini-ums-uboot` 的 `toc0fix`
（`uboot-toc0-ext4write.bin`：TOC0 头 + 内嵌 Remix DTB + ext4load 引导 Armbian）。

详见 `armbian/docs/引导说明.md`。

## 本地预检

```sh
bash armbian/tools/preflight.sh    # 需 .66 (10.26.88.66) 在线提供 dtc
```
