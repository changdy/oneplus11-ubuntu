// SPDX-License-Identifier: GPL-2.0-only
// One still per camera, RAM only, USB only. Standalone photo build.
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
#elif defined(PHB110_SALAMI_MODE)
#define BUS_CODE MEDIA_BUS_FMT_SRGGB10_1X10
#define PIX_CODE V4L2_PIX_FMT_SRGGB10P
#else
#define BUS_CODE MEDIA_BUS_FMT_SBGGR10_1X10
#define PIX_CODE V4L2_PIX_FMT_SBGGR10P
#endif

#if defined(PHB110_AUX_FRONT)
#define PHY "4"
#define PATH_ID "0"
enum { WIDTH = 2304, HEIGHT = 1728, LONG_LINES = 2200 };
#elif defined(PHB110_AUX_WIDE)
#define PHY "1"
#define PATH_ID "1"
enum { WIDTH = 4000, HEIGHT = 3000, LONG_LINES = 2200 };
#elif defined(PHB110_AUX_TELE)
#define PHY "3"
#define PATH_ID "2"
enum { WIDTH = 3136, HEIGHT = 2352, LONG_LINES = 2200 };
#else
#define PHY "2"
#define PATH_ID "2"
enum { WIDTH = 4096, HEIGHT = 3072, LONG_LINES = 3400 };
#endif
enum { BUFS = 4, TYPE = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE };
static struct { uint8_t *base; unsigned bytes; } mem[BUFS];
static int video = -1, lens_fd = -1, streaming;
static unsigned stride, count;
static unsigned delivered, first_seq, last_seq, gaps;
static uint64_t first_us, last_us;
static uint64_t poll_us, dequeue_us, sample_us, queue_us, min_delta = UINT64_MAX, max_delta;
static unsigned sparse, stage_frames, over_50ms, every_frame, measured, repeats;
static uint64_t previous_sum, previous_diff;
static const char *phase;

static void stop(void)
{
	int type = TYPE;
	if (lens_fd >= 0) {
		close(lens_fd);
		lens_fd = -1;
	}
	if (streaming) {
		streaming = 0;
		if (ioctl(video, VIDIOC_STREAMOFF, &type)) {
			perror("STREAMOFF");
			_Exit(1);
		}
		puts("STREAMOFF ok");
		if (stage_frames)
			printf("intervals_over_50ms=%u buffers=%u\n", over_50ms, count);
		if (every_frame)
			printf("sampled_frames=%u adjacent_equal_stats=%u\n", measured, repeats);
		if (delivered > 1 && last_us > first_us)
			printf("delivery count=%u first=%u last=%u elapsed_us=%llu fps=%.2f gaps=%u\n",
			       delivered, first_seq, last_seq, (unsigned long long)(last_us-first_us),
			       (delivered-1)*1000000.0/(last_us-first_us), gaps);
		if (delivered > 1)
			printf("timing_us total_poll=%llu dequeue=%llu sample=%llu requeue=%llu min_interval=%llu max_interval=%llu\n",
			       (unsigned long long)poll_us, (unsigned long long)dequeue_us,
			       (unsigned long long)sample_us, (unsigned long long)queue_us,
			       (unsigned long long)min_delta, (unsigned long long)max_delta);
	}
}

static void fail(const char *op)
{
	fprintf(stderr, "%s: %s: %s\n", phase, op, strerror(errno));
	exit(1);
}

static void require(int valid, const char *what)
{
	if (!valid) {
		errno = EPROTO;
		fail(what);
	}
}

#define CALL(fd, op, arg) do { if (ioctl(fd, op, arg) < 0) fail(#op); } while (0)

struct entity { const char *name; unsigned id, major, minor; int fd; };

