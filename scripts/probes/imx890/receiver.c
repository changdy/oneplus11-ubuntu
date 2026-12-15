// SPDX-License-Identifier: GPL-2.0-only
/* Execute the patched register programming on QEMU RAM, with no physical I/O. */
#include <linux/module.h>
#include <linux/of.h>
#include <linux/io.h>
#include "camss.h"

static u32 phy_mem[0x2000 / 4];
static u32 csid_mem[0x1000 / 4];
static unsigned int count;
static bool dphy_test;

static void record_write(u32 value, void __iomem *addr)
{
	unsigned long reg = (unsigned long)addr - (unsigned long)phy_mem;

	if (WARN_ON(reg >= sizeof(phy_mem) || (reg & 3)))
		return;
	phy_mem[reg / 4] = value;
	if (dphy_test)
		return;
	pr_info("CAMRX %u %04lx %08x\n", count++, reg, value);
}

#undef writel_relaxed
#define writel_relaxed(value, addr) record_write(value, addr)
#include "camss-csiphy-3ph-1-0.c"
#ifdef PHB110_TEST_RUP
/* Record just RX_CFG1, RUP/AUP and the nonzero RDI0 start command. */
static u32 order;
static unsigned int acks, ack_at_update;
static struct vb2_buffer *returned;
static unsigned int completions;
#ifdef PHB110_TEST_STOP
static unsigned int drains;
static void record_drain(void)
{
	/* The physical IRQ is not connected. Check both writes precede
	 * synchronize_irq() in the driver's shutdown path.
	 */
	if (!csid_mem[0x90 / 4] && !csid_mem[0x504 / 4])
		drains++;
}
#endif
static void record_done(struct vb2_buffer *buffer, enum vb2_buffer_state state)
{
	if (state == VB2_BUF_STATE_DONE) {
		returned = buffer;
		completions++;
	}
}

static void record_csid_write(u32 value, void __iomem *addr)
{
	unsigned long offset = (unsigned long)addr - (unsigned long)csid_mem;

	if (offset == 0x204)
		order = order * 10 + 1;
	if (offset == 0x14 && value == 1)
		acks++;
	if (offset == 0x18) {
		order = order * 10 + 2;
		ack_at_update = acks;
	}
	if (offset == 0x504 && value)
		order = order * 10 + 3;
	writel(value, addr);
}
#undef writel
#define writel(value, addr) record_csid_write(value, addr)
#endif
#include "rx.inc"

static const struct camss_resources resources = {
	.version = CAMSS_8550, .csid_num = 4, .vfe_num = 4,
};
static struct camss camss = { .res = &resources };
#ifdef PHB110_TEST_PERF
#include <media/videobuf2-dma-contig.h>
#include <media/videobuf2-dma-sg.h>
static bool salami_contig;
#include "allocator.inc"

/* Allocate through the real VB2 implementation using the CAMSS callbacks.
 * No physical camera or DMA transfers on the synthetic device.
 */
static void unused_queue(struct vb2_buffer *vb) { }

