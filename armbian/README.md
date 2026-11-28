# Remix Mini Armbian 自建打包工程（以太网 AC200 可驱动）

> 目标：用 **3399mid 的成功方法论**（官方 armbian/build + 自建 userpatches + GitHub Actions）
> 打包一份 Remix Mini 可用的**最新 Armbian 固件**，让板载 X-Powers AC200 百兆网卡真正驱动起来。
>
> 状态（2026-11-28）：工程已建、**本地预检全 PASS**（补丁按序 apply + DTS 编译），尚未跑 CI 实编。

---

## 1. 为什么这样做（方法论来源）

rk3399-mid 在 GitHub 上成功打包过一次 Armbian，关键点：

| 成功要素 | 3399mid 做法 | 本工程沿用 |
|---|---|---|
| 不 fork armbian/build | 三方 checkout（build + os + 本仓库），拼 userpatches | ✅ 同构 |
| 板级 DTS 自己写 | `userpatches/.../dt/rk3399-mid.dts` | ✅ `dt_64/sun50i-h64-remix-mini-pc.dts`（目录名必须是 dt_64） |
| 驱动自己适配 | 两个 kernel patch（es7243 / imx307） | ✅ 两个 AC200 backport patch |
| 增量开内核符号 | `custom_kernel_config__*` hook | ✅ `custom_kernel_config__remix_ac200` |
| 编译前预检 | 按顺序 `git apply` 所有 patch | ✅ workflow 的 Preflight step + 本地 `tools/preflight.sh` |
| 产物硬校验 | 校验 .config + .ko 是否真编出 | ✅ 校验 `MFD_AC200` / `XPOWERS_ACX00_PHY` + `ac200.ko` |

**这两点（自建 DTS + 自适配驱动）是前提**，不是可选项——Remix Mini 的以太网在官方镜像里是 disabled 的，只有自己写 DTS + backport 驱动才能驱动。

---

## 2. 技术依据（以太网为什么这次能成）

### 2.1 旧的失败（2026-11-23，6.6.62 旧驱动）

旧驱动栈 `x-powers,ac200-sunxi` + `ac200-phy` 在实机上 probe 到 AC200，但：

```
ac200-sunxi 1-0034: error -ENOENT: Failed to get calibration nvmem cell
ac200-sunxi 1-0034: AC200_SYS_CONTROL 0 failed!      → -110
dwmac-sun8i 1c30000.ethernet: EMAC reset timeout     → -110
```

根因：旧驱动**先写寄存器、没先使能输入时钟**，且强依赖 SID calibration cell（Remix 没有）。

### 2.2 新驱动的三个修复（主线 2026-09/10，6.18 尚未合入）

| 修复 | 代码位置 | 对旧失败的对应 |
|---|---|---|
| probe 先 `devm_clk_get_enabled()` + 锁速率 + `msleep(40)` 再写寄存器 | `drivers/mfd/ac200.c: ac200_probe()` | 直接修 `-110`（时钟没起来就写 I2C） |
| 无 SID cell 时读 AC200 **内部 eFuse** 拿校准值 | `xpowers/ac200.c: ac200_ephy_ctl_create()` | 修 `-ENOENT` |
| 时钟速率 24 或 27 MHz 由 binding 指定，驱动按 rate 选 EPHY 时钟 | 同上 `switch(clk_rate)` | Remix 板载晶振 24 MHz 有明确支持 |

新驱动已在 H616 板实测 100 Mbps full-duplex + 双向流量 + ping（主线 commit 说明），未在 Remix Mini 验证——但三个卡点全部对症。

### 2.3 内核版本选择

- **current 6.18 LTS**（本工程）：需要 backport 两个 patch，API 依赖（devm_clk_rate_exclusive_get / PHY_PACKAGE / REGCACHE_MAPLE）均已在 6.18.64 核对存在。
- 全志最新内核 = **7.3**（Armbian 有 `sunxi-7.3` patch 目录）；但 AC200 新驱动在 v7.3.3 **仍未合入**（主线的 7.4-rc1 才有），所以 7.3 同样要 backport，且 Armbian 无 7.4 分支 ⇒ 不用 7.3，风险收益不划算。
- 关键兼容点：主线后续 commit `4dd10fb` 把 `devm_kzalloc()` 改成 `devm_kzalloc_obj()`，**6.18 没有这套 API**。本工程用初版 commit `6cc2fbce` 的源码（用 `devm_kzalloc`），预检脚本会检查不出现 `_obj`。

---

## 3. 工程结构

