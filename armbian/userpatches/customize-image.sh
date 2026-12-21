#!/usr/bin/env bash
# Remix mini — bake hardware-video-decode support into every Armbian image.
#
# Armbian calls this script INSIDE the rootfs chroot at image-build time:
#   lib/functions/rootfs/customize.sh
#     cp $USERPATCHES_PATH/customize-image.sh $SDCARD/tmp/
#     chroot_sdcard /tmp/customize-image.sh "$RELEASE" "$LINUXFAMILY" "$BOARD" "$BUILD_DESKTOP" "$ARCH"
#
# Why (verified 2026-12-03 on device):
#   The H64/A64 cedrus VPU (/dev/video0) is already driven by the mainline
#   kernel (CONFIG_VIDEO_CEDRUS) and decodes 720p H.264 in 0.59s for a 10s
#   clip. But the userspace pieces were NOT in the minimal image: we had to
#   apt-install gstreamer1.0-tools/plugins-bad by hand on 12-03. Without
#   them the box cannot use hardware decode out of the box.
#
#   No third-party repo needed: apt.undo.it:7242 (patched ffmpeg/mpv) is
#   dead (unreachable 2026-12) and Debian's ffmpeg has no v4l2request
#   support anyway. GStreamer's v4l2codecs plugin (plugins-bad) is enough.
#
# Package roles (confirmed with dpkg -S on device):
#   gstreamer1.0-plugins-bad  -> libgstv4l2codecs.so (v4l2slh264dec/h265dec)
#   gstreamer1.0-plugins-base -> h264parse/h265parse/filesrc/fakesink
#   gstreamer1.0-tools        -> gst-launch-1.0
#   libgudev-1.0-0            -> REQUIRED runtime dlopen dep of libgstv4l2codecs.so
#
# ★ 2026-12-04 教训（run 47286225511，构建 1 小时后失败在 customize_image）：
#   v4l2slh264dec / v4l2slh265dec 是 **运行期动态注册** 的元素，不是静态的。
#   gst-plugins-bad-1.26 sys/v4l2codecs/plugin.c:
#       devices = gst_v4l2_codec_find_devices ();   // 枚举 /dev/media*
#       if (device->function == MEDIA_ENT_F_PROC_VIDEO_DECODER)
#           register_video_decoder (plugin, device);
#   构建期 chroot 里没有 cedrus 硬件、没有 /dev/media0，所以元素必然查不到。
#   在 chroot 里断言"元素存在"是设计错误 → 用 gst-inspect 查元素会假失败。
#
#   正确校验分三层（下面代码实现）：
#     1) 静态元素 h264parse/h265parse/filesrc/fakesink —— 与硬件无关，硬断言；
#     2) 插件本体：libgstv4l2codecs.so 存在 + 可被 gst 加载 + ldd 无缺失；
#     3) 元素格式串哨兵：二进制里必须含 v4l2sl%sh264dec / v4l2sl%sh265dec，
#        防止 Debian 改名把我们的 pipeline 打断（真机注册名见 §三说明）。
#
#   注：libgudev-1.0-0 在 trixie 的 gstreamer1.0-plugins-bad 的 **Depends** 里
#   （已核 deb control），显式列出只是防将来被降级为 Recommends，不是本次失败原因。
#
# This script runs under `set -e` inherited from the build; any failure
# (apt error or missing plugin) aborts the build rather than shipping a
# half-working image.

set -e

RELEASE="${1:-trixie}"

echo "[remix-mini-hwdec] Installing GStreamer cedrus decode stack (release=$RELEASE)"
export DEBIAN_FRONTEND=noninteractive

apt-get update -qq
apt-get install -y --no-install-recommends \
    gstreamer1.0-tools \
    gstreamer1.0-plugins-base \
    gstreamer1.0-plugins-bad \
    libgudev-1.0-0

# ---- 第 1 层：静态元素（与硬件无关，缺了构建就该失败）----
missing=""
for element in h264parse h265parse filesrc fakesink; do
    if ! gst-inspect-1.0 "$element" >/dev/null 2>&1; then
        echo "[remix-mini-hwdec] FATAL: GStreamer element missing: $element" >&2
        missing="$missing $element"
    fi
done
if [ -n "$missing" ]; then
    echo "[remix-mini-hwdec] Missing static elements:$missing" >&2
    gst-inspect-1.0 2>&1 | grep -iE "plugins-bad|plugins-base" | head -10 >&2 || true
    exit 1
fi

