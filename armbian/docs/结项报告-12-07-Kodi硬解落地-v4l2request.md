# 结项报告 · Remix mini（A64）Kodi 硬解落地：v4l2request + cedrus

> 新刷机者先看 [`新刷机者成功路径.md`](新刷机者成功路径.md) §4；本文保留三层障碍的证据与回滚细节。

- 日期：2026-12-07
- 设备：Remix mini（Allwinner H64 = A64），Armbian 26.11.4，内核 `6.18.64-current-sunxi64`
- 目标：让 Kodi 里的 IPTV / 本地 H.264 走 **cedrus 硬件解码**，替掉 300%+ CPU 的软解
- 结论：**已跑通**。Kodi 21.2（Debian trixie）现在用 `CDVDVideoCodecDRMPRIME` + cedrus 解码，实测 IPTV 1080i 频道 CPU 从 **331–373%（单核百分比）降到 24–35%**，画质/帧率正常，重启后自动生效。

---

## TL;DR

三层障碍，逐层拆掉：

| 层 | 障碍 | 处理 |
|---|---|---|
| ① | Debian 官方 ffmpeg 7.1.6 **没有** v4l2-request（`strings libavcodec.so.61 \| grep -c v4l2request` = **0**） | 安装第三方 **apt.undo.it** 的 `7.1.3-0+deb13u1-v4l2request1` arm64 包（库 + CLI，本地已校验 213/213 个 deb 与仓库索引 SHA256 一致） |
| ② | 该 ffmpeg 的 `h264_v4l2request` **只认 `AV_HWDEVICE_TYPE_V4L2REQUEST`** 类型的 hwdevice；而 Kodi 21.2 的 `CDVDVideoCodecDRMPRIME` 写死只建 `AV_HWDEVICE_TYPE_DRM` → 报 `Invalid setup for format drm_prime: missing configuration`，静默退回软解 | 自写 **LD_PRELOAD shim**（约 100 行 C）：给 Kodi 补一条"DRM + DRM_PRIME"hw config，并把 Kodi 请求的 DRM 设备实际创建为 V4L2REQUEST 设备 |
| ③ | Kodi 把 `videoplayer.useprimedecoder` 当"不可见默认项"：启动时写回 `false`、XML 改不动（下次启动仍 false） | 小守护服务 `kodi-prime-watch.service`，Kodi 起来后通过 JSON-RPC 把该设置置 `true`，之后每分钟巡检一次 |

结果（真实 IPTV 频道 CCTV-1，HLS 1080i）：

| | CPU（单核%） | cedrus 中断/8s | 解码器 | 温度 |
|---|---|---|---|---|
| 软解 | **331 – 373%** | 0 | `CDVDVideoCodecFFmpeg` | 88.4 °C |
| 硬解 | **24 – 35%** | 399 – 408（≈50/s，25i 双场） | `CDVDVideoCodecDRMPRIME` | 82.8 – 88.3 °C |

ffmpeg 命令行侧同样验证通过（720p H.264 8s / 240 帧）：软件 `utime 8.36s` → 硬件 `utime 3.29s`，`-hwaccels` 列表出现 `v4l2request`。

---

## 一、背景与既有结论

上一轮已确认：Debian 打包的 Kodi 走软解，原因是 **Debian ffmpeg 没编 v4l2-request**（`v4l2m2m` 只支持 stateful，cedrus 是 stateless + Request API，两者不通）。当时给出三条路：A 物理散热、B 换带 v4l2request 的 ffmpeg deb、C 整套 LibreELEC。本次走 **B**。

用户提供的离线镜像目录：`C:\Users\wcg\Desktop\HomeDev\apt-relay-trixie`（apt.undo.it trixie 的 arm64 + armhf 全量 ffmpeg v4l2request 构建，3 个版本、含 `Packages.gz` 与自算 `SHA256SUMS.txt`）。

**入库校验（先做）**：解析 `pk-arm64.gz` / `pk-armhf.gz` 里的 `Filename/Size/SHA256`，逐个比对本地 213 个 `.deb` →
**213 个全部匹配，0 个缺失/不一致**（`sha-report.txt` 里标记的"scrape fallback, unverified"只是指本地无独立渠道签名，仓库索引本身是自洽的）。

---

## 二、根因链（这次挖到底了）

### 1. Debian 7.1.6 确实没有 v4l2request
```
$ strings /usr/lib/aarch64-linux-gnu/libavcodec.so.61 | grep -c v4l2request
0
```
安装 apt.undo.it 包后同一命令 → `6`，`ffmpeg -hwaccels` 末尾出现 `v4l2request`，
`ffmpeg -init_hw_device list` 出现 **`v4l2request` 设备类型**（说明它带 `hwcontext_v4l2request.c`，是 jernej 补丁的"自带设备类型"分支）。