```
armbian/
├── userpatches/
│   ├── config/boards/remix-mini-pc.csc          # 板配置（sun50iw1 family + custom_kernel_config hook）
│   ├── kernel/archive/sunxi-6.18/
│   │   ├── 0001-mfd-add-ac200.patch             # MFD 驱动 backport（主线 1d53aa3f）
│   │   ├── 0002-net-phy-add-xpowers-acx00.patch # PHY 驱动 backport（主线 6cc2fbce）
│   │   └── dt_64/sun50i-h64-remix-mini-pc.dts   # 主线 DTS + AC200/EMAC/PHY package 节点（dt_64 才会被复制）
│   └── u-boot/v2026.10/                         # TOC0 引导相关（见 docs）
├── tools/
│   ├── gen_ac200_patches.py                     # 从主线 commit 重新生成两个 patch
│   └── preflight.sh                             # 本地预检（补丁 apply + DTS 编译）
└── docs/
```

根目录 `.github/workflows/build-armbian.yml` = CI 打包流水线。

---

## 4. DTS 以太网节点结构（关键）

主线 Remix DTS 里 `i2c0` 已 okay 且注释 "Connects to the AC200 chip"。新增：

```dts
&i2c0 {
    ac200: ac200@34 {
        compatible = "x-powers,ac200";
        reg = <0x34>;
        clocks = <&osc24M>;        /* 24 MHz 板载晶振 */
        #sound-dai-cells = <0>;
    };
};

&emac {
    pinctrl-0 = <&rgmii_pins>;
    phy-mode = "rmii";
    phy-handle = <&ac200_ephy>;
    status = "okay";
};

&mdio {
    ethernet-phy-package@1 {
        compatible = "x-powers,ac200-ephy-package";
        reg = <1>;
        #address-cells = <1>;      /* 关键：否则子 PHY reg 被当 2 格解析 */
        #size-cells = <0>;
        x-powers,ac200 = <&ac200>; /* 关键：PHY 驱动靠这个 phandle 找 MFD */
        vcc-supply = <&reg_dldo1>;
        ethernet-phy@1 {
            compatible = "ethernet-phy-id0044.1400";
            reg = <1>;
        };
    };
};
```

已用 `.66`（dtc 1.7.2）做 gcc -E 预处理 + dtc 编译，反编译确认节点齐全。

---

## 5. 使用方法

### 5.1 本地预检（打包前，不碰设备）

```bash
cd /Volumes/HDD/WorkBuddy/HomeDev/remixmini
bash armbian/tools/preflight.sh
```

检查三件事：补丁按序 apply 到 6.18.64 / 无 `_obj` API / DTS 编译含 AC200 节点。

### 5.2 CI 打包

在 GitHub 仓库手动触发 `Build Armbian image (Jide Remix Mini, AC200 ethernet)` workflow，
或 push 到 `armbian/**` 自动触发。产物在 Actions artifact：`armbian-remix-mini-<run>`。

CI 会硬校验：`.config` 里 `CONFIG_MFD_AC200=m` / `CONFIG_XPOWERS_ACX00_PHY=m` / `CONFIG_STMMAC_ETH=y`，
且 `ac200.ko` / `xpowers-acx00.ko` 真的编出——不满足直接 fail，不会产出"看起来成功但网卡没驱动"的镜像。

### 5.3 重新生成补丁（内核版本升级时）

如果升级内核到 6.18.x 的新 patch 版本导致 hunk 失配：

```bash
python3 armbian/tools/gen_ac200_patches.py   # 从主线 commit 重新拉源码生成
bash armbian/tools/preflight.sh              # 确认能 apply
```

---

## 6. 风险与边界（诚实说明）

1. **未在 Remix Mini 实机验证新驱动**：三个卡点对症，但新驱动只在 H616 验证过。板载晶振到底是 24 还是 27 MHz 需实机确认——DTS 现在用 `osc24M`（24 MHz），若 link 起不来，试把 AC200 节点 `clocks` 接到 27 MHz 源。
2. **引导链**：Remix 的 BootROM 只认 TOC0 包装的 SPL（8 KiB）。CI 产出的标准 Armbian 镜像用 eGON SPL，写 eMMC 时仍需用已验证的 UMS TOC0 路径（`tools/fel/uboot-ums-toc0.bin` + sector16）。镜像里的 rootfs/DTB/驱动可用，引导件按 `docs/引导说明.md` 处理。
3. **v1.8 是假 8.1**：不能作为 golden reference（已记入记忆），本工程与它无关。
4. **不碰 8.1 bootloop 线**：这是 Armbian 打包工程，与 Android 8.1 移植是两条独立线。