static int check_allocators(void)
{
	static struct camss_video video;
	static const struct vb2_ops ops = {
		.queue_setup = video_queue_setup,
		.buf_init = video_buf_init,
		.buf_queue = unused_queue,
	};
	struct vb2_queue *q = &video.vb2_q;
	int ret;

	ret = dma_coerce_mask_and_coherent(camss.dev, DMA_BIT_MASK(32));
	if (ret)
		return ret;
	video.camss = &camss;
	video.active_fmt.fmt.pix_mp.num_planes = 1;
	video.active_fmt.fmt.pix_mp.plane_fmt[0].sizeimage = 16 * PAGE_SIZE;
	mutex_init(&video.q_lock);
	q->lock = &video.q_lock;
	q->ops = &ops;
	q->drv_priv = &video;
	q->type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
	q->io_modes = VB2_MMAP;
	q->timestamp_flags = V4L2_BUF_FLAG_TIMESTAMP_MONOTONIC;
	q->dev = camss.dev;
	q->mem_ops = &vb2_dma_sg_memops;
	q->buf_struct_size = sizeof(struct camss_buffer);
	ret = vb2_queue_init(q);
	if (ret)
		return ret;
	mutex_lock(q->lock);
	for (int i = 0; i < 3; i++) {
		unsigned int n = 4;
		const struct vb2_mem_ops *expected = i == 1 ? &vb2_dma_contig_memops : &vb2_dma_sg_memops;

		salami_contig = i == 1;
		ret = vb2_core_reqbufs(q, VB2_MEMORY_MMAP, 0, &n);
		if (ret || n != 4 || q->mem_ops != expected) {
			ret = -EINVAL;
			break;
		}
		for (unsigned int j = 0; j < n; j++) {
			struct vb2_buffer *vb = vb2_get_buffer(q, j);
			struct camss_buffer *buf = container_of(to_vb2_v4l2_buffer(vb), struct camss_buffer, vb);
			dma_addr_t addr = i == 1 ? vb2_dma_contig_plane_dma_addr(vb, 0) :
				sg_dma_address(vb2_dma_sg_plane_desc(vb, 0)->sgl);

			if (buf->addr[0] != addr || dma_mapping_error(q->dev, addr))
				ret = -EIO;
		}
		n = 0;
		if (ret || vb2_core_reqbufs(q, VB2_MEMORY_MMAP, 0, &n)) {
			ret = -EIO;
			break;
		}
	}
	vb2_queue_release(q);
	mutex_unlock(q->lock);
	if (!ret)
		pr_info("PASS virtual CAMSS VB2 SG/DC/SG allocations and DMA cookies\n");
	return ret;
}
#endif
static struct csiphy_device_regs regs = { .offset = 0x1000 };
static struct csiphy_device phy = {
	.camss = &camss, .id = 2, .base = (void __iomem *)phy_mem, .regs = &regs,
};
static struct csid_device csid = {
	.camss = &camss, .id = 2, .base = (void __iomem *)csid_mem,
};

#ifdef PHB110_TEST_RUP
/* Only the register bank, the IRQ source and the VB2 consumer are synthetic.
 * No buffers go to real DMA. Exercise both RDI0 bus-done bit positions.
 */