static void graph(int media, struct entity *nodes, unsigned n, int disconnect)
{
	struct media_entity_desc e = {0};
	for (;;) {
		e.id |= MEDIA_ENT_ID_FLAG_NEXT;
		if (ioctl(media, MEDIA_IOC_ENUM_ENTITIES, &e) < 0) {
			if (errno == EINVAL)
				break;
			fail("enum entities");
		}
		for (unsigned i = 0; i < n; i++) {
			if (strcmp(nodes[i].name, e.name))
				continue;
			require(!nodes[i].id, "duplicate entity");
			nodes[i].id = e.id;
			nodes[i].major = e.dev.major;
			nodes[i].minor = e.dev.minor;
		}
	}
	for (unsigned i = 0; i < n; i++) {
		phase = nodes[i].name;
		require(nodes[i].id && nodes[i].major, "missing entity");
	}
	// Sensor -> PHY and RDI -> video are immutable and already enabled.
	for (unsigned step = 1; step <= 2; step++) {
		unsigned i = disconnect ? 3 - step : step;
		struct media_link_desc link = {
			.source = { .entity = nodes[i].id, .index = 1, .flags = MEDIA_PAD_FL_SOURCE },
			.sink = { .entity = nodes[i+1].id, .flags = MEDIA_PAD_FL_SINK },
			.flags = disconnect ? 0 : MEDIA_LNK_FL_ENABLED,
		};
		phase = nodes[i].name;
		CALL(media, MEDIA_IOC_SETUP_LINK, &link);
	}
	if (disconnect)
		return;
	for (unsigned i = 0; i < n; i++) {
		char path[128], target[512];
		phase = nodes[i].name;
		snprintf(path, sizeof(path), "/sys/dev/char/%u:%u", nodes[i].major, nodes[i].minor);
		ssize_t len = readlink(path, target, sizeof(target)-1);
		if (len < 0)
			fail("sysfs");
		target[len] = 0;
		const char *base = strrchr(target, '/');
		require(base && strlen(base) < 80, "devnode");
		snprintf(path, sizeof(path), "/dev%s", base);
		printf("%s %s\n", phase, path);
		nodes[i].fd = open(path, O_RDWR | O_NONBLOCK);
		if (nodes[i].fd < 0)
			fail("open");
		if (i == n-1)
			break;
		for (unsigned pad = 0; pad <= (i != 0); pad++) {
			struct v4l2_subdev_format fmt = {
				.which = V4L2_SUBDEV_FORMAT_ACTIVE, .pad = pad,
				.format = { .width = WIDTH, .height = HEIGHT,
					.code = BUS_CODE, .field = V4L2_FIELD_NONE },
			};
			CALL(nodes[i].fd, VIDIOC_SUBDEV_S_FMT, &fmt);
			printf("pad=%u %ux%u code=%04x\n", pad, fmt.format.width,
			       fmt.format.height, fmt.format.code);
			require(fmt.format.width == WIDTH && fmt.format.height == HEIGHT &&
				fmt.format.code == BUS_CODE, "unexpected mbus");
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
	require(pix->num_planes == 1 && pix->pixelformat == PIX_CODE &&
		pix->width == WIDTH && pix->height == HEIGHT && stride >= WIDTH*5/4 &&
		stride <= WIDTH*2 && pix->plane_fmt[0].sizeimage >= stride*HEIGHT, "bad layout");
	CALL(video, VIDIOC_REQBUFS, &req);
	count = req.count;
	require(count >= 3 && count <= BUFS, "buffer count");
	for (unsigned i = 0; i < count; i++) {
		struct v4l2_plane p = {0};
		struct v4l2_buffer b = { .type = TYPE, .index = i, .length = 1,
			.memory = V4L2_MEMORY_MMAP, .m.planes = &p };
		CALL(video, VIDIOC_QUERYBUF, &b);
		require(p.length >= stride*HEIGHT, "short plane");
		mem[i].bytes = p.length;
		mem[i].base = mmap(NULL, p.length, PROT_READ | PROT_WRITE,
				   MAP_SHARED, video, p.m.mem_offset);
		if (mem[i].base == MAP_FAILED)
			fail("mmap");
		CALL(video, VIDIOC_QBUF, &b);
	}
	CALL(video, VIDIOC_STREAMON, &type);
	streaming = 1;
	puts("STREAMON ok");
}

struct stats { unsigned hist[1024], n; uint64_t sum, diff; };

static unsigned quantile(const struct stats *s, unsigned thousandths)
{
	uint64_t accumulated = 0;
	for (unsigned i = 0; i < 1024; i++) {
		accumulated += s->hist[i];
		if (accumulated * 1000 >= (uint64_t)s->n * thousandths)
			return i;
	}
	return 1023;
}

static void measure(const uint8_t *data, unsigned pitch, unsigned width, unsigned height,
		    struct stats *s)
{
	// Sample both Bayer rows and both column parities. Compare same-colour neighbours.
	for (unsigned y = 0; y + 1 < height; y += sparse ? 64 : 8) {
		for (unsigned row = y; row < y + 2; row++) {
			const uint8_t *line = data + row*pitch;
			for (unsigned x = 0; x + 4 <= width; x += sparse ? 128 : 16) {
				const uint8_t *p = line + x*5/4;
				/* One read of the four high bytes and one of the packed
				 * low bits. Avoid revisiting uncached DMA memory. */
				uint8_t high[4], low = p[4];
				int pixels[4];
				memcpy(high, p, sizeof(high));
				for (unsigned i = 0; i < 4; i++) {
					int v = (high[i] << 2) | ((low >> (2*i)) & 3);
					pixels[i] = v;
					s->n++;
					s->sum += v;
					s->hist[v]++;
					if (i >= 2)
						s->diff += abs(v - pixels[i-2]);
				}
			}
		}
	}
}

static int control(int fd, unsigned id, int value)
{
	struct v4l2_control ctrl = { .id = id, .value = value };
	if (ioctl(fd, VIDIOC_S_CTRL, &ctrl) < 0) {
		printf("ctrl %x=%d failed errno=%d\n", id, value, errno);
		return -1;
	}
	printf("ctrl %x=%d ok\n", id, ctrl.value);
	return 0;
}

static uint64_t now_us(void)
{
	struct timespec t;
	if (clock_gettime(CLOCK_MONOTONIC, &t))
		fail("clock_gettime");
	return (uint64_t)t.tv_sec*1000000 + t.tv_nsec/1000;
}


#if defined(PHB110_AUX_FRONT)
#define LENS "s5k3p9"
#define LENS_CHIP NULL
enum { PERIOD = 910, BASE_GAIN = 32 };
#elif defined(PHB110_AUX_WIDE)
#define LENS "imx581"
#define LENS_CHIP "ak7377"
#define LENS_ADDR "0074"
enum { PERIOD = 1108, BASE_GAIN = 0 };
#elif defined(PHB110_AUX_TELE)
#define LENS "imx709"
#define LENS_CHIP "dw9800s"
#define LENS_ADDR "000c"
enum { PERIOD = 732, BASE_GAIN = 0 };
#else
#define LENS "imx890"
#define LENS_CHIP "ak7377"
#define LENS_ADDR "000c"
enum { PERIOD = 1036, BASE_GAIN = 128 };
#endif
#define PHOTO "/run/evidence/" LENS ".raw"
static unsigned last_peak, last_mid, last_p90;
static void save_one(const uint8_t *data, unsigned pitch, unsigned height, unsigned used)
{
    require(used <= pitch && pitch <= WIDTH*2 && height <= HEIGHT, "photo bounds");
    int fd = open("/run/" LENS ".part",O_CREAT|O_EXCL|O_WRONLY,0600);
    if (fd < 0) fail("private tmpfs");
    uint8_t *copy = calloc(height, pitch);
    require(copy != NULL, "tmpfs staging");
    for(unsigned y=0;y<height;++y)
        memcpy(copy+y*pitch,data+y*pitch,used);
    unsigned size = pitch*height;
    for(unsigned off=0;off<size;) {
        ssize_t n=write(fd,copy+off,size-off);
        if(n <= 0) fail("save frame");
        off+=n;
    }
    free(copy);
    if (close(fd) || rename("/run/" LENS ".part",PHOTO)) fail("publish");
    printf("still=%s bytes=%u stride=%u active=%u\n",LENS,size,pitch,used);
}
static int clamp(int n,int lo,int hi) { return n<lo?lo:n>hi?hi:n; }
static void meter(int *lines, int *gain)
{
    double scale = 680.0 / clamp((int)last_peak-64, 1, 959);
    double midscale = 210.0 / clamp((int)last_mid-64, 1, 959);
    double highscale = 460.0 / clamp((int)last_p90-64, 1, 959);
    if (midscale < scale) scale=midscale;
    if (highscale < scale) scale=highscale;
    if (last_peak >= 1000) {
        if (last_p90 >= 995) scale = .12;
        else if (last_mid >= 350) scale = .35;
        else if (last_p90 >= 750) scale = .55;
        else scale = .86;
    } else if (last_mid < 96 && last_p90 < 210 && scale < 1.3) scale=1.3;
    double g;
#if defined(PHB110_AUX_FRONT)
    g = *gain / 32.0;
#elif defined(PHB110_AUX_WIDE)
    g = 1024.0 / (1024 - *gain);
#else
    g = 16384.0 / (16384 - *gain);
#endif
    int maxlines = PERIOD * 3;
    double requested = (*lines) * g * scale;
    *lines = clamp((int)requested, 100, maxlines) & ~1;
    if (*lines >= PERIOD) {
        *lines = (*lines / PERIOD) * PERIOD;
        g = requested / (*lines);
    } else {
        g = 1.0;
    }
    if (g < 1.0) g = 1.0;
#if defined(PHB110_AUX_FRONT)
    *gain = clamp((int)(32.0 * g + 0.5), 32, 512);
#elif defined(PHB110_AUX_WIDE)
    *gain = clamp((int)(1024.0 - 1024.0 / g + 0.5), 0, 960);
#elif defined(PHB110_AUX_TELE)
    *gain = clamp((int)(16384.0 - 16384.0 / g + 0.5), 0, 15360);
#else
    *gain = clamp((int)(16384.0 - 16384.0 / g + 0.5), 128, 15360);
#endif
}

static double measure_sharpness(const uint8_t *data, unsigned pitch, unsigned width, unsigned height)
{
	uint64_t grad = 0, gn = 0;
	for (unsigned y = height / 4; y + 1 < height * 3 / 4; y += 16) {
		const uint8_t *line = data + y * pitch;
		for (unsigned x = width / 4; x + 4 <= width * 3 / 4; x += 32) {
			const uint8_t *q = line + x * 5 / 4;
			uint8_t hi[4], lo = q[4];
			int px[4];
			memcpy(hi, q, 4);
			for (int k = 0; k < 4; k++)
				px[k] = (hi[k] << 2) | ((lo >> (2 * k)) & 3);
			grad += abs(px[2] - px[0]) + abs(px[3] - px[1]);
			gn += 2;
		}
	}
	return gn ? (double)grad / gn : 0.0;
}

#ifdef LENS_ADDR
static int open_entity_by_name(int media, const char *name)
{
	struct media_entity_desc e = {0};
	for (;;) {
		e.id |= MEDIA_ENT_ID_FLAG_NEXT;
		if (ioctl(media, MEDIA_IOC_ENUM_ENTITIES, &e) < 0)
			return -1;
		if (strcmp(e.name, name))
			continue;
		char path[128], target[512];
		snprintf(path, sizeof(path), "/sys/dev/char/%u:%u", e.dev.major, e.dev.minor);
		ssize_t len = readlink(path, target, sizeof(target) - 1);
		if (len < 0)
			return -1;
		target[len] = 0;
		const char *base = strrchr(target, '/');
		if (!base)
			return -1;
		snprintf(path, sizeof(path), "/dev%s", base);
		return open(path, O_RDWR);
	}
}

static double grab_settle_sharp(int nframes)
{
	double sharp = 0.0;
	phase = "focus";
	for (int i = 0; i < nframes; i++) {
		struct pollfd ready = { .fd = video, .events = POLLIN };
		struct v4l2_plane p = {0};
		struct v4l2_buffer b = { .type = TYPE, .length = 1, .memory = V4L2_MEMORY_MMAP, .m.planes = &p };
		int rc = poll(&ready, 1, 3000);
		if (!rc) errno = ETIMEDOUT;
		if (rc <= 0) fail("focus frame poll");
		CALL(video, VIDIOC_DQBUF, &b);
		require(b.index < count && b.length == 1 && !(b.flags & V4L2_BUF_FLAG_ERROR) &&
			p.bytesused <= mem[b.index].bytes && p.data_offset <= p.bytesused &&
			p.bytesused - p.data_offset == HEIGHT * stride, "invalid focus frame");
		uint64_t us = (uint64_t)b.timestamp.tv_sec * 1000000 + b.timestamp.tv_usec;
		if (!delivered) {
			first_us = us;
			first_seq = b.sequence;
		} else if (b.sequence != last_seq + 1 || us <= last_us) {
			gaps++;
		} else {
			uint64_t delta = us - last_us;
			over_50ms += delta > 50000;
			if (delta < min_delta) min_delta = delta;
			if (delta > max_delta) max_delta = delta;
		}
		last_seq = b.sequence;
		last_us = us;
		delivered++;
		if (i == nframes - 1)
			sharp = measure_sharpness(mem[b.index].base + p.data_offset, stride, WIDTH, HEIGHT);
		CALL(video, VIDIOC_QBUF, &b);
	}
	return sharp;
}

static int focus_sweep(int media, const char *sensor_name)
{
	const char *lens_chip = LENS_CHIP;
	if (!lens_chip)
		return 0;
	char lens_name[64];
	const char *sp = strchr(sensor_name, ' ');
	const char *dash = sp ? strchr(sp + 1, '-') : NULL;
	if (!sp || !dash || (size_t)(dash - (sp + 1)) > 8) {
		fprintf(stderr, "focus: bad sensor name %s\n", sensor_name);
		return 1;
	}
	snprintf(lens_name, sizeof(lens_name), "%s %.*s-" LENS_ADDR,
		 lens_chip, (int)(dash - (sp + 1)), sp + 1);
	lens_fd = open_entity_by_name(media, lens_name);
	if (lens_fd < 0) {
		if (getenv("PHB110_REQUIRE_VCM")) {
			fprintf(stderr, "focus lens=%s missing errno=%d\n", lens_name, errno);
			return 1;
		}
		printf("focus lens=%s unavailable\n", lens_name);
		return 0;
	}
	int errors = 0;
	int tested[16], ntested = 0;
	int best_pos = 0;
	double best_sharp = -1.0, min_sharp = 1e9;
	static const int coarse[] = { 0, 160, 320, 480, 640, 800, 960 };
	for (unsigned i = 0; i < sizeof(coarse) / sizeof(*coarse); i++) {
		int pos = coarse[i];
		if (control(lens_fd, V4L2_CID_FOCUS_ABSOLUTE, pos)) {
			errors |= 1;
			continue;
		}
		double s = grab_settle_sharp(4);
		tested[ntested++] = pos;
		if (s > best_sharp) { best_sharp = s; best_pos = pos; }
		if (s < min_sharp) min_sharp = s;
	}
	int center = best_pos;
	static const int offsets[] = { -96, -48, 48, 96 };
	for (unsigned i = 0; i < sizeof(offsets) / sizeof(*offsets); i++) {
		int pos = clamp(center + offsets[i], 0, 1023);
		int seen = 0;
		for (int j = 0; j < ntested; j++)
			if (tested[j] == pos) seen = 1;
		if (seen) continue;
		if (control(lens_fd, V4L2_CID_FOCUS_ABSOLUTE, pos)) {
			errors |= 1;
			continue;
		}
		double s = grab_settle_sharp(4);
		tested[ntested++] = pos;
		if (s > best_sharp) { best_sharp = s; best_pos = pos; }
		if (s < min_sharp) min_sharp = s;
	}
	if (control(lens_fd, V4L2_CID_FOCUS_ABSOLUTE, best_pos))
		errors |= 1;
	(void)grab_settle_sharp(4);
	printf("focus lens=%s best_pos=%d best_sharp=%.3f min_sharp=%.3f rc=%d\n",
	       lens_name, best_pos, best_sharp, min_sharp, errors);
	return errors;
}
#else
static int focus_sweep(int media, const char *sensor_name)
{
	(void)media;
	(void)sensor_name;
	return 0;
}
#endif
static void frames(const char *stage, int first_only)
{
	phase = stage;
	unsigned n = first_only ? 1 : (stage_frames ? stage_frames : count+6);
	for (unsigned i = 0; i < n; i++) {
		struct pollfd ready = { .fd = video, .events = POLLIN };
		struct v4l2_plane p = {0};
		struct v4l2_buffer b = { .type = TYPE, .length = 1, .memory = V4L2_MEMORY_MMAP, .m.planes = &p };
		uint64_t begin = now_us();
		int rc = poll(&ready, 1, 3000);
		uint64_t ready_us = now_us();
		if (!rc)
			errno = ETIMEDOUT;
		if (rc <= 0) {
			int err = errno;
			printf("stalled stage=%s completed=%u\n", stage, i);
			errno = err;
			fail("frame poll");
		}
		CALL(video, VIDIOC_DQBUF, &b);
		uint64_t done_us = now_us();
		poll_us += ready_us - begin;
		dequeue_us += done_us - ready_us;
		require(b.index < count && b.length == 1 && !(b.flags & V4L2_BUF_FLAG_ERROR) &&
			p.bytesused <= mem[b.index].bytes && p.data_offset <= p.bytesused &&
			p.bytesused - p.data_offset == HEIGHT*stride, "invalid frame");
		/* CAMSS timestamps VFE completions. These are not sensor SOFs. */
		uint64_t us = (uint64_t)b.timestamp.tv_sec*1000000 + b.timestamp.tv_usec;
		if (!delivered) {
			first_us = us;
			first_seq = b.sequence;
		} else if (b.sequence != last_seq+1 || us <= last_us) {
			gaps++;
		} else {
			uint64_t delta = us - last_us;
			over_50ms += delta > 50000;
			if (delta < min_delta)
				min_delta = delta;
			if (delta > max_delta)
				max_delta = delta;
		}
		last_seq = b.sequence;
		last_us = us;
		delivered++;
		/* Keep per-frame statistics local. Only log four summaries per stage. */
		int report = i == 0 || i + 3 >= n;
		if (report || every_frame) {
			struct stats s = {0};
			measure(mem[b.index].base+p.data_offset, stride, WIDTH, HEIGHT, &s);
			if (measured && previous_sum == s.sum && previous_diff == s.diff)
				repeats++;
			last_peak=quantile(&s,990);
            last_mid=quantile(&s,500);
            last_p90=quantile(&s,900);
            previous_sum = s.sum;
			previous_diff = s.diff;
			measured++;
			if (report)
				printf("%s%s seq=%u bytes=%u mean=%.2f p01=%u p50=%u p99=%u p999=%u neighbour=%.2f\n",
				       i == 0 ? "first " : "", stage, b.sequence, p.bytesused,
				       (double)s.sum/s.n, quantile(&s, 10), quantile(&s, 500),
				       quantile(&s, 990), quantile(&s, 999), 2.0*s.diff/s.n);
		}
		if(i==n-1 && !strcmp(stage,"still"))
            save_one(mem[b.index].base+p.data_offset,stride,HEIGHT,WIDTH*5/4);
        uint64_t sampled_us = now_us();
		sample_us += sampled_us - done_us;
		if (!first_only || !getenv("IMX890_SINGLE"))
			CALL(video, VIDIOC_QBUF, &b);
		queue_us += now_us() - sampled_us;
	}
}

/* Each call is a separate stream. Apply controls before the driver's cached
 * control setup and never count these first frames as continuous capture.
 */
static int single_shot(int sensor, const char *name)
{
	static const struct {
		const char *name;
		int exposure, gain, pattern;
	} cases[] = {
		{ "short", 100, 128, 0 },
		{ "long", 3400, 128, 0 },
		{ "short-repeat", 100, 128, 0 },
		{ "gain16", 3400, 15360, 0 },
		{ "pattern2", 100, 128, 2 },
		{ "restore", 100, 128, 0 },
	};

	for (unsigned i = 0; i < sizeof(cases)/sizeof(*cases); i++) {
		if (strcmp(cases[i].name, name))
			continue;
		printf("single=%s exposure=%d gain=%d pattern=%d\n", name, cases[i].exposure,
		       cases[i].gain, cases[i].pattern);
		if (control(sensor, V4L2_CID_ANALOGUE_GAIN, cases[i].gain) ||
		    control(sensor, V4L2_CID_EXPOSURE, cases[i].exposure) ||
		    control(sensor, V4L2_CID_TEST_PATTERN, cases[i].pattern))
			return 1;
		start();
		frames(name, 1);
		stop();
		return 0;
	}
	return 2;
}

int main(int argc, char **argv)
{
	phase = "setup";
	setbuf(stdout, NULL);
	if (argc == 2 && !strcmp(argv[1], "--selftest")) {
		uint8_t frame[8][24] = { { 0, 1, 2, 255, 0xe4 }, { 0, 1, 2, 255, 0xe4 } };
		struct stats s = {0};
		measure(frame[0], 24, 16, 8, &s);
		require(s.n == 8 && s.sum == 2076 && s.diff == 2056 &&
			quantile(&s, 500) == 5 && quantile(&s, 999) == 1023, "RAW10");
		puts("PASS RAW10 packing, stride and statistics");
		sparse = 1;
		memset(&s, 0, sizeof(s));
		measure(frame[0], 24, 16, 8, &s);
		require(s.n == 8 && s.sum == 2076 && s.diff == 2056, "sparse RAW10");
		/* Exercise two sampling positions on both axes with row padding.
		 * A non-zero byte outside each selected group must be ignored. */
		static uint8_t grid[66][176];
		for (int y = 0; y < 66; y++) {
			grid[y][0] = 1;
			grid[y][5] = 255;
			grid[y][160] = 2;
			grid[y][175] = 255;
		}
		memset(&s, 0, sizeof(s));
		measure(grid[0], 176, 132, 66, &s);
		require(s.n == 32 && s.sum == 48 && s.diff == 48, "sparse grid");
		puts("PASS sparse RAW10");
        int l = PERIOD, g = BASE_GAIN;
        last_peak=80; last_mid=68; last_p90=75;
        meter(&l,&g);
        require(l==PERIOD*3 && g>BASE_GAIN, "low meter");
        int prev_g = g;
        last_peak=1023; last_mid=1010; last_p90=1023;
        meter(&l,&g);
        require(g<prev_g, "high meter step 1");
        meter(&l,&g);
        require(l>=100 && l<=PERIOD*3 && !(l%2) && g==BASE_GAIN, "high meter");
        static uint8_t sharp_img[64][160], flat_img[64][160];
        for (int y = 0; y < 64; y++)
            for (int x = 0; x < 160; x += 5)
                sharp_img[y][x+2] = 255;
        require(measure_sharpness(sharp_img[0], 160, 128, 64) > 100.0, "sharp edge");
        require(measure_sharpness(flat_img[0], 160, 128, 64) == 0.0, "flat edge");
        save_one(frame[0],24,2,20);
        puts("PASS still " LENS);
		return 0;
	}
	if (argc != 3)
		return 2;
	const char *bench = getenv("PHB110_BENCH");
	if (bench) {
		every_frame = !strcmp(bench, "fast");
		sparse = every_frame || !strcmp(bench, "sparse") || !strcmp(bench, "steady");
		require(sparse || !strcmp(bench, "full"), "unknown benchmark");
		stage_frames = every_frame ? 100 : !strcmp(bench, "steady") ? 40 : 10;
		printf("sampling=%s stage_frames=%u\n", bench, stage_frames);
	}
	struct entity nodes[] = { { .name = argv[2] }, { .name = "msm_csiphy" PHY },
#ifdef PHB110_LITE
		{ .name = "msm_csid3" }, { .name = "msm_vfe3_rdi0" }, { .name = "msm_vfe3_video0" } };
#else
		{ .name = "msm_csid" PATH_ID }, { .name = "msm_vfe" PATH_ID "_rdi0" },
		{ .name = "msm_vfe" PATH_ID "_video0" } };
#endif
	int media = open(argv[1], O_RDWR);
	if (media < 0)
		fail("open media");
	if (getenv("IMX890_ALTERNATE") || getenv("IMX890_COMPARE_LITE")) {
		graph(media, nodes, sizeof(nodes)/sizeof(*nodes), 1);
#ifdef PHB110_LITE
		/* Same full RDI0 path as the non-Lite baseline for comparison. */
		nodes[2].name = "msm_csid2";
		nodes[3].name = "msm_vfe2_rdi0";
		nodes[4].name = "msm_vfe2_video0";
#else
		if (getenv("IMX890_COMPARE_LITE")) {
			nodes[2].name = "msm_csid3";
			nodes[3].name = "msm_vfe3_rdi0";
			nodes[4].name = "msm_vfe3_video0";
		} else {
			nodes[2].name = "msm_csid0";
			nodes[3].name = "msm_vfe0_rdi0";
			nodes[4].name = "msm_vfe0_video0";
		}
#endif
		for (int i = 0; i < 5; i++)
			nodes[i].id = 0;
	}
	graph(media, nodes, sizeof(nodes)/sizeof(*nodes), 0);
	video = nodes[4].fd;
	int sensor = nodes[0].fd;
	atexit(stop);
	if (getenv("IMX890_SINGLE"))
		return single_shot(sensor, getenv("IMX890_SINGLE"));
#ifdef PHB110_LITE
	/* Prime exposure even if the stream stalls after the first frame. */
	if (control(sensor, V4L2_CID_ANALOGUE_GAIN, 128) ||
	    control(sensor, V4L2_CID_EXPOSURE, getenv("IMX890_LONG_START") ? 3400 : 100))
		return 1;
#endif
	start();
#ifdef PHB110_LITE
	if (getenv("IMX890_LONG_START"))
		frames("prime-long", 1);
#endif
    int errors=0,lines=PERIOD,gain=BASE_GAIN;
    stage_frames=16;
    for(int step=0;step<2;step++) {
        printf("auto step=%d lines=%d gain=%d\n",step,lines,gain);
        errors |= control(sensor,V4L2_CID_ANALOGUE_GAIN,gain);
        errors |= control(sensor,V4L2_CID_EXPOSURE,lines);
        frames("meter",0);
        meter(&lines,&gain);
    }
    printf("auto step=2 lines=%d gain=%d\n",lines,gain);
    errors |= control(sensor,V4L2_CID_ANALOGUE_GAIN,gain);
    errors |= control(sensor,V4L2_CID_EXPOSURE,lines);
    errors |= focus_sweep(media, argv[2]);
    frames("still",0);
    if (lens_fd >= 0) {
        close(lens_fd);
        lens_fd = -1;
    }
	stop();
	/* Release the two mutable links before switching between the IMX890
	 * and IMX709, which share CSID2/VFE2 on this RAM image. */
	if (bench) {
		for (unsigned i = 0; i < sizeof(nodes)/sizeof(*nodes); i++)
			nodes[i].id = 0;
		graph(media, nodes, sizeof(nodes)/sizeof(*nodes), 1);
	}
	return errors ? 1 : 0;
}
