// SPDX-License-Identifier: GPL-2.0-only
// PHB110 RAM calibration probe: verify IMX581/IMX709 0x0204 gain curve and rear VCM focus sweep.
#include <errno.h>
#include <fcntl.h>
#include <linux/media.h>
#include <linux/v4l2-subdev.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

#ifdef PHB110_AUX_FRONT
#define BUS_CODE MEDIA_BUS_FMT_SGRBG10_1X10
#define PIX_CODE V4L2_PIX_FMT_SGRBG10P
#define PHY "4"
#define PATH_ID "0"
#define LENS_CHIP NULL
enum { WIDTH = 2304, HEIGHT = 1728, LONG_LINES = 2200, IS_SONY_AUX = 0 };
#elif defined(PHB110_AUX_WIDE)
#define BUS_CODE MEDIA_BUS_FMT_SRGGB10_1X10
#define PIX_CODE V4L2_PIX_FMT_SRGGB10P
#define PHY "1"
#define PATH_ID "1"
#define LENS_CHIP "ak7377"
#define LENS_ADDR "0074"
enum { WIDTH = 4000, HEIGHT = 3000, LONG_LINES = 2200, IS_SONY_AUX = 1 };
#elif defined(PHB110_AUX_TELE)
#define BUS_CODE MEDIA_BUS_FMT_SRGGB10_1X10
#define PIX_CODE V4L2_PIX_FMT_SRGGB10P
#define PHY "3"
#define PATH_ID "2"
#define LENS_CHIP "dw9800s"
#define LENS_ADDR "000c"
enum { WIDTH = 3136, HEIGHT = 2352, LONG_LINES = 2200, IS_SONY_AUX = 1 };
#else
#define BUS_CODE MEDIA_BUS_FMT_SRGGB10_1X10
#define PIX_CODE V4L2_PIX_FMT_SRGGB10P
#define PHY "2"
#define PATH_ID "2"
#define LENS_CHIP "ak7377"
#define LENS_ADDR "000c"
enum { WIDTH = 4096, HEIGHT = 3072, LONG_LINES = 3400, IS_SONY_AUX = 0 };
#endif

enum { BUFS = 4, TYPE = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE };
static struct { uint8_t *base; unsigned bytes; } mem[BUFS];
static int video = -1, lens_fd = -1, streaming;
static unsigned stride, count;
static uint64_t last_us, min_delta = UINT64_MAX, max_delta, first_us;
static unsigned delivered, last_seq, gaps, over_50ms;

static void fail(const char *op) { fprintf(stderr, "%s: %s\n", op, strerror(errno)); exit(1); }
static void require(int ok, const char *what) { if (!ok) { errno = EPROTO; fail(what); } }
#define CALL(fd, op, arg) do { if (ioctl(fd, op, arg) < 0) fail(#op); } while (0)

struct entity { const char *name; unsigned id, major, minor; int fd; };

static int open_entity_by_name(int media, const char *name)
{
	struct media_entity_desc e = {0};
	for (;;) {
		e.id |= MEDIA_ENT_ID_FLAG_NEXT;
		if (ioctl(media, MEDIA_IOC_ENUM_ENTITIES, &e) < 0) {
			if (errno == EINVAL) return -1;
			return -1;
		}
		if (strcmp(e.name, name)) continue;
		char path[128], target[512];
		snprintf(path, sizeof(path), "/sys/dev/char/%u:%u", e.dev.major, e.dev.minor);
		ssize_t len = readlink(path, target, sizeof(target)-1);
		if (len < 0) return -1;
		target[len] = 0;
		const char *base = strrchr(target, '/');
		if (!base) return -1;
		snprintf(path, sizeof(path), "/dev%s", base);
		printf("lens_node %s %s\n", name, path);
		return open(path, O_RDWR);
	}
}