static int check_queue_mode(unsigned int mode)
{
	static const struct vfe_hw_ops ops = {
		.reg_update = vfe_reg_update, .reg_update_clear = vfe_reg_update_clear,
		.vfe_wm_start = vfe_wm_start, .vfe_wm_update = vfe_wm_update,
		.vfe_buf_done = vfe_buf_done,
	};
	static struct vfe_device vfe_bank[4];
	static struct csid_device csid_bank[4];
	static struct camss_buffer bufs[4];
	static u32 bus[0x3000 / 4];
	static struct vfe_subdev_resources res = { .hw_ops = &ops };
	static const struct csid_hw_ops rx_ops = {
		.reg_update = csid_subdev_reg_update,
		.configure_stream = csid_configure_stream,
	};
	static struct csid_subdev_resources rx_res;
	unsigned int id = csid.id;
	struct vfe_device *vfe = &vfe_bank[id];
	struct vfe_line *line = &vfe->line[0];
	struct vfe_output *out = &line->output;
	struct v4l2_pix_format_mplane *pix = &line->video_out.active_fmt.fmt.pix_mp;
	struct csid_device *rx = &csid_bank[id];
	u32 mask = csid.res->is_lite ? BIT(1) : BIT(14);
	u32 wm = csid.res->is_lite ? 0x400 : 0x2500;
	int i;

	camss.vfe = vfe_bank;
	camss.csid = csid_bank;
	rx->base = csid.base;
	rx->id = id;
	rx->camss = &camss;
	rx_res = *csid.res;
	rx_res.hw_ops = &rx_ops;
	rx->res = &rx_res;
	rx->phy = csid.phy;
	rx->fmt[MSM_CSID_PAD_FIRST_SRC] = csid.fmt[MSM_CSID_PAD_FIRST_SRC];
	res.is_lite = csid.res->is_lite;
	vfe->camss = &camss;
	vfe->res = &res;
	vfe->id = id;
	vfe->base = (void __iomem *)bus;
	spin_lock_init(&vfe->output_lock);
	init_completion(&out->reg_update);
	INIT_LIST_HEAD(&out->pending_bufs);
	out->state = VFE_OUTPUT_RESERVED;
	out->gen2.active_num = 0;
	pix->height = 3072;
	pix->plane_fmt[0].bytesperline = 5120;
	memset(csid_mem, 0, sizeof(csid_mem));
	csid_mem[0x90/4] = mask; /* csid_reset arms the first stream. */
	memset(bus, 0, sizeof(bus));
	order = completions = acks = ack_at_update = 0;
	for (i = 0; i < ARRAY_SIZE(bufs); i++) {
		bufs[i].addr[0] = (i+1) * 0x1000000;
		list_add_tail(&bufs[i].queue, &out->pending_bufs);
	}
	if (vfe_enable_output_v2(line) || order || out->gen2.active_num != 2 ||
	    bus[wm/4] != 0x10001 || bus[wm/4+1] != 0x20000 || bus[wm/4+2] != 0xf000)
		return -EINVAL;
	csid_configure_stream(rx, 1);
	if (order != (mode & 1 ? 1223 : 123))
		return -EINVAL;
	/* A register-update IRQ alone must not complete a frame. */
	csid_mem[0xec/4] = BIT(23);
	csid_isr(0, rx);
	if (completions || rx->reg_update)
		return -EINVAL;
	csid_mem[0x8c/4] = mask;
	for (i = 0; i < 2; i++) {
		csid_isr(0, rx);
		if (acks != i+2 || ack_at_update != i+1+!!(mode & 2) ||
		    completions != i+1 || returned != &bufs[i].vb.vb2_buf ||
		    bufs[i].vb.sequence != i || bus[wm/4+1] != (i+3)*0x10000)
			return -EINVAL;
	}
	if (order != (mode & 1 ? 122322 : 12322) || !list_empty(&out->pending_bufs))
		return -EINVAL;
#ifdef PHB110_TEST_STOP
	drains = 0;
	phb110_quiesce_rdi0(vfe, 1);
	if (drains || csid_mem[0x90/4] != mask || !csid_mem[0x504/4])
		return -EINVAL;
	phb110_quiesce_rdi0(vfe, 0);
	if (drains != 1)
		return -EINVAL;
	/* Inject a delayed completion, then reopen without a hardware reset. */
	csid_mem[0x8c/4] = mask;
	csid_isr(0, rx);
	if (completions != 2 || acks != 4 || out->sequence != 2)
		return -EINVAL;
	csid_mem[0x94/4] = order = 0;
	csid_configure_stream(rx, 1);
	if (order != 123 || acks != 5 || csid_mem[0x94/4] != mask ||
	    csid_mem[0x90/4] != mask || !csid_mem[0x504/4])
		return -EINVAL;
	pr_info("PASS simulated VFE%u stop, drain, late IRQ and rearm\n", id);
#endif
	return 0;
}

static int check_queue(void)
{
#ifdef PHB110_TEST_REFILL
	for (salami_refill = 1; salami_refill <= 3; salami_refill++)
		if (check_queue_mode(salami_refill))
			return -EINVAL;
	salami_refill = 0;
	pr_info("PASS simulated VFE%u refill timing modes 1,2,3\n", csid.id);
#endif
#ifdef PHB110_TEST_STREAM
	if (check_queue_mode(2))
		return -EINVAL;
	pr_info("PASS simulated VFE%u ACK before refill\n", csid.id);
#else
	if (check_queue_mode(0))
		return -EINVAL;
#endif
	pr_info("PASS simulated VFE%u queue, RUP-only IRQ, two completions and refills\n", csid.id);
	return 0;
}
#endif

