# TF-A / BL31：A64/H64 DMA_SEC 修复

对应结项报告：`../../docs/结项报告-12-07-双音频通路修复.md`  
判定记录：`../../docs/DMA_SEC-TF-A判定-20261207.md`

## 结论（先读这段）

**能，而且这就是正解。** 但不是“编译期把寄存器值烧进固件”，而是把补丁编进 BL31：
每次冷启动 BL31 在 EL3 的 `bl31_platform_setup() → sunxi_security_setup()` 里先打开
DMA 总线门控，再写 `DMA_SEC`，从系统进入非安全世界起 DMA 就是可用的。实机已验证：
刷入补丁 BL31 后，`uptime 0 min` 时 `DMA_SEC=0xff`，3.5 mm 与 HDMI 都能出声。

纠正一处交接材料里的旧说法：**上游 TF-A 本来就会写 `DMA_SEC`**
（`plat/allwinner/common/sunxi_security.c` 末尾 `mmio_write_32(SUNXI_DMA_BASE + 0x20, 0xffff)`，
v2.12.0 / v2.15.0 / master 都有）。本板的真实故障是 SPL 留下
`CCU+0x60` bit6（DMA 总线门控）为 0，寄存器块对写静默丢弃、读回复位值 0。
所以补丁的关键词是 **“先开门控，再写；写完回读确认”**，不是“给上游新增 DMA_SEC 写”。

## 文件

| 文件 | 用途 |
|---|---|
| `0001-allwinner-ungate-dma-before-dma-sec.patch` | 相对 TF-A v2.15.0 上游的正式修复补丁，`patch -p1` 已验证可应用 |
| `sunxi_security.c` | 补丁后的完整文件，直接覆盖 `plat/allwinner/common/sunxi_security.c` |
| `sunxi_sip_svc.c` | 可选：白名单只允许访问 `DMA_SEC` 的 SiP 服务（`0xC200FF05/06`），用于免刷机诊断 |
| `build_bl31.sh` | 板内原生编译脚本：clone TF-A → 覆盖源码 → 加 `sunxi_sip_svc.c` 到 `BL31_SOURCES` → `make` |

## 构建与落盘

```sh
# 在盒子上（aarch64 原生）
sh build_bl31.sh /root/tf-a
# 产物：/root/tf-a/build/sun50i_a64/release/bl31/bl31.bin
```

只替换 eMMC FIT 里的 `atf` 节点，其余 payload 不动：

```sh
mkimage -f fit_new.its fit_new.dtb
dd if=fit_new.dtb of=/dev/mmcblk2 bs=512 seek=80 conv=notrunc   # 0xa000 = sector 80
```

刷前备份整段：`dd if=/dev/mmcblk2 of=/root/bl_region_pre.img bs=512 skip=80 count=1824`。
校验按 payload 逐段 md5，别用 `cmp -n`（eMMC 读回短读会造成假 EOF）。

## 冷启动 / 热启动边界

- 冷启动、Linux `reboot`（走完整 BROM → SPL → BL31）已实测通过。
- TF-A 的 `bl31_warm_entrypoint()` **不会**重跑 `bl31_platform_setup()`；若 RMR/CPU 热启动
  也把 DMA_SEC 复位，这条补丁不会自动补写。当前盒子不走 suspend，且开机自启的
  `el3probe.ko` 会在 Linux 侧再写一次，可以兜住这种场景。要彻底覆盖热启动，需把同一段
  “开门控 + 写 DMA_SEC” 抽成 helper，另外挂到 warm entry 路径。

## 上游化建议

提交时只提 `0001` 这个补丁：上游已有 `0xffff` 写，别重复加；真正要补的是 A64 的 gate
与回读日志。`sunxi_sip_svc.c` / `el3probe.ko` 属板级调试手段，不要进主线。