static void graph(int media, struct entity *nodes, unsigned n, int disconnect)
{
	struct media_entity_desc e = {0};
	for (;;) {
		e.id |= MEDIA_ENT_ID_FLAG_NEXT;
		if (ioctl(media, MEDIA_IOC_ENUM_ENTITIES, &e) < 0) {
			if (errno == EINVAL) break;
			fail("enum entities");
		}
		for (unsigned i = 0; i < n; i++) {
			if (strcmp(nodes[i].name, e.name)) continue;
			nodes[i].id = e.id;
			nodes[i].major = e.dev.major;
			nodes[i].minor = e.dev.minor;
		}
	}
	for (unsigned i = 0; i < n; i++) require(nodes[i].id && nodes[i].major, "missing entity");
	for (unsigned step = 1; step <= 2; step++) {
		unsigned i = disconnect ? 3 - step : step;
		struct media_link_desc link = {
			.source = { .entity = nodes[i].id, .index = 1, .flags = MEDIA_PAD_FL_SOURCE },
			.sink = { .entity = nodes[i+1].id, .flags = MEDIA_PAD_FL_SINK },
			.flags = disconnect ? 0 : MEDIA_LNK_FL_ENABLED,
		};
		CALL(media, MEDIA_IOC_SETUP_LINK, &link);
	}
	if (disconnect) return;
	for (unsigned i = 0; i < n; i++) {
		char path[128], target[512];
		snprintf(path, sizeof(path), "/sys/dev/char/%u:%u", nodes[i].major, nodes[i].minor);
		ssize_t len = readlink(path, target, sizeof(target)-1);
		if (len < 0) fail("sysfs");
		target[len] = 0;
		const char *base = strrchr(target, '/');
		require(base != NULL, "devnode");
		snprintf(path, sizeof(path), "/dev%s", base);
		printf("%s %s\n", nodes[i].name, path);
		nodes[i].fd = open(path, O_RDWR | O_NONBLOCK);
		if (nodes[i].fd < 0) fail("open");
		if (i == n-1) break;
		for (unsigned pad = 0; pad <= (i != 0); pad++) {
			struct v4l2_subdev_format fmt = {
				.which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = pad,
				.format = { .width = WIDTH, .height = HEIGHT, .code = BUS_CODE, .field = V4L2_FIELD_NONE },
			};
			CALL(nodes[i].fd, VIDIOC_SUBDEV_S_FMT, &fmt);
		}
	}
}

static void start(void)
{
	struct v4l2_format fmt = { .type = TYPE };
	struct v4l2_pix_format_mplane *pix = &fmt.fmt.pix_mp;
	struct v4l2_requestbuffers req = { .type = TYPE, .count = BUFS, .memory = V4L2_MEMORY_MMAP };
	int type = TYPE;
	*pix = (struct v4l2_pix_format_mplane) { .width = WIDTH, .height = HEIGHT,
		.pixelformat = PIX_CODE, .field = V4L2_FIELD_NONE, .num_planes = 1 };
	CALL(video, VIDIOC_S_FMT, &fmt);
	stride = pix->plane_fmt[0].bytesperline;
	printf("%ux%u fourcc=%08x stride=%u size=%u\n", pix->width, pix->height,
	       pix->pixelformat, stride, pix->plane_fmt[0].sizeimage);
	CALL(video, VIDIOC_REQBUFS, &req);
	count = req.count;
	for (unsigned i = 0; i < count; i++) {
		struct v4l2_plane p = {0};
		struct v4l2_buffer b = { .type = TYPE, .index = i, .length = 1,
			.memory = V4L2_MEMORY_MMAP, .m.planes = &p };
		CALL(video, VIDIOC_QUERYBUF, &b);
		mem[i].bytes = p.length;
		mem[i].base = mmap(NULL, p.length, PROT_READ | PROT_WRITE, MAP_SHARED, video, p.m.mem_offset);
		if (mem[i].base == MAP_FAILED) fail("mmap");
		CALL(video, VIDIOC_QBUF, &b);
	}
	CALL(video, VIDIOC_STREAMON, &type);
	streaming = 1;
	puts("STREAMON ok");
}

