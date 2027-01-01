# Remix mini Armbian 自建打包工程（以太网 AC200 可驱动）

> 目标：用 **3399mid 的成功方法论**（官方 armbian/build + 自建 userpatches + GitHub Actions）
> 打包一份 Remix mini 可用的**最新 Armbian 固件**，让板载 X-Powers AC200 百兆网卡真正驱动起来。
>
> 状态（2026-12-08 **结项**）：以太网 AC200 100Mb/s Full、CMA 320 MiB、3.5 mm + HDMI 双音频、
> Kodi 21.2 内 H.264 硬解（IPTV 1080i CPU 331–373% → 24–35%）均已实机闭环。
> **新刷机者从 [`docs/新刷机者成功路径.md`](docs/新刷机者成功路径.md) 开始**；
> 文档总索引见 [`docs/README.md`](docs/README.md)。CI 有 full / minimal 两条编译路径，
> 见 [`docs/CI-编译与两条路径.md`](docs/CI-编译与两条路径.md)。
> **镜像状态**：release `armbian-latest`（run `47839955377`）为**正式基线**，逐文件核对与
> 结项边界见 [`docs/结项-2026-12-08.md`](docs/结项-2026-12-08.md)；基线 SHA256 见
> [`docs/新刷机者成功路径.md`](docs/新刷机者成功路径.md) §1.1。
> **想看音频与硬解是怎么修好的**：[`docs/适配过程-音频与硬解.md`](docs/适配过程-音频与硬解.md)
> ——按"现象 → 根因 → 修复 → 验收"写，不记弯路。

### 硬件 → 驱动状态速览（逐器件，实机核对）

| 器件 | 型号 / 绑定 | 本镜像驱动 | 状态 | 要点 |
|---|---|---|---|---|
| SoC | Allwinner **H64**（A64 换标）`sun50iw1p1`，4×A53 | mainline arm64 | ✅ | `jide,remix-mini` / `allwinner,sun50i-h64` |
| GPU | **Mali-400** | `lima`（`lima.ko`） | ✅ | Kodi GBM 1080p60 |
| VPU | **sunxi-cedrus**（`/dev/video0`、`/dev/media0`） | `sunxi-cedrus`（内建） | ✅ | H.264 硬解；HEVC/VP9 部分支持，不支持自动回软解 |
| 以太网 | **X-Powers AC200** @ I2C0 `0x10` + 内建 EPHY | `ac200.ko` + `xpowers-acx00.ko`（backport） | ✅ | 100 Mb/s Full；旧 `ac200-phy.ko` 必须禁用 |
| 以太网时钟 | AC200 无 24 MHz 晶振，R_PWM ch0 / PL10 → `pwm-clock` | `pwm-sun4i` | ✅ | 不开这个门控就 EMAC reset timeout；RX inversion 已证伪 |
| Wi-Fi | **Realtek RTL8723BS** @ SDIO `mmc1` | `rtl8723bs.ko` | ✅ | `wlan0`，以太网故障时兜底 |
| PMIC | **X-Powers AXP803** @ RSB | `axp20x` / `axp803` | ✅ | vdd-cpux / vcc-dram / vcc-wifi |
| 音频（3.5 mm） | **sun8i-codec** @ `0x1c22e00` + 模拟块 `0x1f015c0`，I2S0 | `sun8i-codec` + simple-card（`sun50ia64audio`） | ✅ | `aplay -D hw:0,0` rc=0；ALSA 音量默认静音，需手动置 0 dB |
| 音频（HDMI） | **sun9i-hdmi-audio** + I2S2 @ `0x1c22800` | `sun9i-hdmi-audio`（Armbian patch，内建） | ✅ | `aplay -D plughw:1,0` rc=0；板级 DTS 已内建 `sound_hdmi=okay`，刷完不用改 |
| DMA | **sun6i-dma** @ `0x1c02000`，8 通道，GIC SPI 82 | `sun6i-dma`（内建） | ✅ | 需 BL31 先开 `CCU+0x60` bit6 再写 `DMA_SEC=0xff` |
| HDMI 输出 | **dw-hdmi** | `dw-hdmi` + `lima` | ⚠️ | 1080p60 稳；4K 上限 30 Hz，部分电视花屏 |
| eMMC | 16 GB（2+16）@ `mmc2`，HS200/HS400 | `mmc-sunxi` | ✅ | BROM 从 sector16 读 TOC0；rootfs 在 `mmcblk2p1` |
| CMA | 320 MiB 预留 | `cma` | ✅ | Kodi GBM dumb buffer 必需 |
| WoL | — | — | ❌ | 硬件不支持 |