### 2. Kodi 与这套 ffmpeg 的接口不一致（关键坑）
用最小复现程序（`kodi_repro.c`，模拟 Kodi 的开流方式：`pix_fmt=DRM_PRIME`、`get_format` 选 DRM_PRIME、不设 hw_device_ctx）直接打出 ffmpeg 的真实错误：

```
=== hw configs of h264 ===
  [0] pix=cuda      methods=0x3  device_type=cuda
  [1] pix=vaapi     methods=0xb  device_type=vaapi
  [2] pix=vdpau     methods=0xb  device_type=vdpau
  [3] pix=vulkan    methods=0xb  device_type=vulkan
  [4] pix=drm_prime methods=0x1  device_type=v4l2request     <-- 只认这个
[get_format] -> choosing DRM_PRIME
[h264] Invalid setup for format drm_prime: missing configuration.
[get_format] -> no DRM_PRIME, choosing first      <-- 退回 yuv420p
```
反过来，显式给 DRM 设备：
```
[vist#0:0/h264] Invalid hwaccel device specified for decoder:
                device d0 of type drm is not usable with hwaccel v4l2request.
```
即：**hw config 是 `(HW_DEVICE_CTX, V4L2REQUEST)`，不接受 DRM 上下文**。而 Kodi 21.2 `CDVDVideoCodecDRMPRIME::FindHWConfig()` 里写死：
```cpp
if ((config->methods & AV_CODEC_HW_CONFIG_METHOD_HW_DEVICE_CTX) &&
    config->device_type == AV_HWDEVICE_TYPE_DRM)  return config;
```
→ 找不到，于是 **不创建 hw_device_ctx**，ffmpeg 报 "missing configuration"，静默落到软解。软解帧又要走 Kodi 只支持 DRM_PRIME 的 `get_buffer2`，于是日志刷 `get_buffer() failed / thread_get_buffer() failed / decode_slice_header error`。

> 对照：LibreELEC/OSMC 用的是**另一分支**的补丁（hw config 直接标 DRM），所以"换个 Kodi 就行"的说法只在那个组合下成立。本次这套包必须配 Kodi 侧补丁。

### 3. 设置无法持久化
`videoplayer.useprimedecoder`：
- 运行期 `Settings.SetSettingValue true` → 立即生效（播放立即走 DRMPRIME）
- 但 `guisettings.xml` 里永远是 `<setting id="videoplayer.useprimedecoder" default="true">false</setting>`
- 重启 Kodi → 又变回 false

推测是 Kodi 把该设置判为不可见项，落盘时写默认值；手改 XML（无论带不带 `default="true"` 属性）都无效。→ 只能运行期强制。

---

## 三、实施方案（设备侧改动清单）

### 3.1 ffmpeg 库替换（降级 7.1.6 → 7.1.3-v4l2request1）
安装 9 个 arm64 包（`/root/ffmpeg-v4l2request/`）：`libavcodec61 libavformat61 libavutil59 libavfilter10 libavdevice61 libswscale8 libswresample5 libpostproc58` + `ffmpeg`(CLI，便于诊断)。
`libavdevice61`/`ffmpeg` 首次会因缺 `libcdio-cdda2t64`、`libcdio-paranoia2t64` 留半装状态，`apt install` 补上后 `dpkg --configure -a` 即可。

锁定版本，防 `apt upgrade` 升回 7.1.6：
```
apt-mark hold libavcodec61 libavformat61 libavutil59 libavfilter10 libavdevice61 \
              libswscale8 libswresample5 libpostproc58 ffmpeg
```

### 3.2 LD_PRELOAD shim（`/usr/local/lib/kodi-v4l2shim.so`）
源码见本目录 `kodi-v4l2shim.c`，只做两件事：

1. `avcodec_get_hw_config()`：真实列表遍历完后，**若该解码器确有 `drm_prime` 配置**，追加一条
   `(pix_fmt=DRM_PRIME, methods=HW_DEVICE_CTX, device_type=DRM)` 假条目 → Kodi 认为"有 DRM 硬解通路"。
2. `av_hwdevice_ctx_create(type=DRM)`：真实创建 `AV_HWDEVICE_TYPE_V4L2REQUEST` 设备（不带路径，ffmpeg 自动探测 cedrus）；失败才透明回退原 DRM 行为。

这样 Kodi 拿到的 ctx 实际类型是 V4L2REQUEST，ffmpeg 内部按真实 `config[4]` 匹配成功，硬解真正生效；Kodi 自己不校验类型，所以不感知。

systemd drop-in `/etc/systemd/system/kodi.service.d/zz-v4l2shim.conf`：
```ini
[Service]
Environment=LD_PRELOAD=/usr/local/lib/kodi-v4l2shim.so
```