static void stop(void)
{
	int type = TYPE;
	if (lens_fd >= 0) {
		close(lens_fd);
		lens_fd = -1;
	}
	if (!streaming) return;
	streaming = 0;
	if (ioctl(video, VIDIOC_STREAMOFF, &type)) { perror("STREAMOFF"); _Exit(1); }
	puts("STREAMOFF ok");
	if (delivered > 1 && last_us > first_us)
		printf("delivery count=%u first=%u last=%u fps=%.2f gaps=%u over_50ms=%u min_ms=%.2f max_ms=%.2f\n",
		       delivered, 0, last_seq, (delivered-1)*1000000.0/(last_us-first_us),
		       gaps, over_50ms, min_delta/1000.0, max_delta/1000.0);
}

static int control(int fd, unsigned id, int value)
{
	struct v4l2_control ctrl = { .id = id, .value = value };
	if (ioctl(fd, VIDIOC_S_CTRL, &ctrl) < 0) {
		printf("ctrl %x=%d failed errno=%d\n", id, value, errno);
		return -1;
	}
	return 0;
}

struct frame_stat { double mean, sharp; unsigned p50, p90, p99, p999; };

static struct frame_stat grab_and_measure(int nframes)
{
	struct frame_stat out = {0};
	for (int i = 0; i < nframes; i++) {
		struct pollfd ready = { .fd = video, .events = POLLIN };
		struct v4l2_plane p = {0};
		struct v4l2_buffer b = { .type = TYPE, .length = 1, .memory = V4L2_MEMORY_MMAP, .m.planes = &p };
		int rc = poll(&ready, 1, 3000);
		if (rc <= 0) { printf("stalled i=%d\n", i); fail("poll"); }
		CALL(video, VIDIOC_DQBUF, &b);
		uint64_t us = (uint64_t)b.timestamp.tv_sec*1000000 + b.timestamp.tv_usec;
		if (!delivered) first_us = us;
		else if (b.sequence != last_seq + 1 || us <= last_us) gaps++;
		else {
			uint64_t d = us - last_us;
			over_50ms += d > 50000;
			if (d < min_delta) min_delta = d;
			if (d > max_delta) max_delta = d;
		}
		last_seq = b.sequence;
		last_us = us;
		delivered++;
		if (i == nframes - 1) {
			const uint8_t *data = mem[b.index].base + p.data_offset;
			unsigned hist[1024] = {0}, n = 0;
			uint64_t sum = 0, grad = 0, gn = 0;
			for (unsigned y = 0; y + 1 < HEIGHT; y += 32) {
				for (unsigned row = y; row < y + 2; row++) {
					const uint8_t *line = data + row * stride;
					for (unsigned x = 0; x + 4 <= WIDTH; x += 64) {
						const uint8_t *q = line + x * 5 / 4;
						uint8_t hi[4], lo = q[4];
						memcpy(hi, q, 4);
						int px[4];
						for (int k = 0; k < 4; k++) {
							int v = (hi[k] << 2) | ((lo >> (2*k)) & 3);
							px[k] = v;
							hist[v]++;
							sum += v;
							n++;
						}
						if (y >= HEIGHT/4 && y < HEIGHT*3/4 && x >= WIDTH/4 && x < WIDTH*3/4) {
							grad += abs(px[2] - px[0]) + abs(px[3] - px[1]);
							gn += 2;
						}
					}
				}
			}
			out.mean = (double)sum / n;
			out.sharp = gn ? (double)grad / gn : 0;
			unsigned acc = 0;
			for (unsigned v = 0; v < 1024; v++) {
				acc += hist[v];
				if (!out.p50 && acc * 1000 >= n * 500) out.p50 = v;
				if (!out.p90 && acc * 1000 >= n * 900) out.p90 = v;
				if (!out.p99 && acc * 1000 >= n * 990) out.p99 = v;
				if (!out.p999 && acc * 1000 >= n * 999) out.p999 = v;
			}
		}
		CALL(video, VIDIOC_QBUF, &b);
	}
	return out;
}

