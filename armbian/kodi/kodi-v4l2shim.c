/*
 * kodi-v4l2shim.c  (v4)
 *
 * 根因（已用 /root/repro 复现证明）：
 *   apt.undo.it 的 ffmpeg 中 h264 的 hw config 是
 *     [4] pix=drm_prime methods=0x1(HW_DEVICE_CTX) device_type=v4l2request
 *   Kodi 21.2 的 FindHWConfig() 只接受 device_type == AV_HWDEVICE_TYPE_DRM，
 *   于是认为"没有硬解通路"，不创建 hw_device_ctx；
 *   ffmpeg 随后报 "Invalid setup for format drm_prime: missing configuration"，
 *   退回软解，而软解帧又要走 Kodi 只支持 DRM_PRIME 的 get_buffer2 → get_buffer() failed。
 *
 * 本 shim：
 *   1) avcodec_get_hw_config()：在解码器真实 hw config 列表末尾追加一条
 *      (pix_fmt=DRM_PRIME, methods=HW_DEVICE_CTX, device_type=DRM)，
 *      让 Kodi 认为存在 DRM 硬解通路（仅当该解码器确实有 drm_prime 配置时）。
 *   2) av_hwdevice_ctx_create()：Kodi 请求 DRM 设备时，实际创建
 *      V4L2REQUEST 设备（不带路径，ffmpeg 自动探测 cedrus）。
 *      这样 ffmpeg 内部按真实 config[4] 匹配成功，硬解真正生效。
 */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <stdarg.h>
#include <stdint.h>
#include <libavutil/hwcontext.h>
#include <libavutil/pixfmt.h>

#define HW_METHOD_HW_DEVICE_CTX 0x01

typedef struct {
    enum AVPixelFormat pix_fmt;
    int methods;
    enum AVHWDeviceType device_type;
} HWConfig;

static void logf_(const char *fmt, ...)
{
    FILE *f = fopen("/tmp/shim.log", "a");
    if (!f)
        return;
    va_list ap;
    va_start(ap, fmt);
    vfprintf(f, fmt, ap);
    va_end(ap);
    fclose(f);
}

const HWConfig *avcodec_get_hw_config(const void *codec, int index)
{
    static const HWConfig *(*real)(const void *, int) = NULL;
    static HWConfig fake = {AV_PIX_FMT_DRM_PRIME, HW_METHOD_HW_DEVICE_CTX,
                            AV_HWDEVICE_TYPE_DRM};
    if (!real)
        real = (const HWConfig * (*)(const void *, int)) dlsym(RTLD_NEXT,
                                                              "avcodec_get_hw_config");
    const HWConfig *c = real(codec, index);
    if (index < 8)
        logf_("get_hw_config(codec=%p i=%d) -> %p pix=%d m=0x%x dt=%d\n", codec,
              index, (void *)c, c ? (int)c->pix_fmt : -1, c ? c->methods : -1,
              c ? (int)c->device_type : -1);
    if (c)
        return c;
    if (index == 0)
        return NULL;

    /* 真实列表已结束：仅对该解码器确实含 drm_prime 配置时补一条 DRM 假条目 */
    for (int i = 0; i < 16; i++) {
        const HWConfig *t = real(codec, i);
        if (!t)
            break;
        if (t->pix_fmt == AV_PIX_FMT_DRM_PRIME) {
            logf_("  -> FAKE DRM entry appended at i=%d\n", index);
            return &fake;
        }
    }
    return NULL;
}

typedef int (*create_fn)(AVBufferRef **, enum AVHWDeviceType, const char *,
                         AVDictionary *, int);

int av_hwdevice_ctx_create(AVBufferRef **ctx, enum AVHWDeviceType type,
                           const char *device, AVDictionary *opts, int flags)
{
    static create_fn real = NULL;
    if (!real)
        real = (create_fn)dlsym(RTLD_NEXT, "av_hwdevice_ctx_create");
    if (type == AV_HWDEVICE_TYPE_DRM) {
        int r = real(ctx, AV_HWDEVICE_TYPE_V4L2REQUEST, NULL, opts, flags);
        logf_("hwdevice_ctx_create: DRM->V4L2REQUEST (wanted %s) ret=%d\n",
              device ? device : "(null)", r);
        if (r == 0)
            return 0;
    }
    return real(ctx, type, device, opts, flags);
}