编译（设备上现成 gcc，头文件从 `libavutil-dev_*_v4l2request1` 解包到 `/root/avinc`）：
```
gcc -shared -fPIC -O2 -o /usr/local/lib/kodi-v4l2shim.so shim.c -ldl \
    -I/root/avinc/usr/include/aarch64-linux-gnu
```

### 3.3 设置守护（`kodi-prime-watch.service`）
`/usr/local/bin/kodi-prime-watch.sh`：每 60s 查一次 `videoplayer.useprimedecoder`，为 false 就设 true（Kodi 未就绪时 5s 快重试）。`After=kodi.service`、`Restart=always`、`enable`。

### 3.4 其他
- 调试期临时开过 `advancedsettings.xml` 的 `<loglevel>2</loglevel>`，**已删除**，恢复默认日志级别。
- 测试素材：`/root/test720.mp4`、`/root/test1080.mp4`、`/root/l1080.mp4`（30s）、工具 `/root/repro`（复现程序）、`/root/avinc`（头文件）。

---

## 四、验证记录（重启后复测）

```
uptime 后：kodi active/enabled，LD_PRELOAD 已注入
setting → {"value":true}
Player.Open IPTV CCTV-1 → speed 1
cpu 24% core ; cedrus irq delta 399 / 8s
CDVDVideoCodecDRMPRIME::Open - using decoder H.264 ...
shim: FAKE DRM entry appended at i=5 / hwdevice_ctx_create DRM->V4L2REQUEST ret=0
```
本地文件（`/root/test1080.mp4`）同样走 DRMPRIME，`speed=1`、`position` 递增。

---

## 五、回滚（任一步可独立回退）

```bash
# 只关硬解
systemctl disable --now kodi-prime-watch.service
# 只撤 shim
rm /etc/systemd/system/kodi.service.d/zz-v4l2shim.conf && systemctl daemon-reload && systemctl restart kodi
# 恢复官方 ffmpeg
apt-mark unhold libavcodec61 libavformat61 libavutil59 libavfilter10 libavdevice61 \
                libswscale8 libswresample5 libpostproc58 ffmpeg
apt install --reinstall -y libavcodec61=7:7.1.6-0+deb13u1 ...   # 其余同理，均在 trixie-security
```
（7.1.6 仍在 trixie-security 仓库，`apt-cache policy libavcodec61` 可查。）

---

## 六、风险与遗留

1. **安全补丁降级**：7.1.6 是 trixie-security 的版本，降到 7.1.3 会丢掉这几轮修复。本机为内网播放盒，风险可接受；若要兼顾，可让 apt.undo.it 用 7.1.6 源码重编 `-v4l2request1` 版本（包名/依赖完全对齐，替换即可）。
2. **shim 属非常规手段**：靠 LD_PRELOAD 改 ffmpeg 行为，Kodi 升级后若改动了 `FindHWConfig` 逻辑可能失效（失效即退回软解，不会崩）。正解是给 Kodi 提补丁：`FindHWConfig()` 增加 `AV_HWDEVICE_TYPE_V4L2REQUEST` 分支并创建对应 ctx（OSMC 的 `vero3-000-add-vero-support.patch` 就是干这个的，可参考）。
3. **温度仍是瓶颈**：硬解后 CPU 大降但温度只降 5–8 °C（82–88 °C，关机线 105 °C）。瓶颈转到 GPU（lima 做 YUV→RGB）与无风扇机身，与上一轮结论一致。若长时间播 1080i，建议继续推进散热方案。
4. **`videoplayer.useprimedecoder` 无法落到 XML**：依赖守护服务；若 Kodi 崩溃重启，最多 60s 空窗期走软解。
5. **HEVC/VP9 未验证**：cedrus 对这俩的支持有限，遇到不支持的档位 Kodi 会自动回退软解（不会黑屏），但高码率 10bit 片子仍会烫。

## 七、后续可做

- 向 Kodi 上游/发行版提 issue：Debian ffmpeg 若启用 v4l2-request，需 Kodi 支持 `AV_HWDEVICE_TYPE_V4L2REQUEST`；或让 apt.undo.it 改用 DRM-device 变体补丁（与 LibreELEC 一致），则**无需 shim**。
- 用 7.1.6 源码重打 `-v4l2request1` 包，去掉降级。
- 散热：风扇/铜片方案 + `thermal_zone` trip 调优（见 12-07 过热关机诊断记录）。

---

## 附：文件清单（本目录）

| 文件 | 用途 |
|---|---|
| `kodi-v4l2shim.c` | LD_PRELOAD shim 源码（核心） |
| `kodi_repro.c` | 最小复现程序，直接打印 ffmpeg 真实报错与 hw config 列表 |
| `kodi-prime-watch.sh` | 设置守护脚本 |
| `install_prime_watch.sh` | 守护服务安装脚本 |
| `zz-v4l2shim.conf` | Kodi systemd drop-in |
| `README.md` | 一页速查 |
