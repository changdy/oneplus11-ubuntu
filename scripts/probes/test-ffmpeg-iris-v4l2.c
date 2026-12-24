/*
 * ASan/UBSan unit test for FFmpeg qcom-iris single-plane NV12/NV21/YUV420P buffer copy.
 * Compiled against the real function extracted from patched (or unpatched) v4l2_buffers.c.
 */
#include <assert.h>
#include <linux/videodev2.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define AVERROR(e) (-(e))
#define EINVAL 22
#define FFMIN(a, b) ((a) < (b) ? (a) : (b))
#define FFMAX(a, b) ((a) > (b) ? (a) : (b))
#define FFABS(a) ((a) >= 0 ? (a) : (-(a)))
#define FFALIGN(x, a) (((x) + (a) - 1) & ~((a) - 1))
#define AV_CEIL_RSHIFT(a, b) (-((-(a)) >> (b)))

enum AVPixelFormat {
    AV_PIX_FMT_NV12 = 1,
    AV_PIX_FMT_NV21 = 2,
    AV_PIX_FMT_YUV420P = 3,
};

typedef struct AVBufferRef {
    uint8_t *data;
    size_t size;
} AVBufferRef;

typedef struct AVFrame {
    int format;
    int width;
    int height;
    uint8_t *data[4];
    int linesize[4];
    AVBufferRef *buf[4];
} AVFrame;

typedef struct AVComponentDescriptor {
    int plane;
} AVComponentDescriptor;

typedef struct AVPixFmtDescriptor {
    int nb_components;
    int log2_chroma_w;
    int log2_chroma_h;
    AVComponentDescriptor comp[4];
} AVPixFmtDescriptor;

static const AVPixFmtDescriptor DESC_NV12 = {
    .nb_components = 3, .log2_chroma_w = 1, .log2_chroma_h = 1,
    .comp = { {0}, {1}, {1} }
};
static const AVPixFmtDescriptor DESC_YUV420P = {
    .nb_components = 3, .log2_chroma_w = 1, .log2_chroma_h = 1,
    .comp = { {0}, {1}, {2} }
};

static const AVPixFmtDescriptor *av_pix_fmt_desc_get(int fmt)
{
    if (fmt == AV_PIX_FMT_NV12 || fmt == AV_PIX_FMT_NV21)
        return &DESC_NV12;
    if (fmt == AV_PIX_FMT_YUV420P)
        return &DESC_YUV420P;
    return NULL;
}

typedef struct V4L2Context {
    struct v4l2_format format;
    enum v4l2_buf_type type;
} V4L2Context;

struct V4L2Plane_info {
    void *mm_addr;
    size_t length;
    int bytesperline;
};

typedef struct V4L2Buffer {
    V4L2Context *context;
    struct v4l2_buffer buf;
    struct v4l2_plane planes[VIDEO_MAX_PLANES];
    struct V4L2Plane_info plane_info[VIDEO_MAX_PLANES];
    int num_planes;
} V4L2Buffer;

static int v4l2_bufref_to_buf(V4L2Buffer *out, int plane, const uint8_t *data, int size, int offset)
{
    unsigned int bytesused, length;
    if (plane >= out->num_planes)
        return AVERROR(EINVAL);
    length = (unsigned int)out->plane_info[plane].length;
    bytesused = FFMIN((unsigned int)(size + offset), length);
    memcpy((uint8_t *)out->plane_info[plane].mm_addr + offset, data,
           FFMIN((unsigned int)size, length - (unsigned int)offset));
    if (V4L2_TYPE_IS_MULTIPLANAR(out->buf.type)) {
        out->planes[plane].bytesused = bytesused;
        out->planes[plane].length = length;
    } else {
        out->buf.bytesused = bytesused;
        out->buf.length = length;
    }
    return 0;
}

/* Included from extracted real v4l2_buffers.c functions. */
#include "v4l2_swframe_impl.inc"

static uint8_t pat(int plane, int y, int x)
{
    return (uint8_t)((plane * 53 + y * 13 + x * 7 + 19) & 0xff);
}

