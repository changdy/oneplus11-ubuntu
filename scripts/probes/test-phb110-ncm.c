// SPDX-License-Identifier: GPL-2.0-only
// Deterministic NCM TX test. Single-threaded with explicit completion ordering.
#include <assert.h>
#include <errno.h>
#include <linux/usb/cdc.h>
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef uint8_t u8;
typedef uint16_t u16;
typedef uint32_t u32;
typedef int netdev_tx_t;
#define NETDEV_TX_OK 0
#define NETDEV_TX_BUSY 16
#define GFP_ATOMIC 0
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x,v) ((x)=(v))
#define container_of(p,t,m) ((t *)((char *)(p) - offsetof(t,m)))
#define swap(a,b) do { __typeof__(a) tmp = a; a = b; b = tmp; } while (0)
#define ALIGN(x,n) (((x)+(n)-1) & ~((n)-1))
#define le16_to_cpu(x) (x)
#define put_unaligned_le16(x,p) do { u16 v = (x); memcpy(p,&v,2); } while (0)
#define put_unaligned_le32(x,p) do { u32 v = (x); memcpy(p,&v,4); } while (0)
#define crc32_le(...) (abort(),0u)
#define BUG() abort()
#define DBG(...)
#define VDBG(...)
#define pr_info_once(...)
#define fallthrough __attribute__((fallthrough))
#define spin_lock_irqsave(l,f) ((f)=0)
#define spin_unlock_irqrestore(l,f) ((void)(f))
#define spin_lock(...)
#define spin_unlock(...)
#define atomic_inc(v) (++*(v))
#define atomic_dec(v) (--*(v))
#define is_multicast_ether_addr(p) ((p)[0]&1)
#define is_broadcast_ether_addr(p) ((p)[0]==255)
#define ether_wakeup_host(p) abort()

struct sk_buff { unsigned len, cap; void *dev; u8 data[]; };
static int live, fail_at;
static struct sk_buff *alloc_skb(unsigned size, int flags)
{
	if (fail_at && !--fail_at)
		return NULL;
	struct sk_buff *s = calloc(1, sizeof(*s) + size);
	assert(s);
	s->cap = size;
	live++;
	return s;
}
static void dev_kfree_skb_any(struct sk_buff *s)
{
	if (s) {
		live--;
		free(s);
	}
}
#define dev_consume_skb_any dev_kfree_skb_any
static void *skb_put(struct sk_buff *s, unsigned bytes)
{
	s->len += bytes;
	assert(s->len <= s->cap);
	return s->data + s->len - bytes;
}
#define skb_put_zero(s,n) memset(skb_put(s,n),0,n)
#define skb_put_data(s,p,n) memcpy(skb_put(s,n),p,n)

enum hrtimer_restart { HRTIMER_NORESTART };
struct hrtimer { unsigned delay; };
#define HRTIMER_MODE_REL_SOFT 1
#define hrtimer_start(t,d,m) ((t)->delay=(d))
#define hrtimer_is_queued(t) ((t)->delay!=0)
#define hrtimer_try_to_cancel(t) ((t)->delay=0)
struct usb_ep { void *driver_data; unsigned maxpacket; };
struct usb_request {
	struct usb_request *list;
	void *context, *buf;
	int status, length, zero;
	void (*complete)(struct usb_ep *, struct usb_request *);
};
#define MAX_DEPTH 64
static struct usb_request *submitted[MAX_DEPTH];
static int count;
#define list_empty(h) (!*(h))
#define list_first_entry(h,t,m) (*(h))
#define list_del(p) (eth.tx_reqs=*(p))
#define list_add(p,h) do { *(p)=*(h); *(h)=container_of(p,struct usb_request,list); } while (0)
static int usb_ep_queue(struct usb_ep *ep, struct usb_request *r, int flags)
{
	assert(count < MAX_DEPTH && r->length > 0);
	submitted[count++] = r;
	return 0;
}
struct net_device;
struct net_device_ops { netdev_tx_t (*ndo_start_xmit)(struct sk_buff *, struct net_device *); };
struct net_device {
	struct net_device_ops *netdev_ops;
	struct { unsigned tx_bytes, tx_packets, tx_errors, tx_dropped; } stats;
	bool carrier, running, stopped;
};
#define netif_carrier_ok(n) ((n)->carrier)
#define netif_running(n) ((n)->running)
#define netif_wake_queue(n) ((n)->stopped=false)
#define netif_start_queue(n) netif_wake_queue(n)
#define netif_stop_queue(n) ((n)->stopped=true)
#define netif_trans_update(n)
struct gether {
	int func;
	struct usb_ep *in_ep;
	unsigned fixed_in_len, cdc_filter;
	bool is_fixed, is_suspend, supports_multi_frame;
};
struct f_ncm {
	struct gether port;
	struct net_device *netdev;
	struct sk_buff *skb_tx_data, *skb_tx_ndp;
	struct hrtimer task_timer;
	u8 tx_retry_shift;
	const struct ndp_parser_opts *parser_opts;
	unsigned ndp_sign, ndp_dgram_count;
	bool is_crc;
};
#define func_to_ncm(p) container_of(p,struct f_ncm,port.func)
static struct eth_dev {
	struct net_device *net;
	struct usb_request *tx_reqs;
	struct gether *port_usb;
	struct sk_buff *(*wrap)(struct gether *, struct sk_buff *);
	int tx_qlen, zlp;
} eth;
#define netdev_priv(n) (&eth)
#define gether_disconnect(p) (eth.port_usb=NULL)
static const struct { int wNdpInAlignment, wNdpInDivisor, wNdpInPayloadRemainder; }
	ntb_parameters = {4,4,0};