---

## 1. 为什么这样做（方法论来源）

rk3399-mid 在 GitHub 上成功打包过一次 Armbian，关键点：

| 成功要素 | 3399mid 做法 | 本工程沿用 |
|---|---|---|
| 不 fork armbian/build | 三方 checkout（build + os + 本仓库），拼 userpatches | ✅ 同构 |
| 板级 DTS 自己写 | `userpatches/.../dt/rk3399-mid.dts` | ✅ `dt_64/sun50i-h64-remix-mini.dts`（目录名必须是 dt_64） |
| 驱动自己适配 | 两个 kernel patch（es7243 / imx307） | ✅ 两个 AC200 backport patch |
| 增量开内核符号 | `custom_kernel_config__*` hook | ✅ `custom_kernel_config__remix_ac200` |
| 编译前预检 | 按顺序 `git apply` 所有 patch | ✅ workflow 的 Preflight step + 本地 `tools/preflight.sh` |
| 产物硬校验 | 校验 .config + .ko 是否真编出 | ✅ 校验 `MFD_AC200` / `XPOWERS_ACX00_PHY` + `ac200.ko` |

**这两点（自建 DTS + 自适配驱动）是前提**，不是可选项——Remix mini 的以太网在官方镜像里是 disabled 的，只有自己写 DTS + backport 驱动才能驱动。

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
| 时钟速率 24 或 27 MHz 由 binding 指定，驱动按 rate 选 EPHY 时钟 | 同上 `switch(clk_rate)` | 必须接到真实的 24 MHz 时钟源，而不是只写一个 `fixed-clock` 占位 |
| 板级用 `pwm-clock` 驱动 R_PWM ch0/PL10，约 24 MHz | `ac200_clk` + `&r_pwm` | 对应原厂 BSP `pwm_request(16)`；实机 PWM 为 `21/42 ns`，EMAC reset timeout 消失 |

新驱动已在 H616 板实测 100 Mbps full-duplex + 双向流量 + ping。2026-11-29 在 Remix Mini 实机确认：AC200 `0x0014=0003`、`0x0016=0001`、`0x6000=5814`，PHY 绑定为新驱动，`eth0` 正常注册且无 reset timeout；插线后的链路与 DHCP 另行验证。

### 2.3 内核版本选择

- **current 6.18 LTS**（本工程）：需要 backport 两个 patch，API 依赖（devm_clk_rate_exclusive_get / PHY_PACKAGE / REGCACHE_MAPLE）均已在 6.18.64 核对存在。
- 全志最新内核 = **7.3**（Armbian 有 `sunxi-7.3` patch 目录）；但 AC200 新驱动在 v7.3.3 **仍未合入**（主线的 7.4-rc1 才有），所以 7.3 同样要 backport，且 Armbian 无 7.4 分支 ⇒ 不用 7.3，风险收益不划算。
- 关键兼容点：主线后续 commit `4dd10fb` 把 `devm_kzalloc()` 改成 `devm_kzalloc_obj()`，**6.18 没有这套 API**。本工程用初版 commit `6cc2fbce` 的源码（用 `devm_kzalloc`），预检脚本会检查不出现 `_obj`。

---

## 3. 工程结构