static void test_nv12_family(int fmt, const char *name, int w, int h, int src_ls,
                             int fmt_w, int fmt_h, int dst_bpl, int negative_ls)
{
    int uv_h = AV_CEIL_RSHIFT(h, 1);
    int dst_uv_h = AV_CEIL_RSHIFT(fmt_h, 1);
    int abs_ls = src_ls;
    uint8_t *y_alloc = malloc((size_t)abs_ls * h);
    uint8_t *uv_alloc = malloc((size_t)abs_ls * uv_h);
    assert(y_alloc && uv_alloc);

    /* Fill source tightly so any overread immediately trips ASan redzone. */
    for (int y = 0; y < h; y++) {
        uint8_t *row = negative_ls ? (y_alloc + (size_t)(h - 1 - y) * abs_ls)
                                   : (y_alloc + (size_t)y * abs_ls);
        for (int x = 0; x < w; x++)
            row[x] = pat(0, y, x);
        for (int x = w; x < abs_ls; x++)
            row[x] = 0xCC;
    }
    for (int y = 0; y < uv_h; y++) {
        uint8_t *row = negative_ls ? (uv_alloc + (size_t)(uv_h - 1 - y) * abs_ls)
                                   : (uv_alloc + (size_t)y * abs_ls);
        for (int x = 0; x < FFALIGN(w, 2); x++)
            row[x] = pat(1, y, x);
        for (int x = FFALIGN(w, 2); x < abs_ls; x++)
            row[x] = 0xDD;
    }

    AVFrame frame = {0};
    frame.format = fmt;
    frame.width = w;
    frame.height = h;
    frame.data[0] = negative_ls ? (y_alloc + (size_t)(h - 1) * abs_ls) : y_alloc;
    frame.data[1] = negative_ls ? (uv_alloc + (size_t)(uv_h - 1) * abs_ls) : uv_alloc;
    frame.linesize[0] = negative_ls ? -abs_ls : abs_ls;
    frame.linesize[1] = negative_ls ? -abs_ls : abs_ls;

    size_t dst_len = (size_t)dst_bpl * (fmt_h + dst_uv_h);
    uint8_t *dst = malloc(dst_len);
    assert(dst);
    memset(dst, 0xA5, dst_len);

    V4L2Context ctx = {0};
    ctx.type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE;
    ctx.format.type = ctx.type;
    ctx.format.fmt.pix_mp.pixelformat = (fmt == AV_PIX_FMT_NV12) ? V4L2_PIX_FMT_NV12 : V4L2_PIX_FMT_NV21;
    ctx.format.fmt.pix_mp.width = (uint32_t)fmt_w;
    ctx.format.fmt.pix_mp.height = (uint32_t)fmt_h;
    ctx.format.fmt.pix_mp.plane_fmt[0].bytesperline = (uint32_t)dst_bpl;
    ctx.format.fmt.pix_mp.plane_fmt[0].sizeimage = (uint32_t)dst_len;

    V4L2Buffer out = {0};
    out.context = &ctx;
    out.buf.type = ctx.type;
    out.num_planes = 1;
    out.plane_info[0].mm_addr = dst;
    out.plane_info[0].length = dst_len;
    out.plane_info[0].bytesperline = dst_bpl;

    int ret = v4l2_buffer_swframe_to_buf(&frame, &out);
    assert(ret == 0);
    assert(out.planes[0].bytesused == dst_len);

    /* Verify Y plane pixels and 0x00 padding */
    for (int y = 0; y < fmt_h; y++) {
        for (int x = 0; x < dst_bpl; x++) {
            uint8_t got = dst[(size_t)y * dst_bpl + x];
            uint8_t exp = (y < h && x < w) ? pat(0, y, x) : 0x00;
            if (got != exp) {
                fprintf(stderr, "FAIL %s Y(%d,%d): got=0x%02x exp=0x%02x\n", name, x, y, got, exp);
                exit(1);
            }
        }
    }
    /* Verify UV plane offset = dst_bpl * fmt_h, pixels, and 0x80 padding */
    size_t uv_off = (size_t)dst_bpl * fmt_h;
    for (int y = 0; y < dst_uv_h; y++) {
        for (int x = 0; x < dst_bpl; x++) {
            uint8_t got = dst[uv_off + (size_t)y * dst_bpl + x];
            uint8_t exp = (y < uv_h && x < FFALIGN(w, 2)) ? pat(1, y, x) : 0x80;
            if (got != exp) {
                fprintf(stderr, "FAIL %s UV(%d,%d): got=0x%02x exp=0x%02x\n", name, x, y, got, exp);
                exit(1);
            }
        }
    }

    free(dst);
    free(y_alloc);
    free(uv_alloc);
    printf("PASS %s (%dx%d ls=%s%d -> %dx%d bpl=%d)\n",
           name, w, h, negative_ls ? "-" : "", abs_ls, fmt_w, fmt_h, dst_bpl);
}

