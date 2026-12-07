# Kodi 硬解（v4l2request + cedrus）落地包

配套报告：`../结项报告-12-07-Kodi硬解落地-v4l2request.md`

## 一页速查

设备现状（2026-12-07 验证通过）：

- ffmpeg 库：`7.1.3-0+deb13u1-v4l2request1`（apt.undo.it 构建，来自 `Desktop\HomeDev\apt-relay-trixie`），已 `apt-mark hold`
- `/usr/local/lib/kodi-v4l2shim.so`：LD_PRELOAD shim，补 DRM hw config + 把 DRM 设备请求映射为 V4L2REQUEST
- `/etc/systemd/system/kodi.service.d/zz-v4l2shim.conf`：注入 `LD_PRELOAD`
- `/usr/local/bin/kodi-prime-watch.sh` + `kodi-prime-watch.service`：保证 `videoplayer.useprimedecoder=true`

## 三个文件的作用

| 文件 | 作用 |
|---|---|
| `kodi-v4l2shim.c` | 拦截 `avcodec_get_hw_config()` 与 `av_hwdevice_ctx_create()`；Kodi 只认 DRM，而这套 ffmpeg 只认 V4L2REQUEST，靠它撮合 |
| `kodi_repro.c` | 最小复现：模拟 Kodi 开流方式，打印 hw config 全表 + ffmpeg 真错误（`Invalid setup for format drm_prime: missing configuration`）。排障利器 |
| `kodi-prime-watch.sh` | 每 60s 巡检 JSON-RPC 设置，必要时置 true（Kodi 会把该设置写回 false，XML 改不动） |
| `install_prime_watch.sh` | 安装上面那个守护服务 |

## 重装步骤（新系统）

```bash
# 1) 装 v4l2request 版 ffmpeg（9 个 deb 已在 /root/ffmpeg-v4l2request）
cd /root/ffmpeg-v4l2request && dpkg -i *.deb
apt install -y libcdio-cdda2t64 libcdio-paranoia2t64 && dpkg --configure -a
apt-mark hold libavcodec61 libavformat61 libavutil59 libavfilter10 libavdevice61 \
              libswscale8 libswresample5 libpostproc58 ffmpeg

# 2) 编译 shim（头文件从 libavutil-dev_*_v4l2request1 解包）
mkdir -p /root/avinc && dpkg-deb -x libavutil-dev_*_v4l2request1_arm64.deb /root/avinc
gcc -shared -fPIC -O2 -o /usr/local/lib/kodi-v4l2shim.so kodi-v4l2shim.c -ldl \
    -I/root/avinc/usr/include/aarch64-linux-gnu

# 3) 注入 Kodi
mkdir -p /etc/systemd/system/kodi.service.d
cp zz-v4l2shim.conf /etc/systemd/system/kodi.service.d/
systemctl daemon-reload && systemctl restart kodi

# 4) 设置守护
bash install_prime_watch.sh
```

## 验证

```bash
curl -s -H 'Content-Type: application/json' \
  -d '{"jsonrpc":"2.0","id":1,"method":"Settings.GetSettingValue","params":{"setting":"videoplayer.useprimedecoder"}}' \
  http://127.0.0.1:8080/jsonrpc            # 期望 {"value":true}
grep 'DRMPRIME::Open - using decoder' /root/.kodi/temp/kodi.log | tail -1
tail -3 /tmp/shim.log                      # 期望含 FAKE DRM entry + DRM->V4L2REQUEST ret=0
awk '$0 ~ /video-codec/ {print $2}' /proc/interrupts   # 播放时持续增长 = cedrus 在解码
```

## 回滚

```bash
systemctl disable --now kodi-prime-watch
rm /etc/systemd/system/kodi.service.d/zz-v4l2shim.conf
systemctl daemon-reload && systemctl restart kodi
apt-mark unhold libavcodec61 libavformat61 libavutil59 libavfilter10 libavdevice61 \
                libswscale8 libswresample5 libpostproc58 ffmpeg
# 再 apt install --reinstall 回 7:7.1.6-0+deb13u1（在 trixie-security）
```