```
armbian/
├── userpatches/
│   ├── config/boards/remix-mini.csc          # 板配置（sun50iw1 family + custom_kernel_config hook）
│   ├── kernel/archive/sunxi-6.18/
│   │   ├── 0001-mfd-add-ac200.patch             # MFD 驱动 backport（主线 1d53aa3f）
│   │   ├── 0002-net-phy-add-xpowers-acx00.patch # PHY 驱动 backport（主线 6cc2fbce）
│   │   └── dt_64/sun50i-h64-remix-mini.dts   # 主线 DTS + AC200/EMAC/PHY package 节点（dt_64 才会被复制）
│   └── u-boot/v2026.10/                         # TOC0 引导相关（见 docs）
├── firmware/tf-a/                               # BL31：DMA 门控 + DMA_SEC（正式修复）
│   ├── 0001-allwinner-ungate-dma-before-dma-sec.patch
│   ├── sunxi_security.c / sunxi_sip_svc.c / build_bl31.sh
│   └── README.md
├── kernel/                                      # （el3probe 已于 2027-01-01 移除：BL31 v2 在引导期写 DMA_SEC，不再需要内核侧兜底）
├── kodi/                                        # v4l2request shim + prime-watch 守护
├── iptv/                                        # bf_selected.m3u8 + 每日更新脚本
├── tools/
│   ├── gen_ac200_patches.py                     # 从主线 commit 重新生成两个 patch
│   └── preflight.sh                             # 本地预检（补丁 apply + DTS 编译）
└── docs/
    ├── README.md                                 # 文档总索引
    ├── 适配过程-音频与硬解.md                    # ★ 现象→根因→修复→验收（面向首次刷机与适配复盘）
    ├── 新刷机者成功路径.md                        # ★ 从零刷机 + 避坑 + 验收
    ├── 机顶盒能力-硬解与音频.md                  # 当前能力总表
    ├── 引导说明.md                                # TOC0/UMS 引导链与命令清单
    ├── CI-编译与两条路径.md                       # full/minimal + ccache
    ├── 结项报告-12-07-双音频通路修复.md
    ├── 结项报告-12-07-Kodi硬解落地-v4l2request.md
    ├── DMA_SEC-TF-A判定-20261207.md
    └── 2026-12-07-过热关机与HDMI音频复位-诊断记录.md
```

根目录 `.github/workflows/build-armbian.yml` = CI 打包流水线。

---

## 4. DTS 以太网节点结构（关键）

主线 Remix DTS 里 `i2c0` 已 okay 且注释 "Connects to the AC200 chip"。新增：

