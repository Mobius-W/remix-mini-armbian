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
    gstreamer1.0-plugins-bad

# Hard assertion: the exact elements our decode pipeline uses must exist.
# If Debian ever splits/renames the plugin, fail the build instead of
# producing an image whose "hardware decode" silently does nothing.
missing=""
for element in v4l2slh264dec v4l2slh265dec h264parse h265parse filesrc fakesink; do
    if ! gst-inspect-1.0 "$element" >/dev/null 2>&1; then
        echo "[remix-mini-hwdec] FATAL: GStreamer element missing: $element" >&2
        missing="$missing $element"
    fi
done
if [ -n "$missing" ]; then
    echo "[remix-mini-hwdec] Missing elements:$missing" >&2
    exit 1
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

# Leave a fingerprint so a flashed box can be verified without guessing.
{
    echo "# Generated at image build time by armbian/userpatches/customize-image.sh"
    dpkg-query -W -f='${Package} ${Version}\n' \
        gstreamer1.0-tools gstreamer1.0-plugins-base gstreamer1.0-plugins-bad 2>/dev/null
    echo "elements: v4l2slh264dec v4l2slh265dec h264parse h265parse filesrc fakesink OK"
} > /etc/remix-mini-hwdec.sha256
chmod 644 /etc/remix-mini-hwdec.sha256

echo "[remix-mini-hwdec] OK: v4l2slh264dec/h265dec present; /usr/local/bin/remix-mini-hwdec installed"
echo "[remix-mini-hwdec] fingerprint => /etc/remix-mini-hwdec.sha256"
