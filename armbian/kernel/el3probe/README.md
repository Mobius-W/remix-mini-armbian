# el3probe.ko — DMA_SEC 运行期兜底

正式修复在 `../../firmware/tf-a/`（BL31 里从 EL3 写）。本模块只在“不能重刷 FIT”时兜底，
或用来验证 BL31 是否真的写了 DMA_SEC。

## 作用

通过 `arm_smccc_smc()` 调 BL31 里的白名单 SiP 服务：

| FID | 用途 |
|---|---|
| `0x84000000` | `PSCI_VERSION`：`0x10001` = 真 TF-A 在跑 |
| `0xC000FF05/06` | 厂商原 FID，OEN=0 被 `arm_arch_svc` 占用，主线固定返回 `SMC_UNK` |
| `0xC200FF05/06` | 搬到 OEN=2（SiP）后的 FID，命中 `sunxi_sip_svc.c`，只允许读写 `0x01c02020` |

参数：`dowrite=1` 时把 `val`（默认 255）写入 `DMA_SEC` 并回读；默认只读、不写。

## 编译与安装

```sh
make                                   # 用当前内核 headers
bash rebuild-el3probe.sh               # 内核升级后用这个：重编 + 强制 vermagic + depmod
modprobe el3probe dowrite=1 val=255
dmesg | grep el3probe
```

开机自动写（可选，需 BL31 已带 `sunxi_sip_svc.c`）：

```sh
echo el3probe > /etc/modules-load.d/el3probe.conf
echo 'options el3probe dowrite=1 val=255' > /etc/modprobe.d/el3probe.conf
```

## 判据

正常输出应包含：

```
PSCI_VERSION            -> x0=0x00010001
vendor READ 0xC000FF05  -> x0=0xffffffffffffffff   (OEN 冲突，预期)
sip READ DMA_SEC        -> x0=0x000000ff
sip READ CCU_GATE0      -> x0=0xffffffffffffffff   (白名单外，正确拒绝)
```

注意：模块带 vermagic，内核升级后必须重编；否则 `modprobe` 静默拒绝加载，音频又回到 `-EIO`。