int main(int argc, char **argv)
{
	setbuf(stdout, NULL);
	if (argc == 2 && !strcmp(argv[1], "--selftest")) {
		uint8_t pack[5] = { 0, 1, 2, 255, 0xe4 };
		int px[4];
		for (int k = 0; k < 4; k++)
			px[k] = (pack[k] << 2) | ((pack[4] >> (2*k)) & 3);
		require(px[0] == 0 && px[1] == 5 && px[2] == 10 && px[3] == 1023, "RAW10 unpack");
		int grad = abs(px[2] - px[0]) + abs(px[3] - px[1]);
		require(grad == 10 + 1018, "sharpness");
		puts("PASS sparse RAW10");
		puts("PASS cal-vcm selftest");
		return 0;
	}
	if (argc != 3) return 2;
	struct entity nodes[] = { { .name = argv[2] }, { .name = "msm_csiphy" PHY },
		{ .name = "msm_csid" PATH_ID }, { .name = "msm_vfe" PATH_ID "_rdi0" },
		{ .name = "msm_vfe" PATH_ID "_video0" } };
	int media = open(argv[1], O_RDWR);
	if (media < 0) fail("open media");
	graph(media, nodes, 5, 0);
	video = nodes[4].fd;
	int sensor = nodes[0].fd;
	int errors = 0;
	atexit(stop);
	start();

	/* Set long exposure first for clear gain curve signal */
	errors |= control(sensor, V4L2_CID_EXPOSURE, LONG_LINES);
	int base_gain = 0;
#ifdef PHB110_AUX_FRONT
	base_gain = 32;
#endif
	errors |= control(sensor, V4L2_CID_ANALOGUE_GAIN, base_gain);
	struct frame_stat s0 = grab_and_measure(10);
	printf("gain_cal reg=%d mean=%.2f p50=%u p90=%u p99=%u p999=%u sharp=%.3f\n",
	       base_gain, s0.mean, s0.p50, s0.p90, s0.p99, s0.p999, s0.sharp);

	int have_unclipped = 0, best_gain = base_gain, best_dim_gain = base_gain;
	double best_score = 1e9, best_dim_mean = s0.mean;
	if (s0.p99 < 980) {
		have_unclipped = 1;
		best_score = s0.mean > 260.0 ? s0.mean - 260.0 : 260.0 - s0.mean;
		best_gain = base_gain;
	}
	int vcm_gain = base_gain;

	if (IS_SONY_AUX) {
		int regs10[] = { 256, 512, 768, 896, 960 };
		double jump_960 = 1.0;
		for (unsigned i = 0; i < 5; i++) {
			errors |= control(sensor, V4L2_CID_ANALOGUE_GAIN, regs10[i]);
			struct frame_stat s = grab_and_measure(8);
			double d0 = s0.mean > 64.2 ? (s0.mean - 64.0) : 0.0;
			double d1 = s.mean > 64.0 ? (s.mean - 64.0) : 0.0;
			double ratio = d0 > 0.2 ? d1 / d0 : 0.0;
			printf("gain_cal reg=%d mean=%.2f p50=%u p90=%u p99=%u p999=%u ratio=%.2f\n",
			       regs10[i], s.mean, s.p50, s.p90, s.p99, s.p999, ratio);
			if (s.mean > best_dim_mean) { best_dim_mean = s.mean; best_dim_gain = regs10[i]; }
			if (s.p99 < 980) {
				double score = s.mean > 260.0 ? s.mean - 260.0 : 260.0 - s.mean;
				if (!have_unclipped || score < best_score) {
					have_unclipped = 1; best_score = score; best_gain = regs10[i];
				}
			}
			if (regs10[i] == 960) jump_960 = ratio;
		}
		/* Probe 14-bit range if 960 did NOT yield a large jump */
		if (jump_960 < 5.0) {
			int regs14[] = { 4096, 8192, 12288, 15360 };
			for (unsigned i = 0; i < 4; i++) {
				errors |= control(sensor, V4L2_CID_ANALOGUE_GAIN, regs14[i]);
				struct frame_stat s = grab_and_measure(8);
				double d0 = s0.mean > 64.2 ? (s0.mean - 64.0) : 0.0;
				double d1 = s.mean > 64.0 ? (s.mean - 64.0) : 0.0;
				double ratio = d0 > 0.2 ? d1 / d0 : 0.0;
				printf("gain_cal reg=%d mean=%.2f p50=%u p90=%u p99=%u p999=%u ratio=%.2f\n",
				       regs14[i], s.mean, s.p50, s.p90, s.p99, s.p999, ratio);
				if (s.mean > best_dim_mean) { best_dim_mean = s.mean; best_dim_gain = regs14[i]; }
				if (s.p99 < 980) {
					double score = s.mean > 260.0 ? s.mean - 260.0 : 260.0 - s.mean;
					if (!have_unclipped || score < best_score) {
						have_unclipped = 1; best_score = score; best_gain = regs14[i];
					}
				}
			}
		}
		vcm_gain = have_unclipped ? best_gain : best_dim_gain;
	} else {
		int test_gain = 15360;
#ifdef PHB110_AUX_FRONT
		test_gain = 512;
#endif
		errors |= control(sensor, V4L2_CID_ANALOGUE_GAIN, test_gain);
		struct frame_stat s = grab_and_measure(8);
		printf("gain_cal reg=%d mean=%.2f p50=%u p90=%u p99=%u p999=%u sharp=%.3f\n",
		       test_gain, s.mean, s.p50, s.p90, s.p99, s.p999, s.sharp);
		if (s.mean > best_dim_mean) { best_dim_mean = s.mean; best_dim_gain = test_gain; }
		if (s.p99 < 980) {
			double score = s.mean > 260.0 ? s.mean - 260.0 : 260.0 - s.mean;
			if (!have_unclipped || score < best_score) {
				have_unclipped = 1; best_score = score; best_gain = test_gain;
			}
		}
		if (test_gain == 15360 && s.p99 >= 980)
			vcm_gain = s0.mean >= 100.0 ? base_gain : 4096;
		else
			vcm_gain = have_unclipped ? best_gain : best_dim_gain;
	}

	const char *lens_chip = LENS_CHIP;
	if (lens_chip != NULL) {
		errors |= control(sensor, V4L2_CID_ANALOGUE_GAIN, vcm_gain);
		printf("vcm_gain=%d\n", vcm_gain);
		char lens_name[64];
		const char *sp = strchr(argv[2], ' ');
		const char *dash = sp ? strchr(sp + 1, '-') : NULL;
		if (!sp || !dash || (size_t)(dash - (sp + 1)) > 8) {
			printf("vcm_bus_parse failed for %s\n", argv[2]);
			errors |= 1;
		} else {
#ifdef LENS_ADDR
			snprintf(lens_name, sizeof(lens_name), "%s %.*s-" LENS_ADDR,
				 lens_chip, (int)(dash - (sp + 1)), sp + 1);
#else
			snprintf(lens_name, sizeof(lens_name), "%s", lens_chip);
#endif
			lens_fd = open_entity_by_name(media, lens_name);
			if (lens_fd < 0) {
				printf("vcm_open %s failed errno=%d\n", lens_name, errno);
				errors |= 1;
			} else {
				printf("vcm_open %s ok\n", lens_name);
				int fpos[] = { 0, 128, 256, 384, 512, 640, 768, 896, 1023 };
				for (unsigned i = 0; i < 9; i++) {
					int rc = control(lens_fd, V4L2_CID_FOCUS_ABSOLUTE, fpos[i]);
					struct frame_stat s = grab_and_measure(6);
					printf("vcm_sweep lens=%s pos=%d rc=%d mean=%.2f sharp=%.3f\n",
					       lens_name, fpos[i], rc, s.mean, s.sharp);
					if (rc) errors |= 1;
				}
				close(lens_fd);
				lens_fd = -1;
				printf("vcm_close %s ok\n", lens_name);
			}
		}
	}

	stop();
	for (unsigned i = 0; i < 5; i++) nodes[i].id = 0;
	graph(media, nodes, 5, 1);
	for (unsigned i = 0; i < 5; i++) close(nodes[i].fd);
	close(media);
	return errors ? 1 : 0;
}