```dts
/ {
    ac200_clk: ac200-clk {
        compatible = "pwm-clock";
        #clock-cells = <0>;
        clock-frequency = <24000000>;
        pwms = <&r_pwm 0 42 0>;
    };
};

&r_pwm {
    status = "okay";
};

&i2c0 {
    ac200: ac200@10 {
        compatible = "x-powers,ac200";
        reg = <0x10>;
        clocks = <&ac200_clk>;
        clock-names = "rclk";
        #sound-dai-cells = <0>;
    };
};

&emac {
    pinctrl-0 = <&rmii_pins>;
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

AC200 的 CKI_24M 由 R_PWM ch0/PL10 提供，不是板载晶体。`x-powers,xmii-rx-clock-inverted` 已实机证伪，不再使用。

已用 `.66`（dtc 1.7.2）做 gcc -E 预处理 + dtc 编译，反编译确认节点齐全。

---

## 5. 使用方法

### 5.1 本地预检（打包前，不碰设备）

```bash
cd /Volumes/HDD/WorkBuddy/HomeDev/remixmini
bash armbian/tools/preflight.sh
```

检查三件事：补丁按序 apply 到 6.18.64 / 无 `_obj` API / DTS 编译含 AC200 节点。

### 5.2 CI 打包（full / minimal 两条路径）

CI 仓库 `Mobius-W/remix-mini-armbian`（`production-main`），
workflow `Build Armbian image (Remix mini, AC200 ethernet)` 支持 `workflow_dispatch`：

| profile | 板配置 | Release |
|---|---|---|
| `full`（默认） | `remix-mini.csc`，官方 sunxi64 全量配置 | `armbian-latest` |
| `minimal` | `remix-mini-minimal.csc`，关掉 663 个无关模块 | `armbian-minimal-latest` |

两条路径共用同一套 DTS/驱动 backport/硬校验，ccache 按 profile 分开持久化；
细节与触发方式见 `docs/CI-编译与两条路径.md`。本仓库 `remixtv-firmware` 的
Actions 只负责 Android/RemixTV 线，只固化 Armbian 成果代码与文档。

CI 会硬校验：`.config` 里 `CONFIG_MFD_AC200=m` / `CONFIG_XPOWERS_ACX00_PHY=m` /
`CONFIG_AC200_PHY` 关闭 / `CONFIG_PWM=y` / `CONFIG_COMMON_CLK_PWM=y` /
`CONFIG_PWM_SUN4I=y` / `CONFIG_STMMAC_ETH=y` / `CONFIG_VIDEO_SUNXI_CEDRUS=y` /
`CONFIG_DRM_LIMA=m` / `CONFIG_SND_*` / `CONFIG_CMA=y` / `CONFIG_MMC_SUNXI=y`，
且 `ac200.ko` / `xpowers-acx00.ko` / `*8723bs*.ko` 真的编出；旧 `ac200-phy.ko`
不得出现在内核 deb、rootfs 或 initramfs 中。任一不满足直接 fail。

### 5.3 重新生成补丁（内核版本升级时）

如果升级内核到 6.18.x 的新 patch 版本导致 hunk 失配：

```bash
python3 armbian/tools/gen_ac200_patches.py   # 从主线 commit 重新拉源码生成
bash armbian/tools/preflight.sh              # 确认能 apply
```

### 5.4 音频 / Kodi 硬解落地（2026-12-07，已在设备上验证）

| 目标 | 入口 |
|---|---|
| 刷带 DMA_SEC 修复的 BL31 | `firmware/tf-a/README.md`（`0001-...patch` + `build_bl31.sh` + 替换 FIT 的 `atf` 节点） |
| 验证 DMA_SEC（诊断，不常驻） | 历史：`kernel/el3probe/`（2027-01-01 已移除；BL31 v2 引导期写 `DMA_SEC=0xff`，LE/Armbian 双路径实机验证） |
| 3.5 mm / HDMI 出声的 ALSA + DTB 配置 | `docs/结项报告-12-07-双音频通路修复.md` §3.4 / §3.5 |
| Kodi 硬解 | `kodi/README.md`（v4l2request ffmpeg + shim + `kodi-prime-watch.service`） |
| IPTV 列表更新 | `iptv/README.md`（`/root/media/bf_selected.m3u8`，54 台） |

**关键判据**：`grep 1c02000 /proc/interrupts` 播放时必须增长；
`dmesg | grep -iE "EIO|BCLK|DMA"` 应为空；Kodi 日志出现 `CDVDVideoCodecDRMPRIME::Open`。
过热关机的诊断与 HDMI 音频设备被复位的处理见 `docs/2026-12-07-过热关机与HDMI音频复位-诊断记录.md`。

---

## 6. 风险与边界

1. **引导链**：BootROM 只认 TOC0（sector16）。CI 镜像自带 eGON SPL，必须按 `docs/引导说明.md` 走 5.1 root → UMS → 整盘 dd → TOC0-DTB 四步；不要从 FEL 直接拉 UMS（本板 warm reset 会回 BROM）。
2. **以太网**：生产配置必须 `CONFIG_AC200_PHY=n`，旧 `ac200-phy.ko` 不能进 deb/rootfs/initramfs，否则与新 PHY 驱动抢同一个 ID。`x-powers,xmii-rx-clock-inverted` 已证伪，不要加回。IP 由 DHCP 分配，历史 102/103/104 都出现过，别写死。
3. **内核升级**：`linux-dtb` 会用源码编出的本板 DTB 覆盖 `/boot/dtb/`（内容与本镜像一致，不用手工恢复）；TOC0 读的 `-pc` 兼容副本不会随包更新，DTS 改过就要重刷镜像。
4. **硬解依赖第三方 ffmpeg 降级**：7.1.3-v4l2request1 替代 trixie-security 的 7.1.6，会丢该版本安全修复；本机为内网播放盒，风险可接受。Kodi 升级后若 shim 失效，只退回软解，不会崩。
5. **散热**：硬解后 CPU 大降但温度只降 5–8 °C（82–88 °C，关机线 105 °C），瓶颈转向 GPU / 无风扇机身；长时间播 1080i 建议加散热。
6. **TF-A 热启动边界**：`bl31_warm_entrypoint()` 不重跑 `bl31_platform_setup()`；RMR 热启动若复位 DMA_SEC，需把 helper 挂到 warm entry（el3probe 兜底已于 2027-01-01 移除，不再保留）。
7. **与 Android 线隔离**：v1.8 是“假 8.1”，不能当 golden reference；8.1 bootloop 线已放弃，本工程不碰。
