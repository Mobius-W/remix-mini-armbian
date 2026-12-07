/* kodi_repro.c — 复现 Kodi CDVDVideoCodecDRMPRIME 的开流方式，看 ffmpeg 到底为何失败 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <libavformat/avformat.h>
#include <libavcodec/avcodec.h>
#include <libavutil/imgutils.h>
#include <libavutil/opt.h>

static enum AVPixelFormat gfmt(struct AVCodecContext *c, const enum AVPixelFormat *fmts)
{
    for (int i = 0; fmts[i] != AV_PIX_FMT_NONE; i++)
    {
        fprintf(stderr, "[get_format] candidate %d: %s\n", i, av_get_pix_fmt_name(fmts[i]));
        if (fmts[i] == AV_PIX_FMT_DRM_PRIME)
        {
            fprintf(stderr, "[get_format] -> choosing DRM_PRIME\n");
            return fmts[i];
        }
    }
    fprintf(stderr, "[get_format] -> no DRM_PRIME, choosing first\n");
    return fmts[0];
}

static enum AVPixelFormat gfmt_sw(struct AVCodecContext *c, const enum AVPixelFormat *fmts)
{
    for (int i = 0; fmts[i] != AV_PIX_FMT_NONE; i++)
        if (fmts[i] == AV_PIX_FMT_YUV420P)
        {
            fprintf(stderr, "[get_format-sw] choosing YUV420P\n");
            return fmts[i];
        }
    return fmts[0];
}

int main(int argc, char **argv)
{
    const char *path = argc > 1 ? argv[1] : "/root/test720.mp4";
    const char *mode = argc > 2 ? argv[2] : "prime";   /* prime | sw */
    int with_dev = argc > 3 ? atoi(argv[3]) : 0;       /* 1 = 先建 DRM hwdevice */

    av_log_set_level(AV_LOG_VERBOSE);
    AVFormatContext *fc = NULL;
    if (avformat_open_input(&fc, path, NULL, NULL) < 0) return 1;
    avformat_find_stream_info(fc, NULL);
    int vs = av_find_best_stream(fc, AVMEDIA_TYPE_VIDEO, -1, -1, NULL, 0);
    if (vs < 0) return 1;

    const AVCodec *codec = avcodec_find_decoder(fc->streams[vs]->codecpar->codec_id);
    AVCodecContext *cc = avcodec_alloc_context3(codec);
    avcodec_parameters_to_context(cc, fc->streams[vs]->codecpar);

    fprintf(stderr, "=== hw configs of %s ===\n", codec->name);
    const AVCodecHWConfig *cfg;
    for (int i = 0; (cfg = avcodec_get_hw_config(codec, i)); i++)
        fprintf(stderr, "  [%d] pix=%s methods=0x%x device_type=%s\n", i,
                av_get_pix_fmt_name(cfg->pix_fmt), cfg->methods,
                av_hwdevice_get_type_name(cfg->device_type));

    if (with_dev)
    {
        int r = av_hwdevice_ctx_create(&cc->hw_device_ctx, AV_HWDEVICE_TYPE_DRM,
                                       "/dev/dri/renderD128", NULL, 0);
        fprintf(stderr, "=== DRM device create ret=%d ===\n", r);
    }

    if (!strcmp(mode, "prime"))
    {
        cc->pix_fmt = AV_PIX_FMT_DRM_PRIME;
        cc->get_format = gfmt;
    }
    else
        cc->get_format = gfmt_sw;

    cc->thread_count = 0;
    int r = avcodec_open2(cc, codec, NULL);
    fprintf(stderr, "=== avcodec_open2 ret=%d, active_thread_type=0x%x, threads=%d ===\n",
            r, cc->active_thread_type, cc->thread_count);
    if (r < 0) return 1;

    AVPacket *pkt = av_packet_alloc();
    AVFrame *fr = av_frame_alloc();
    int nb = 0, errs = 0;
    while (av_read_frame(fc, pkt) >= 0 && nb < 30)
    {
        if (pkt->stream_index != vs) { av_packet_unref(pkt); continue; }
        r = avcodec_send_packet(cc, pkt);
        if (r < 0)
        {
            fprintf(stderr, "send_packet -> %d (%s)\n", r, av_err2str(r));
            errs++;
        }
        av_packet_unref(pkt);
        while ((r = avcodec_receive_frame(cc, fr)) >= 0)
        {
            if (nb == 0)
                fprintf(stderr, "frame 0: pix_fmt=%s %dx%d\n",
                        av_get_pix_fmt_name(fr->format), fr->width, fr->height);
            nb++;
            av_frame_unref(fr);
        }
        if (nb >= 15) break;
    }
    fprintf(stderr, "=== decoded=%d send_errors=%d ===\n", nb, errs);
    avcodec_free_context(&cc);
    avformat_close_input(&fc);
    return 0;
}
