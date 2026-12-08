# CI 编译：两条路径与 ccache 加速（2026-12-07）

> CI 仓库：`Mobius-W/remix-mini-armbian`，分支 `production-main`。
> 旧研究稿 `CI-编译加速研究-20261205.md` 的结论已被本文件取代：真正落地的是
> **ccache 跨 run 持久化 + minimal 板配置裁剪**，不是只砍 DTB。

## 1. 两条路径

| profile | 触发 | 板配置 | 内核配置 | 产物 release |
|---|---|---|---|---|
| `full` | `workflow_dispatch` 选 `profile=full`；或 push 到 `armbian/**` 自动触发 | `remix-mini.csc` | Armbian 官方 `linux-sunxi64-current.config`（2871 行，2132 个 `=m`） | `armbian-latest` |
| `minimal` | `workflow_dispatch` 选 `profile=minimal` | `remix-mini-minimal.csc` | 同一基线，但用 `custom_kernel_config__remix_minimal()` 关掉 **663 个**本盒用不到的模块 | `armbian-minimal-latest` |

两条路径都经过完全相同的 preflight（两个 AC200 backport 按序 `git apply` + GNU `patch`）、
产物硬校验（以太网 / WiFi / 声卡 / 硬解 / CMA 的 `.config` + `.ko` + DTB 节点）和
最终 rootfs 引导路径校验。差别只在内核编译范围，不改板级 DTS、U-Boot、rootfs 收尾脚本。

**上游 ref 已钉死**：`armbian/build` = `6e6e3d098cb62377e7be4327857e898eb35e4690`、
`armbian/os` = `0352236275f2c1ea199bb4fa68170616d48417fb`（12-05 成功出镜像的同一组）。
原因：12-07 上游 main 新增的 `a5e-0003-arm64-dts-allwinner-a523-add-usb3-node` 补丁在
6.18.64 上 hunk 失配，导致构建在 patch 阶段直接失败——与本板配置无关。升级时必须同时
更新这两个 ref 并跑通 full + minimal 两条路径。

`minimal` 关掉的类别：`CONFIG_VIDEO_*` 摄像头（148）、外置 DRM 屏/桥（147）、
`CONFIG_SENSORS_*`（170）、`CONFIG_RTC_DRV_*`（71）、`CONFIG_TOUCHSCREEN_*`（80）、
蓝牙/CAN/NFC/GNSS/W1/USBIP/网络文件系统/网桥 offload 等。
**硬保留并逐条 assert**：`VIDEO_SUNXI_CEDRUS` / `DRM_LIMA` / `SND_SUN4I_I2S` /
`SND_SUN8I_CODEC` / `MFD_AC200` / `XPOWERS_ACX00_PHY` / `DWMAC_SUN8I` /
`RTL8723BS` / `CFG80211` / `MAC80211` / `PWM*` / `CMA` / `MMC_SUNXI`。
Kconfig 依赖若把必需项连带关掉，CI 直接失败，不会产出“看起来成功但网卡/声卡没了”的镜像。

裁剪清单：`armbian/userpatches/config/remix-mini-minimal.disable`（板配置里按 sha256 计入
`kernel_config_modifying_hashes`，清单改了必触发重编）。

## 2. 为什么先做 ccache

实测（run `47295383055` 完整日志）：总耗时约 50 min，其中内核编译 **37.7 min（75%）**；
CC 11,443 次、LD 3,165 次，**DTC 只有 220 次**。所以只砍 DTB 最多省 1–2 min，
真正的大头是 11,443 个 C 文件。

Armbian 框架默认 `USE_CCACHE=no`，且内核 make 在 `env -i` 下跑，必须显式：

```yaml
ENABLE_EXTENSIONS=ccache
PRIVATE_CCACHE=yes
SHOW_CCACHE=yes
CCACHE_DIR=$GITHUB_WORKSPACE/build/cache/ccache
```

`actions/cache@v4` 按 `profile + 内核版本 + hashFiles(custom/armbian/userpatches/**)` 持久化
`build/cache/ccache`，`restore-keys` 允许补丁变化后复用未变的编译单元；`ccache -M 4G`
限制体积。full / minimal 缓存分开，避免两套 `.config` 互相污染命中率。
注意：仓库 checkout 到 `custom/`，`hashFiles` 必须用该前缀，否则得到空 hash（首轮踩过，
commit `7226c3c` 已修）。Armbian 构建在 Docker 内，真实 ccache 统计看日志里的
`Ccache result`，不要在 workflow 末尾的宿主 `ccache -s` 上判断。

