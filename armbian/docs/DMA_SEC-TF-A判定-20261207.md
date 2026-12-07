# 判定：DMA_SEC 能否在固件编译期交给 TF-A 写入

> 操作入口见 [`新刷机者成功路径.md`](新刷机者成功路径.md) §3；本文只回答“能不能由 TF-A 写”的判定问题。

日期：2026-12-07  
对象：Jide Remix mini（Allwinner H64 = A64，sun50iw1p1），主线 TF-A + 主线 U-Boot，FIT@0xa000 启动。

## 结论

**能，而且应当这么做。** 准确表述是：

> 不是“编译时把寄存器值固化进镜像”，而是“把补丁编进 BL31；BL31 每次在上电冷启动路径以 EL3 运行时写一次 `DMA_SEC`，然后才把非安全世界交给 U-Boot/Linux”。

实机结果已经闭环：补丁 BL31 刷入后，`uptime 0 min` 时 EL3 与非安全世界读回都是 `0x000000ff`，
3.5 mm 与 HDMI 的 `aplay` 均 `rc=0`，DMA IRQ 持续增长。这条路径是最终方案；
`el3probe.ko` 只是不刷固件时的兜底。

## 为什么能（执行时序）

TF-A 的 `bl31_platform_setup()` 在 `plat/allwinner/common/sunxi_bl31_setup.c` 中调用
`sunxi_security_setup()`。该函数在 `bl31_main()` 的冷启动初始化阶段执行，早于
`bl31_plat_get_next_image_ep_info(NON_SECURE)` 返回 BL33（U-Boot）入口点。
所以这里写的寄存器，在 Linux 起来之前就已生效——正是“系统从 EL3 启动就正常”的含义。

本板补丁做的事（见 `../firmware/tf-a/0001-allwinner-ungate-dma-before-dma-sec.patch`）：

1. `CCU+0x60 |= BIT(6)`：打开 AHB1 的 DMA 总线门控；
2. `dsb()`：等待 CCU / DMA 两个时钟域同步；
3. `SUNXI_DMA_BASE + 0x20 = 0xff`：A64 只有 8 个 DMA 通道，全部放开给非安全世界；
4. 回读并用 `INFO()` 打印，启动时一眼可确认是否真写进去。

## 必须纠正的一点：上游其实已经写了

交接材料说“主线 TF-A 从不写 DMA_SEC”，这句是错的。核对上游源码：

| 版本 | `plat/allwinner/common/sunxi_security.c` 结尾 |
|---|---|
| v2.12.0 | `mmio_write_32(SUNXI_DMA_BASE + DMA_SEC_REG, 0xffff);` |
| v2.15.0 | 同上 |
| master | 同上 |

注释还写着 `Set all DMA channels (16 max.) to non-secure`。也就是说补丁**不是**新增一条
`DMA_SEC` 写，而是让上游那条写在本板真的能落下去。根因是 SPL 没开 DMA 总线门控，
写被硬件静默丢弃、读回复位值 0。厂商 ATF 先开门控再写，所以原厂 Android 正常。

A64 DTS 的 `dma-channels = <8>`，因此本板写 `0xff` 足够；上游写 `0xffff` 的高 8 位
对 A64 无意义但无害。回读值以实际实现为准。

## 边界与风险

| 问题 | 判断 |
|---|---|
| 冷启动 / `reboot` | ✅ 已实测，补丁每次都由 BL31 写入 |
| RMR / CPU 热启动 | ⚠️ TF-A `bl31_warm_entrypoint()` 不重跑 `bl31_platform_setup()`；若热复位清掉 DMA_SEC，需要把同一 helper 挂到 warm entry，或保留 `el3probe.ko` 兜底 |
| 其它 sunxi 板 | 上游已有 `0xffff` 写；只应在 A64/H64 这类 SPL 会关 gate 的平台上开门控，别把 `CCU+0x60` 的 bit6 无条件当通用寄存器写 |
| 安全世界暴露 DMA | 与厂商 ATF 行为一致；`sunxi_sip_svc.c` 已把 EL3 读写白名单缩到 `DMA_SEC` 一个地址，别扩大 |
| 内核升级 | BL31 在 FIT 里，不随内核包变；DTB / ALSA 音量仍需按结项报告 §3.4 / §3.5 重做 |

## 交付路径

- 正式固件层：`firmware/tf-a/0001-...patch` + 重编 `bl31.bin` + 替换 FIT 的 `atf` 节点。
- 调试兜底：`kernel/el3probe/`（开机 `dowrite=1 val=255`）。
- 不要仅靠兜底：它依赖内核模块与 vermagic，内核升级后要重编。
