# IPTV 播放列表（Remix mini / Kodi PVR IPTV Simple）

| 文件 | 用途 |
|---|---|
| `bf_selected.m3u8` | 当前在用的精选列表（54 台：央视频道 + 卫视频道），由 `update_iptv.py` 生成 |
| `update_iptv.py` | 每日从 best-fan/iptv-sources 拉取 `cn_all.m3u8`，按频道名去重、按 response-time 排序，最多实测前 5 条源，生成可用列表 |

## 设备侧路径

```
/root/media/bf_all.m3u8        # best-fan 全量源（保留）
/root/media/bf_selected.m3u8   # Kodi PVR 当前使用
/root/media/bf_selected.m3u8.prev  # 上一份可用版本，生成失败时回退
```

`update_iptv.py` 默认输出到 `/root/media/bf_selected.m3u8`。可用频道少于 10 条时直接退出，
保留旧文件不覆盖。

## 注意

- 本机到 `raw.githubusercontent.com` 有 TLS 中间人，脚本优先走 `gh.bravetimes.cn` 代理；
  第二个 URL 仅作回退。`ssl._create_unverified_context()` 是针对该环境的妥协。
- 列表里 `key=txiptv` / `authid=0` 是源站公开参数，不是本机凭据。
- 饭太硬的 `cn.m3u`（iptv-org 替代品）已移出，PVR 数据库只保留这 54 台，无残留。
- 过热重启后 Kodi 可能把音频设备重置为 Default，按 `../docs/2026-12-07-过热关机与HDMI音频复位-诊断记录.md`
  §三设回 `ALSA:sysdefault:CARD=sun9ihdmi`。
