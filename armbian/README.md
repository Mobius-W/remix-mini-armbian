# Armbian 打包层

本目录只包含 Remix mini 的 Armbian userpatches，不 fork `armbian/build`。CI 将官方 build、官方 os 和本目录组合后生成完整镜像。

## 内容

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

`dt_64` 是 Armbian sunxi-6.18 patching 规则要求的目录名，不能改成 `dt/`，否则自定义 DTS 不会进入内核树。

## AC200 修复

板载 AC200 的 CKI_24M 来自 R_PWM ch0 / PL10，不是板载晶体。设备树因此使用：

```dts
ac200_clk: ac200-clk {
    compatible = "pwm-clock";
    clock-frequency = <24000000>;
    pwms = <&r_pwm 0 42 0>;
};

&r_pwm { status = "okay"; };
```

AC200 通过 `clocks = <&ac200_clk>` 消费该时钟。内核配置内建 `PWM`、`COMMON_CLK_PWM`、`PWM_SUN4I`，模块启用 `MFD_AC200`、`XPOWERS_ACX00_PHY`，并关闭旧 `AC200_PHY`。旧驱动同样匹配 `0044:1400`，但不控制 AC200 package 的 EPHY 电源/RMII 寄存器；实机强制绑定旧驱动会稳定复现 `sun8i_dwmac_dma_reset()` 100 ms 超时。只在 rootfs blacklist 不够，因为 initramfs 可能先加载两个模块；必须让旧 `.ko` 不进入构建产物。`x-powers,xmii-rx-clock-inverted` 已在实机证伪，不再使用。

## 本地预检

```sh
# 默认检查补丁和约束
bash armbian/tools/preflight.sh

# 可选远程 dtc 编译
DTC_HOST=user@host bash armbian/tools/preflight.sh
```

预检按顺序应用两个 backport 补丁，检查 6.18 API 兼容性、PWM-clock 约束和 DTB 编译。它只写临时目录，不接触设备。

带网线冷启动失败的根因已闭环为旧 PHY 驱动竞争，而不是 RXC 等待不足。运行时 A/B：强制绑定旧 `Allwinner AC200 EPHY` 后，`eth0` 打开稳定返回 `Failed to reset the dma`；切回新 `X-Powers AC200/AC300 EPHY` 后立即恢复 100 Mb/s Full。生产配置因此关闭 `CONFIG_AC200_PHY`，并新增三层产物硬校验：内核 deb、rootfs、initramfs 都不得出现 `ac200-phy.ko`。此前的 500 ms RXC 候选补丁未获真机证据，已从生产补丁序列撤出。

## CI 与镜像验收

工作流固定构建 `BOARD=remix-mini`、`BRANCH=current`、`RELEASE=trixie`、`KERNELBRANCH=tag:v6.18.64`、minimal。构建后检查：

- `CONFIG_MFD_AC200=m`、`CONFIG_XPOWERS_ACX00_PHY=m`
- `CONFIG_PWM=y`、`CONFIG_COMMON_CLK_PWM=y`、`CONFIG_PWM_SUN4I=y`
- `CONFIG_AC200_PHY` 关闭，旧 `ac200-phy.ko` 不存在
- `ac200.ko`、`xpowers-acx00.ko`、`*8723bs*.ko`
- DTB 中 AC200、EPHY package、EMAC、PHY ID、`pwm-clock`、`pwm@1f80000`
- DTB 不含 RX inversion

CI 不只检查内核 deb：发布前会从最终 `.img` 提取真实 rootfs，由 `verify_image_boot.sh` 校验引导件依赖的新旧两条 `/boot/dtb/allwinner/` 路径、逐字节一致性、模块、内核配置、initramfs 中不含旧 `ac200-phy.ko` 且包含新 `xpowers-acx00.ko`，以及 SSH 自启。下载后可用 `verify_armbian_ci.sh` 在只读 Linux 辅助机上复核同一套检查。

## 边界

当前实机是 2+16G。1+8G 采用相同 SoC、DTS、U-Boot 和驱动，工程判定可通刷但无实机。BootROM 的精确安全熔丝状态没有安全世界直读证据，因此公开文档只要求使用已验证 TOC0、不重建签名链、不烧 key，不作未证实的熔丝断言。