## 3. 实测基线（改之前）

| 项 | 值 |
|---|---|
| 全量镜像成功 run | `47509821078`（2026-12-05，13 步 success，约 34 min，内核 31.8 min） |
| 裸镜像大小 | 2,894,069,760 B（2760 MiB） |
| Release 资产 | `.img.zst` 733,391,516 B（GitHub 单资产 2 GiB 上限，裸 img 超限） |
| 编译量 | CC 11,443 / LD 3,165 / AR 1,031 / DTC 220 |

## 4. 如何触发

在 GitHub Actions 里手动跑 `Build Armbian image (Remix mini, AC200 ethernet)`：

- `profile=minimal`（默认 `full`）→ 精简镜像；
- `release=trixie`、`desktop=false`（CLI minimal 用户空间）；
- 产物：Actions artifact `armbian-remix-mini-<profile>-<run>` + Release
  `armbian-minimal-latest` / `armbian-latest`。

下载后按 `新刷机者成功路径.md` 第 1 节：先 `sha256sum -c SHA256SUMS-ZST`，再 `zstd -d`。

## 5. 本次落地记录

- CI 仓库 commit `51cd391`：`workflow_dispatch` 新增 `profile` 选择、ccache 缓存、
  minimal 板配置、硬校验扩展、artifact/release 按 profile 分开。
- minimal 首轮 run `47800360553` 失败在 Armbian 上游 patch 阶段（a523 DTS 失配，
  与 minimal 无关）。commit `6d9717d` 把 `armbian/build` / `armbian/os` 钉回 12-05
  成功基线后重跑 **run `47803176645`：success**（19:56 本地时间，构建阶段约 67 min）。
- 编译量对比（full 基线 `47509821078` → minimal 成功 run）：
  CC **11,442 → 9,444（−17.5%）**、LD **3,164 → 2,283（−27.8%）**、AR 1,031 → 1,017、
  DTC 220 → 220（不动 DTB 是对的）。first-run ccache 冷缓存：内核阶段 `hit=9 miss=9001`；
  缓存已保存，后续同 profile 重编才体现命中收益。
- 产物：artifact `armbian-remix-mini-minimal-22`（794,667,145 B）；release
  [`armbian-minimal-latest`](https://github.com/Mobius-W/remix-mini-armbian/releases/tag/armbian-minimal-latest)
  发布 `.img.zst` 722,541,852 B + `SHA256SUMS` / `SHA256SUMS-ZST`。CI 的 78 项
  `.config` / `.ko` / DTB / rootfs 断言全部 `OK`，无真实 `##[error]`。
- full 路径仍是 [run `47509821078`](https://github.com/Mobius-W/remix-mini-armbian/actions/runs/47509821078)
  验证过的 `armbian-latest`；钉死的上游 ref 就是该 run 使用的同一组 commit。
- 镜像落地：2026-12-08 正式基线为 run `47839955377` / release `armbian-latest`
  （commit `ae16de50`）：`.img.zst` 732,013,156 B / `e59974fc…cde4`，解压 `.img`
  2,894,069,760 B / `218c009f…7a8d7`，与 release 的 `SHA256SUMS` 逐字节一致。
  逐文件核对结果见 [`结项-2026-12-08.md`](结项-2026-12-08.md)。

## 6. 边界

- 只裁剪内核 `.config`，不动 `customize-image.sh`（GStreamer 硬解栈、ALSA 收尾）。
- Kodi 硬解的用户态部分（LD_PRELOAD shim 或重编 `kodi-bin`）与 eth0/DLNA 配置
  都在刷机后完成，**不进固件编译阶段**；见结项文档 §3。
- `minimal` 是给这块 HDMI 盒子的专用路径；换板/加摄像头/加 4G 模块时不要用它，回 `full`。
- ccache 只加速编译，不改变镜像内容语义；镜像是否可用仍由硬校验与实机播放共同判定。