#include "tx.h"

static struct usb_ep ep = {&eth, 512};
static struct net_device_ops ops = {eth_start_xmit};
static struct net_device net = {.netdev_ops=&ops, .carrier=true, .running=true};
static struct f_ncm ncm;
static struct usb_request req[MAX_DEPTH];
static void setup(int depth)
{
	assert(!count && !live);
	ncm = (struct f_ncm){
		.port = {.in_ep=&ep, .fixed_in_len=NTB_DEFAULT_IN_SIZE,
			 .is_fixed=true, .supports_multi_frame=true,
			 .cdc_filter=USB_CDC_PACKET_TYPE_PROMISCUOUS},
		.netdev=&net, .parser_opts=&ndp16_opts, .ndp_sign=ndp16_opts.ndp_sign,
	};
	eth = (struct eth_dev){.net=&net, .port_usb=&ncm.port, .wrap=ncm_wrap_ntb, .zlp=1};
	while (depth--)
		list_add(&req[depth].list,&eth.tx_reqs);
	net.stopped = false;
}
static void send_frame(int tag)
{
	struct sk_buff *s = alloc_skb(1514, 0);
	memset(skb_put(s,1514), tag, 1514);
	assert(!net.stopped && eth_start_xmit(s,&net)==NETDEV_TX_OK);
}
static void fire(void)
{
	assert(ncm.task_timer.delay);
	ncm.task_timer.delay = 0;
	assert(ncm_tx_timeout(&ncm.task_timer)==HRTIMER_NORESTART);
}
static void complete_all(void)
{
	while (count) {
		struct usb_request *r = submitted[--count];
		r->complete(&ep,r);
	}
	assert(!eth.tx_qlen);
}
int main(void)
{
	for (int depth=1; depth<=MAX_DEPTH; depth++) {
		setup(depth);
		for (int i=0; i<10*depth; i++)
			send_frame(0x20);
		send_frame(0x5a);
		assert(!eth.tx_reqs && net.stopped && count==depth);
		fire();
		assert(ncm.skb_tx_data && ncm.task_timer.delay==FIXED*TX_TIMEOUT_NSECS);
		if (FIXED) {
			for (int i=1; i<=16; i++) {
				fire();
				assert(ncm.task_timer.delay==(TX_TIMEOUT_NSECS << (i<8?i:8)));
			}
		}
		complete_all();
		assert(!net.stopped && ncm.skb_tx_data);
		if (!FIXED) {
			assert(!ncm.task_timer.delay && !count);
			// Force the missing flush only to clean up the control case.
			assert(eth_start_xmit(NULL,&net)==NETDEV_TX_OK);
		} else {
			fire();
		}
		assert(!ncm.task_timer.delay && count==1 && !ncm.skb_tx_data);
		for (int i=0; i<1514; i++)
			assert(((u8 *)submitted[0]->buf)[ndp16_opts.nth_size+i]==0x5a);
		complete_all();
		assert(!live);
	}
#if FIXED
	// A timer that races with an already armed newer aggregate must
	// preserve its deadline. A stopped link must not keep polling.
	setup(1);
	for (int i=0; i<11; i++)
		send_frame(0x20);
	ncm.task_timer.delay = 12345;
	ncm_tx_timeout(&ncm.task_timer);
	assert(ncm.task_timer.delay==12345 && !ncm.tx_retry_shift);
	net.carrier = false;
	fire();
	assert(!ncm.task_timer.delay);
	complete_all();
	ncm_disconnect(&ncm);
	assert(!live);
	net.carrier = true;
	setup(1);
	send_frame(0x20);
	ncm_disconnect(&ncm);
	assert(!live && !ncm.netdev && !ncm.task_timer.delay);
	// Already-running timer sees the disconnect, not the old aggregate.
	ncm_tx_timeout(&ncm.task_timer);
	assert(!count && !ncm.task_timer.delay);
	setup(1);
	for (int i=0; i<10; i++)
		send_frame(0x20);
	fail_at = 3; // input and NTB succeed, NDP allocation fails
	send_frame(0x50);
	assert(count==1 && !ncm.skb_tx_data && !ncm.skb_tx_ndp);
	complete_all();
	assert(!live && net.stats.tx_dropped==1);
	puts("PASS NCM depths 1..64, capped retry, exact payload, rearm, link down, disconnect, allocation failure");
#else
	puts("CONTROL partial NTB stranded after BUSY at request depths 1..64");
#endif
}