static void test_yuv420p(int w, int h, int fmt_w, int fmt_h, int dst_bpl)
{
    int uv_h = AV_CEIL_RSHIFT(h, 1);
    int uv_w = AV_CEIL_RSHIFT(w, 1);
    int dst_uv_h = AV_CEIL_RSHIFT(fmt_h, 1);
    int dst_uv_bpl = dst_bpl >> 1;

    uint8_t *y_buf = malloc((size_t)w * h);
    uint8_t *u_buf = malloc((size_t)uv_w * uv_h);
    uint8_t *v_buf = malloc((size_t)uv_w * uv_h);
    assert(y_buf && u_buf && v_buf);
    for (int y = 0; y < h; y++)
        for (int x = 0; x < w; x++)
            y_buf[(size_t)y * w + x] = pat(0, y, x);
    for (int y = 0; y < uv_h; y++)
        for (int x = 0; x < uv_w; x++) {
            u_buf[(size_t)y * uv_w + x] = pat(1, y, x);
            v_buf[(size_t)y * uv_w + x] = pat(2, y, x);
        }

    AVFrame frame = {0};
    frame.format = AV_PIX_FMT_YUV420P;
    frame.width = w;
    frame.height = h;
    frame.data[0] = y_buf; frame.linesize[0] = w;
    frame.data[1] = u_buf; frame.linesize[1] = uv_w;
    frame.data[2] = v_buf; frame.linesize[2] = uv_w;

    size_t u_off = (size_t)dst_bpl * fmt_h;
    size_t v_off = u_off + (size_t)dst_uv_bpl * dst_uv_h;
    size_t dst_len = v_off + (size_t)dst_uv_bpl * dst_uv_h;
    uint8_t *dst = malloc(dst_len);
    assert(dst);
    memset(dst, 0xA5, dst_len);

    V4L2Context ctx = {0};
    ctx.type = V4L2_BUF_TYPE_VIDEO_OUTPUT_MPLANE;
    ctx.format.type = ctx.type;
    ctx.format.fmt.pix_mp.pixelformat = V4L2_PIX_FMT_YUV420;
    ctx.format.fmt.pix_mp.width = (uint32_t)fmt_w;
    ctx.format.fmt.pix_mp.height = (uint32_t)fmt_h;

    V4L2Buffer out = {0};
    out.context = &ctx;
    out.buf.type = ctx.type;
    out.num_planes = 1;
    out.plane_info[0].mm_addr = dst;
    out.plane_info[0].length = dst_len;
    out.plane_info[0].bytesperline = dst_bpl;

    assert(v4l2_buffer_swframe_to_buf(&frame, &out) == 0);
    assert(out.planes[0].bytesused == dst_len);

    for (int y = 0; y < fmt_h; y++)
        for (int x = 0; x < dst_bpl; x++)
            assert(dst[(size_t)y * dst_bpl + x] == ((y < h && x < w) ? pat(0, y, x) : 0x00));
    for (int y = 0; y < dst_uv_h; y++)
        for (int x = 0; x < dst_uv_bpl; x++) {
            assert(dst[u_off + (size_t)y * dst_uv_bpl + x] == ((y < uv_h && x < uv_w) ? pat(1, y, x) : 0x80));
            assert(dst[v_off + (size_t)y * dst_uv_bpl + x] == ((y < uv_h && x < uv_w) ? pat(2, y, x) : 0x80));
        }

    free(dst); free(y_buf); free(u_buf); free(v_buf);
    printf("PASS YUV420P (%dx%d -> %dx%d bpl=%d)\n", w, h, fmt_w, fmt_h, dst_bpl);
}

int main(void)
{
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-720p",     1280,  720, 1280, 1280,  736, 1280, 0);
    test_nv12_family(AV_PIX_FMT_NV21, "NV21-720p",     1280,  720, 1280, 1280,  736, 1280, 0);
    test_yuv420p(                                      1280,  720,       1280,  736, 1280);
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-1080p",    1920, 1080, 1920, 1920, 1088, 1920, 0);
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-portrait", 1080, 1920, 1080, 1088, 1920, 1088, 0);
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-w854",      854,  480,  854,  896,  480,  896, 0);
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-4k",       3840, 2160, 3840, 3840, 2176, 3840, 0);
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-aligned",  1280,  736, 1280, 1280,  736, 1280, 0);
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-neg-ls",   1280,  720, 1280, 1280,  736, 1280, 1);
    test_nv12_family(AV_PIX_FMT_NV12, "NV12-srcpad",   1280,  720, 1344, 1280,  736, 1280, 0);
    printf("ALL ASAN/UBSAN CASES PASSED\n");
    return 0;
}