# ---- 第 2 层：v4l2codecs 插件本体可加载、依赖完整 ----
PLUGIN=$(ls /usr/lib/*/gstreamer-1.0/libgstv4l2codecs.so 2>/dev/null | head -1)
if [ -z "$PLUGIN" ]; then
    echo "[remix-mini-hwdec] FATAL: libgstv4l2codecs.so 不存在（plugins-bad 未正确安装）" >&2
    dpkg -l gstreamer1.0-plugins-bad 2>&1 | tail -3 >&2 || true
    exit 1
fi
echo "[remix-mini-hwdec] plugin: $PLUGIN"

# 插件能被 GStreamer 加载（init 返回 TRUE 即成功；chroot 无 /dev/media* 时
# 会显示 0 features，这是正常的，不代表失败）。
if ! gst-inspect-1.0 v4l2codecs >/dev/null 2>&1; then
    echo "[remix-mini-hwdec] FATAL: 插件 v4l2codecs 无法加载" >&2
    GST_DEBUG=v4l2codecs:5 gst-inspect-1.0 v4l2codecs 2>&1 | tail -20 >&2 || true
    exit 1
fi

if ldd "$PLUGIN" 2>/dev/null | grep -q "not found"; then
    echo "[remix-mini-hwdec] FATAL: 插件有未满足的动态库依赖:" >&2
    ldd "$PLUGIN" 2>/dev/null | grep "not found" >&2
    exit 1
fi

# ---- 第 3 层：元素名哨兵（二进制里的格式串必须匹配我们用 pipeline 的名字）----
# 真机上这些元素按 /dev/media* 动态生成，名字来自 g_strdup_printf("v4l2sl%sh264dec", ...)。
# 构建期没有设备，只能核对格式串，防 Debian 改名后静默失配。
for pat in 'v4l2sl%sh264dec' 'v4l2sl%sh265dec'; do
    if ! grep -aqF "$pat" "$PLUGIN"; then
        echo "[remix-mini-hwdec] FATAL: $PLUGIN 里找不到元素格式串 $pat" >&2
        echo "  （Debian 可能改了 v4l2codecs 元素命名，remix-mini-hwdec 管线会失效）" >&2
        exit 1
    fi
done

# ---- 第 4 层：无硬件时元素必须缺席（反向校验，确认我们没有自欺）----
# 如果这里反而能查到 v4l2slh264dec，说明有别的东西在伪造注册，值得警惕。
if gst-inspect-1.0 v4l2slh264dec >/dev/null 2>&1; then
    echo "[remix-mini-hwdec] WARNING: 构建环境竟能查到 v4l2slh264dec，与静态分析不符，请核查" >&2
fi

# A ready-to-use decoder script so the documented command is always present.
# Note: kmssink needs the DRM plane free (stop Kodi first); fakesink is the
# safe default for benchmarking decode only.
cat > /usr/local/bin/remix-mini-hwdec <<'EOF'
#!/usr/bin/env bash
# Hardware-decode a video with cedrus via GStreamer V4L2 stateless.
# Usage: remix-mini-hwdec FILE [h264|h265] [--display]
#   --display : output to DRM via kmssink (stop Kodi first: systemctl stop kodi)
set -e
[ $# -ge 1 ] || { echo "usage: remix-mini-hwdec FILE [h264|h265] [--display]" >&2; exit 1; }
FILE="$1"; shift
CODEC=h264
DISPLAY_MODE=no
for a in "$@"; do
    case "$a" in
        h264|264)   CODEC=h264 ;;
        h265|265|hevc) CODEC=h265 ;;
        --display)  DISPLAY_MODE=yes ;;
        *) echo "unknown arg: $a" >&2; exit 1 ;;
    esac
done
[ -f "$FILE" ] || { echo "file not found: $FILE" >&2; exit 1; }
case "$CODEC" in
  h264) PARSE=h264parse; DEC=v4l2slh264dec ;;
  h265) PARSE=h265parse; DEC=v4l2slh265dec ;;
esac
if [ "$DISPLAY_MODE" = yes ]; then SINK="kmssink"; else SINK="fakesink"; fi
exec gst-launch-1.0 -v filesrc location="$FILE" ! "$PARSE" ! "$DEC" ! "$SINK"
EOF
chmod 755 /usr/local/bin/remix-mini-hwdec

# ---- CPU 调频：常开服务器默认降频节能（2026-12-21 实机验证）----
# Armbian 的 armbian-hardware-optimize.service 启动时会读取
# /etc/default/cpufrequtils 并写入 scaling_governor。默认 performance 让
# H64 长期满频发热；改成 ondemand 后空闲落 480 MHz、负载回到 1008 MHz。
# 不依赖 cpufrequtils 软件包（是否安装由 Armbian 基础镜像决定）。
cat > /etc/default/cpufrequtils <<'EOF'
MIN_SPEED=480000
MAX_SPEED=1010000
GOVERNOR=ondemand
BOOST=false
EOF
chmod 644 /etc/default/cpufrequtils
echo "[remix-mini-opt] cpufreq governor=ondemand (480-1008 MHz) => /etc/default/cpufrequtils"

# Leave a fingerprint so a flashed box can be verified without guessing.
{
    echo "# Generated at image build time by armbian/userpatches/customize-image.sh"
    dpkg-query -W -f='${Package} ${Version}\n' \
        gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-bad \
        libgudev-1.0-0 2>/dev/null
    echo "plugin: $(basename "$PLUGIN") loaded, ldd clean"
    echo "static-elements: h264parse h265parse filesrc fakesink OK"
    echo "dynamic-elements: v4l2slh264dec v4l2slh265dec (registered at runtime from /dev/media*)"
    echo "cpufreq: GOVERNOR=$(sed -n 's/^GOVERNOR=//p' /etc/default/cpufrequtils) MIN_SPEED=$(sed -n 's/^MIN_SPEED=//p' /etc/default/cpufrequtils) MAX_SPEED=$(sed -n 's/^MAX_SPEED=//p' /etc/default/cpufrequtils)"
} > /etc/remix-mini-hwdec.sha256
chmod 644 /etc/remix-mini-hwdec.sha256

echo "[remix-mini-hwdec] OK: v4l2codecs plugin ready; /usr/local/bin/remix-mini-hwdec installed"
echo "[remix-mini-hwdec] 提示：v4l2slh264dec 要等真机 cedrus 绑定、/dev/media0 出现后才注册"
echo "[remix-mini-hwdec] fingerprint => /etc/remix-mini-hwdec.sha256"