static int __init receiver_init(void)
{
	struct csiphy_lane lanes[] = { { .pos = 0 }, { .pos = 1 }, { .pos = 2 } };
	struct csiphy_csi2_cfg csi2 = { .lane_cfg = {
		.phy_cfg = V4L2_MBUS_CSI2_CPHY, .num_data = ARRAY_SIZE(lanes), .data = lanes,
	} };
	struct csiphy_config cfg = { .csi2 = &csi2, .csid_id = 2 };
	struct csid_phy_config input = {
		.csiphy_id = 2, .lane_cnt = ARRAY_SIZE(lanes), .phy_sel = CSID_PHY_SEL_CPHY,
	};
	u8 mask;

	if (!of_machine_is_compatible("linux,dummy-virt"))
		return -ENODEV;
	camss.dev = root_device_register("virtual-camss");
	if (IS_ERR(camss.dev))
		return PTR_ERR(camss.dev);
#ifdef PHB110_TEST_PERF
	if (check_allocators())
		goto bad_order;
#endif
	mask = csiphy_get_lane_mask(&csi2.lane_cfg);
	input.lane_assign = csid_get_lane_assign(&csi2.lane_cfg, input.lane_cnt);
#ifdef PHB110_TEST_RDI
	{
		static u32 wrapper[4];
		static const struct csid_format_info raw = {
			.code = MEDIA_BUS_FMT_SRGGB10_1X10, .data_type = 0x2b, .bpp = 10,
		};
		static const struct csid_formats formats = { .nformats = 1, .formats = &raw };
		static const struct csid_subdev_resources res = { .formats = &formats };
		static const struct csid_subdev_resources lite = {
			.formats = &formats, .is_lite = true,
		};

		camss.csid_wrapper_base = (void __iomem *)wrapper;
		csid.res = &res;
		csid.phy = input;
		csid.phy.en_vc = BIT(0);
		csid.fmt[MSM_CSID_PAD_FIRST_SRC].code = raw.code;
		csid_configure_stream(&csid, 1);
		if (wrapper[2] != 0x101 || csid_mem[0x500/4] != 0x802bf140 ||
		    csid_mem[0x510/4] != 0x8400 || csid_mem[0x504/4] != 1 ||
		    csid_mem[0x18/4] != 0x100010) {
			root_device_unregister(camss.dev);
			return -EINVAL;
		}
		pr_info("PASS simulated CSID780 RDI0 full frame and register update\n");
#ifdef PHB110_TEST_RUP
		if (order != 123 || check_queue())
			goto bad_order;
#ifdef PHB110_TEST_AUX
		for (int i = 0; i < 3; i++) {
			static const u8 ports[] = { 4, 1, 3 };
			static const u32 expect[] = { 0x532103, 0x1202102, 0x432103 };

			csid.id = i;
			csid.phy.csiphy_id = ports[i];
			csid.phy.lane_cnt = i == 1 ? 3 : 4;
			csid.phy.phy_sel = i == 1 ? CSID_PHY_SEL_CPHY : CSID_PHY_SEL_DPHY;
			csid.phy.lane_assign = i == 1 ? 0x210 : 0x3210;
			if (check_queue_mode(2) || csid_mem[0x200/4] != expect[i])
				goto bad_order;
			pr_info("PASS auxiliary PHY%u -> VFE%d RDI0 ACK, stop and reopen\n", ports[i], i);
		}
		csid.phy = input;
		csid.phy.en_vc = BIT(0);
#endif
		order = 0;
#endif
		/* Lite paths must never touch the full IFE wrapper. */
		csid.res = &lite;
		csid.id = 3;
		csid_mem[0x500/4] = 0;
		csid_mem[0x510/4] = 0;
		csid_configure_stream(&csid, 1);
		if (wrapper[3] || csid_mem[0x500/4] != 0x802bf140 ||
		    csid_mem[0x510/4] != 0x8400 || csid_mem[0x200/4] != 0x01302102) {
			root_device_unregister(camss.dev);
			return -EINVAL;
		}
		pr_info("PASS simulated CSID780 Lite RDI0 full frame without wrapper\n");
#ifdef PHB110_TEST_RUP
		if (order != 123 || csid.reg_update != 0x100010 || check_queue() ||
		    !phb110_csid_rup(&csid, 0) || phb110_csid_rup(&csid, 1))
			goto bad_order;
		csid.phy.en_vc |= BIT(1);
		if (phb110_csid_rup(&csid, 0))
			goto bad_order;
		csid.phy.en_vc = BIT(0);
		csid.phy.phy_sel = CSID_PHY_SEL_DPHY;
		if (phb110_csid_rup(&csid, 0))
			goto bad_order;
		pr_info("PASS simulated RX then RUP then RDI0 start, full and Lite\n");
#endif
	}
#else
	__csid_configure_rx(&csid, &input, 0);
#endif
#ifdef PHB110_SALAMI_MODE
	csiphy_lanes_enable(&phy, &cfg, 537600000, mask);
#else
	csiphy_lanes_enable(&phy, &cfg, 708000000, mask);
#endif
	csiphy_lanes_disable(&phy, &cfg);
#ifdef PHB110_TEST_AUX
	{
		struct csiphy_lane data[] = { { .pos = 0 }, { .pos = 1 }, { .pos = 2 }, { .pos = 3 } };
		static const s64 links[] = { 379800000, 563200000, 400000000 };

		dphy_test = true;
		phy.timer_clk_rate = 400000000;
		csi2.lane_cfg.phy_cfg = V4L2_MBUS_CSI2_DPHY;
		csi2.lane_cfg.data = data;
		csi2.lane_cfg.num_data = ARRAY_SIZE(data);
		for (int i = 0; i < ARRAY_SIZE(links); i++) {
			u8 bits = csiphy_get_lane_mask(&csi2.lane_cfg);

			phy.id = i == 1 ? 4 : 3;
			memset(phy_mem, 0, sizeof(phy_mem));
			csiphy_lanes_enable(&phy, &cfg, links[i], bits);
			if (bits != 0xd5 || phy_mem[0x1014 / 4] != bits || !phy_mem[0x1018 / 4])
				goto bad_order;
			for (int j = 0; j < 4; j++)
				if (phy_mem[(j * 0x400 + 0x94) / 4] != (i == 2 ? 0xd7 : 7) ||
				    phy_mem[(j * 0x400 + 0x60) / 4] != (i == 2 ? 0xbd : 0))
					goto bad_order;
			csiphy_lanes_disable(&phy, &cfg);
			if (phy_mem[0x1014 / 4] || phy_mem[0x1018 / 4])
				goto bad_order;
		}
		pr_info("PASS auxiliary D-PHY calibration filter and fallback\n");
	}
#endif
	root_device_unregister(camss.dev);

	if (mask != 0x2a || input.lane_assign != 0x210 || csid_mem[0x200 / 4] != 0x01302102 ||
	    phy_mem[0x1014 / 4] || phy_mem[0x1018 / 4])
		return -EINVAL;
	pr_info("CAMRX PASS 0x2a 0x210 0x01302102 disabled\n");
	return 0;
#ifdef PHB110_TEST_RUP
bad_order:
	root_device_unregister(camss.dev);
	return -EINVAL;
#endif
}

static void __exit receiver_exit(void) {}
module_init(receiver_init);
module_exit(receiver_exit);
MODULE_DESCRIPTION("QEMU-only SM8550 camera register trace");
MODULE_LICENSE("GPL");
