// SPDX-License-Identifier: GPL-2.0-only
// Local DSP, ALSA and GPR fixtures. The test runner extracts the built driver functions.
#include <stdbool.h>
#include <stdint.h>
#include <errno.h>
#include <stdlib.h>
#include <stdio.h>
#include <stddef.h>
#include <string.h>
#include <assert.h>
#include <pthread.h>
typedef uint32_t u32;
typedef uint64_t u64;
static pthread_mutex_t *acquire(pthread_mutex_t *m) { assert(!pthread_mutex_lock(m)); return m; }
static void release(pthread_mutex_t **m) { assert(!pthread_mutex_unlock(*m)); }
#define guard(x) pthread_mutex_t *guard_lock __attribute__((cleanup(release))) = acquire
#define READ_ONCE(x) __atomic_load_n(&(x), __ATOMIC_ACQUIRE)
#define WRITE_ONCE(x,b) __atomic_store_n(&(x), (b), __ATOMIC_RELEASE)
#define __free(x) __attribute__((cleanup(test_auto_##x)))
static inline void test_auto_kfree(void *p) { free(*(void **)p); }
static int graph_lock_depth;
static void *graph_lock_ptr;
#define mutex_lock(x) do { assert(!pthread_mutex_lock(x)); if ((void*)(x) == graph_lock_ptr) graph_lock_depth++; } while (0)
#define mutex_unlock(x) do { if ((void*)(x) == graph_lock_ptr) graph_lock_depth--; assert(!pthread_mutex_unlock(x)); } while (0)
#define mutex_init(x) assert(!pthread_mutex_init(x,NULL))
#define init_waitqueue_head(x) ((void)0)
#define wake_up(x) ((void)0)
#define ERR_PTR(x) ((void*)(intptr_t)(x))
#define IS_ERR(x) ((uintptr_t)(x)>=(uintptr_t)-4095)
#define ERR_CAST(x) ((void*)(x))
#define PTR_ERR(x) ((int)(intptr_t)(x))
#define kzalloc_obj(x) calloc(1,sizeof(x))
#define kfree(x) free(x)
#define dev_err(...) ((void)0)
#define dev_dbg(...) ((void)0)
#define dev_info(...) ((void)0)
#define dev_warn(...) ((void)0)
#define lower_32_bits(n) ((uint32_t)((u64)(n)))
#define upper_32_bits(n) ((uint32_t)(((u64)(n) >> 16) >> 16))
#define offsetofend(TYPE, MEMBER) (offsetof(TYPE, MEMBER) + sizeof(((TYPE *)0)->MEMBER))
#define atomic_set(a, v) (*(a) = (v))
#define APM_CMD_GRAPH_STOP 1
#define APM_CMD_GRAPH_CLOSE 2
#define APM_CMD_GRAPH_START 3
#define APM_CMD_GRAPH_PREPARE 4
#define APM_CMD_GET_SPF_STATE 0x01001021
#define APM_CMD_RSP_GET_SPF_STATE 0x02001007
#define APM_SPF_QUERY_TOKEN 0x53504652
#define APM_EVENT_MODULE_TO_CLIENT 0x03001000
#define EVENT_ID_SH_MEM_PULL_PUSH_MODE_WATERMARK 0x08001001
#define DATA_CMD_RSP_WR_SH_MEM_EP_DATA_BUFFER_DONE_V2 0x05001004
#define DATA_CMD_RSP_RD_SH_MEM_EP_DATA_BUFFER_V2 0x05001005
#define DATA_CMD_WR_SH_MEM_EP_EOS_RENDERED 0x05001006
#define GPR_BASIC_RSP_RESULT 0x02001005
#define APM_CMD_SHARED_MEM_MAP_REGIONS 0x0100100c
#define DATA_CMD_WR_SH_MEM_EP_MEDIA_FORMAT 0x04001001
#define APM_CMD_REGISTER_MODULE_EVENTS 0x0100100e
#define APM_CMD_SET_CFG 0x01001006
#define APM_CMD_REGISTER_CFG 0x01001014
#define APM_CMD_DEREGISTER_CFG 0x01001015
#define APM_CLIENT_EVENT_WATERMARK_EVENT 1
#define APM_CLIENT_EVENT_CMD_EOS_DONE 2
#define APM_CLIENT_EVENT_DATA_WRITE_DONE 3
#define APM_CLIENT_EVENT_DATA_READ_DONE 4
#define APM_WRITE_TOKEN_MASK 0xffff
#define Q6APM_VCAL_MAX_TABLES 2
#define SNDRV_PCM_STREAM_PLAYBACK 0
#define SALAMI_TEST_GRAPH 3
#define dev_get_drvdata(x) ((x)->apm)
#define q6apm_graph_get_module_iid(...) (-1)
#define container_of(x,t,f) ((t*)((char*)(x)-offsetof(t,f)))
struct kref { int n; };
#define kref_get_unless_zero(x) ((x)->n?++(x)->n:0)
#define kref_get(x) (++(x)->n)
#define kref_init(x) ((x)->n=1)
#define kref_put(x,cb) do { if (!--(x)->n) cb(x); } while(0)
struct gpr_hdr { uint32_t opcode, token; };
struct gpr_pkt { struct gpr_hdr hdr; int pkt_size; uint32_t src_port; };
struct gpr_resp_pkt { struct gpr_hdr hdr; void *payload; int payload_size; };
struct gpr_ibasic_rsp_result_t { uint32_t opcode, status; };
struct apm_module_event { uint32_t event_id, event_payload_size; };
struct data_cmd_rsp_wr_sh_mem_ep_data_buffer_done_v2 { uint32_t buf_addr_lsw, buf_addr_msw, mem_map_handle, status; };
struct data_cmd_rsp_rd_sh_mem_ep_data_buffer_done_v2 { uint32_t status, buf_addr_lsw, buf_addr_msw; };
typedef int (*gpr_port_cb_t)(const struct gpr_resp_pkt *, void *, int);
typedef struct gpr_port { uint32_t id; bool registered; bool is_spf; gpr_port_cb_t cb; void *priv; } gpr_port_t;
struct q6apm_vcal_tbl { bool send_called, raw_dsp_status_valid; uint32_t acknowledged_opcode, raw_dsp_status; };
struct q6apm_vcal { struct q6apm_vcal_tbl tbl[Q6APM_VCAL_MAX_TABLES]; };
struct q6apm {
    void *graph_idr[16], *graph_info_idr[16], *hostless_owner;
    pthread_mutex_t lock, graph_lock;
    int topology_uncertain;
    uint32_t state;
    struct device *dev;
    void *gdev;
    struct q6apm_vcal vcal;
    struct { int opcode, status; } result;
};
static struct q6apm *g_apm;
struct audioreach_graph_info { int id; bool is_push_pull_mode; };
struct audioreach_graph { struct q6apm *apm; struct audioreach_graph_info *info; int id; void *graph; struct audioreach_graph *adopted; struct kref refcount; int start_count; struct { int rc, opcode, status, seen; } open_result; };
typedef void (*q6apm_cb)(uint32_t opcode, uint32_t token, void *payload, void *priv);
struct device { struct device *parent; struct q6apm *apm; };
struct audio_buffer { int size; uintptr_t phys; };
struct audioreach_graph_data { int dsp_buf, num_periods; struct audio_buffer *buf; int hw_ptr; };
struct q6apm_graph { struct audioreach_graph_data rx_data, tx_data; pthread_mutex_t lock; struct audioreach_graph *ar_graph; struct q6apm *apm; struct audioreach_graph_info *info; int id, shm_iid; q6apm_cb cb; void *priv, *dev; gpr_port_t *port; int cmd_wait; struct { uint32_t opcode, status; } result; };
#define idr_find(a,b) ((*(a))[b])
#define idr_alloc(a,b,c,...) ((*(a))[c]=(b),(c))
#define idr_remove(a,b) ({void *r=(*(a))[b];(*(a))[b]=NULL;r;})

static gpr_port_t *last_graph_port;
static struct q6apm_graph *active_close_graph;
static bool port_freed_after_close;
static bool port_freed_outside_graph_lock;
static bool buf_freed_after_port_free;
static bool spf_reply_enabled;
static bool spf_zero_payload_seen;
static bool spf_separate_port_freed;
static int spf_alloc_count;
static int spf_free_count;
static int spf_send_count;
static int cb_invocations;
static int read_requeues;
static int period_elapsed_count;
static unsigned long fake_jiffies;
#define jiffies (fake_jiffies)
#define msecs_to_jiffies(ms) ((unsigned long)(ms))
#define time_before(a, b) ((long)((a) - (b)) < 0)
#define msleep(ms) (fake_jiffies += (ms))
struct completion { int done; };
#define DECLARE_COMPLETION_ONSTACK(n) struct completion n = {0}
static inline void complete(struct completion *c) { c->done = 1; }
static inline unsigned long wait_for_completion_timeout(struct completion *c, unsigned long t) {
    if (c->done) return 1;
    fake_jiffies += t;
    return 0;
}
static inline uint32_t get_unaligned_le32(const void *p) { uint32_t v; memcpy(&v, p, sizeof(v)); return v; }

static gpr_port_t *gpr_alloc_port(void *gdev, struct device *dev, gpr_port_cb_t cb, void *priv)
{
    gpr_port_t *p = calloc(1, sizeof(*p));
    assert(p);
    p->id = 0x10000000 + (++spf_alloc_count);
    p->registered = true;
    p->cb = cb;
    p->priv = priv;
    if (cb && priv && dev && dev->apm && dev->apm->dev == dev)
        p->is_spf = true;
    else
        last_graph_port = p;
    return p;
}
static void gpr_free_port(gpr_port_t *p) { assert(p && p->registered); p->registered = false; free(p); }
static void gpr_free_port_sync(gpr_port_t *p)
{
    assert(p && p->registered);
    if (!p->is_spf) {
        port_freed_outside_graph_lock = (graph_lock_depth == 0);
        port_freed_after_close = true;
    } else {
        spf_free_count++;
        spf_separate_port_freed = true;
    }
    p->registered = false;
    free(p);
}
static int gpr_send_port_pkt(gpr_port_t *p, struct gpr_pkt *pkt)
{
    assert(p && p->registered && pkt);
    if (pkt->hdr.opcode == APM_CMD_GET_SPF_STATE) {
        spf_send_count++;
        spf_zero_payload_seen = (pkt->pkt_size == 0 && pkt->src_port == p->id && pkt->hdr.token == APM_SPF_QUERY_TOKEN);
        if (spf_reply_enabled) {
            uint32_t state = 1;
            struct gpr_resp_pkt rsp = {
                .hdr = { .opcode = APM_CMD_RSP_GET_SPF_STATE, .token = pkt->hdr.token },
                .payload = &state,
                .payload_size = sizeof(state),
            };
            p->cb(&rsp, p->priv, 0);
        }
    }
    return 0;
}
static struct gpr_pkt *audioreach_alloc_apm_pkt(int pkt_size, uint32_t opcode, uint32_t token, uint32_t src_port)
{
    struct gpr_pkt *p = calloc(1, sizeof(*p));
    assert(p);
    p->pkt_size = pkt_size;
    p->hdr.opcode = opcode;
    p->hdr.token = token;
    p->src_port = src_port;
    return p;
}
#define audioreach_graph_free_buf(...) ((void)0)
static bool merged;
#define q6apm_voice_rx_backend_info(a,b) (merged?(a)->graph_info_idr[9]:NULL)
#define audioreach_alloc_graph_pkt_merged(...) malloc(1)
#define audioreach_alloc_graph_pkt(...) malloc(1)
static int fail_cmd, counts[5], fail_at;
static int graph_callback(const struct gpr_resp_pkt *data, void *priv, int op);
static void (*on_stop_hook)(void);
static void (*on_close_hook)(void);
static int response(int cmd) {
    counts[cmd]++;
    if (cmd == APM_CMD_GRAPH_STOP && on_stop_hook)
        on_stop_hook();
    if (cmd == APM_CMD_GRAPH_CLOSE && on_close_hook)
        on_close_hook();
    return cmd==fail_cmd && (!fail_at || counts[cmd]==fail_at)?-ETIMEDOUT:0;
}
#define q6apm_send_cmd_sync(...) response(0)
#define audioreach_graph_mgmt_cmd(a,b) response(b)

#define SNDRV_PCM_STREAM_CAPTURE 1
#define SND_AUDIOCODEC_PCM 0
#define Q6APM_STREAM_IDLE 0
#define Q6APM_STREAM_STOPPED 1
#define Q6APM_STREAM_RUNNING 2
#define SALAMI_TEST_SHMEM 0
#define phys_addr_t uintptr_t
#define kzalloc_objs(t,n) calloc(n,sizeof(t))
struct snd_pcm_runtime { void *private_data; int periods, rate, channels; };
struct snd_pcm_substream { struct snd_pcm_runtime *runtime; int stream; };
struct snd_soc_component { struct device *dev; };
struct q6apm_dai_rtd { struct snd_pcm_substream *substream; struct q6apm_graph *graph; int tx_test, state, bits_per_sample, voice, last_pos_index, pcm_count, pcm_size, periods, push_pull_size, phys; };
struct audioreach_module_config { int direction, sample_rate, num_channels, bit_width, fmt; };
static int format_error;
static void *pending_buffer;
static void counted_free(void *x) {
    if (pending_buffer == x) {
        buf_freed_after_port_free = port_freed_after_close;
        pending_buffer = NULL;
    }
    free(x);
}
#undef kfree
#define kfree(x) counted_free(x)
#undef audioreach_graph_free_buf
#define snd_soc_component_get_drvdata(c) ((void*)1)
#define snd_pcm_lib_period_bytes(...) 1920
#define snd_pcm_period_elapsed(...) (++period_elapsed_count)
#define salami_test_check(...) 0
#define salami_voice_running(...) ((void)0)
#define salami_voice_opened(...) ((void)0)
#define audioreach_set_default_channel_mapping(...) ((void)0)
static int configs;
#define audioreach_send_voice_config(...) (++configs,0)
#define audioreach_voice_media_format(...) 0
#define q6apm_graph_slot_prepare(...) 0

#define q6apm_graph_media_format_pcm(...) format_error
#define q6apm_graph_media_format_shmem(...) 0
#define q6apm_is_graph_in_push_pull_mode(...) 0
#define q6apm_push_pull_config(...) 0
#define q6apm_register_watermark_event(...) 0
#define q6apm_read(...) (++read_requeues, 0)
#define q6apm_voice_release(...) ((void)0)
#define q6apm_voice_cal_deregister(...) ((void)0)
#define q6apm_graph_slot_close(...) ((void)0)

#include "graph.h"

struct snd_soc_dai { struct device *dev; int id; };
struct q6apm_lpass_dai_data {
    bool is_port_started[16];
    struct q6apm_graph *graph[16];
    struct audioreach_module_config module_config[16];
};
static struct q6apm_lpass_dai_data backend;
static int backend_formats;
#undef dev_get_drvdata
#define dev_get_drvdata(d) (&backend)
#undef q6apm_graph_media_format_pcm
#define q6apm_graph_media_format_pcm(g, cfg) (++backend_formats, format_error)
#include "backend.h"

static struct audioreach_graph_info front = {.id=5}, back = {.id=9};
static struct q6apm a;
static struct device parent = {.apm=&a}, dev = {.parent=&parent};

static void test_cb(uint32_t opcode, uint32_t token, void *payload, void *priv)
{
    cb_invocations++;
}

static void flush_during_close(void)
{
    struct q6apm_graph *g = active_close_graph;
    struct data_cmd_rsp_rd_sh_mem_ep_data_buffer_done_v2 rd = { .status = 0, .buf_addr_lsw = 1, .buf_addr_msw = 0 };
    struct data_cmd_rsp_wr_sh_mem_ep_data_buffer_done_v2 wr = { .status = 0, .buf_addr_lsw = 1, .buf_addr_msw = 0 };
    struct apm_module_event ev = { .event_id = EVENT_ID_SH_MEM_PULL_PUSH_MODE_WATERMARK, .event_payload_size = 0 };
    assert(g && g->port && g->port->registered);
    assert(g->ar_graph == NULL);
    struct gpr_resp_pkt pkts[] = {
        { .hdr = { .opcode = DATA_CMD_RSP_RD_SH_MEM_EP_DATA_BUFFER_V2, .token = 0 }, .payload = &rd, .payload_size = sizeof(rd) },
        { .hdr = { .opcode = DATA_CMD_RSP_WR_SH_MEM_EP_DATA_BUFFER_DONE_V2, .token = 0 }, .payload = &wr, .payload_size = sizeof(wr) },
        { .hdr = { .opcode = APM_EVENT_MODULE_TO_CLIENT, .token = 0 }, .payload = &ev, .payload_size = sizeof(ev) },
        { .hdr = { .opcode = DATA_CMD_WR_SH_MEM_EP_EOS_RENDERED, .token = 0 }, .payload = NULL, .payload_size = 0 },
    };
    for (int i = 0; i < 4; i++)
        assert(graph_callback(&pkts[i], g, 0) == 0);
}

static struct q6apm_dai_rtd *active_stop_rtd;
static void read_done_during_stop(void)
{
    event_handler(APM_CLIENT_EVENT_DATA_READ_DONE, 0, NULL, active_stop_rtd);
}

static void reset(int command)
{
    assert(!a.graph_idr[5] && !a.graph_idr[9]);
    /* Simulate a new APM instance. The driver never clears this on PCM close. */
    a.topology_uncertain = 0;
    a.graph_info_idr[5] = &front;
    a.graph_info_idr[9] = &back;
    fail_cmd = command;
    fail_at = configs = 0;
    merged = false;
    on_stop_hook = NULL;
    on_close_hook = NULL;
    active_close_graph = NULL;
    active_stop_rtd = NULL;
    port_freed_after_close = false;
    port_freed_outside_graph_lock = false;
    buf_freed_after_port_free = false;
    cb_invocations = 0;
    read_requeues = 0;
    period_elapsed_count = 0;
    for (int i=0; i<5; ++i) counts[i] = 0;
}

static struct q6apm_graph *open_id(int id)
{
    return q6apm_graph_open(&dev, test_cb, NULL, id, 1);
}

static void *concurrent_open(void *arg)
{
    return open_id(5);
}

int main(void)
{
    graph_lock_ptr = &a.graph_lock;
    pthread_t thread[8];
    void *opened[8];
    for (int fail=0; fail<=1; ++fail) {
        reset(fail ? 0 : -1);
        merged = true;
        for (int i=0; i<8; ++i)
            assert(!pthread_create(&thread[i], NULL, concurrent_open, NULL));
        int timeouts=0;
        for (int i=0; i<8; ++i) {
            assert(!pthread_join(thread[i], &opened[i]));
            if (fail) {
                assert(IS_ERR(opened[i]));
                if (PTR_ERR(opened[i])==-ETIMEDOUT) ++timeouts;
                else assert(PTR_ERR(opened[i])==-EUCLEAN);
            } else {
                assert(!IS_ERR(opened[i]));
            }
        }
        assert(counts[0]==1 && timeouts==fail);
        if (fail) {
            assert(!a.graph_idr[5] && !a.graph_idr[9]);
            assert(PTR_ERR(open_id(9))==-EUCLEAN && counts[0]==1);
        } else {
            struct q6apm_graph *g = open_id(9);
            assert(!IS_ERR(g) && counts[0]==1);
            for (int i=0; i<8; ++i) assert(!q6apm_graph_close(opened[i]));
            assert(!a.graph_idr[5] && a.graph_idr[9]);
            assert(!q6apm_graph_close(g) && counts[2]==2);
        }
    }
    puts("PASS concurrent OPEN, merged IDs, shared backend and timeout quarantine");
    for (int i=1; i<=2; ++i) {
        reset(APM_CMD_GRAPH_CLOSE);
        fail_at=i;
        merged=true;
        assert(q6apm_graph_close(open_id(5))==-EUCLEAN);
        assert(counts[2]==i && !a.graph_idr[5] && !a.graph_idr[9]);
        assert(PTR_ERR(open_id(5))==-EUCLEAN && counts[0]==1);
    }
    reset(-1);
    struct q6apm_graph *g=open_id(5);
    assert(!q6apm_graph_start(g) && !q6apm_graph_start(g));
    assert(!q6apm_graph_stop(g) && !counts[1]);
    assert(!q6apm_graph_stop(g) && counts[1]==1 && !q6apm_graph_close(g));
    puts("PASS CLOSE error on either side, normal reference-counted START/STOP");
    for (int cmd=APM_CMD_GRAPH_START; cmd<=APM_CMD_GRAPH_PREPARE; ++cmd) {
        reset(cmd);
        g=open_id(5);
        int rc = cmd==APM_CMD_GRAPH_START ? q6apm_graph_start(g) : q6apm_graph_prepare(g);
        assert(rc==-ETIMEDOUT && g->ar_graph->start_count==0);
        assert(q6apm_graph_prepare(g)==-EUCLEAN && q6apm_graph_start(g)==-EUCLEAN);
        assert(q6apm_graph_close(g)==-EUCLEAN && counts[cmd]==1 && !counts[2]);
    }
    puts("PASS START and PREPARE timeouts prevent repeated commands");
    struct snd_soc_component comp={.dev=&dev};
    struct snd_pcm_runtime rt={.rate=48000,.channels=2,.periods=4};
    struct snd_pcm_substream sub={.runtime=&rt};
    for (int voice=0; voice<=1; ++voice) {
        reset(APM_CMD_GRAPH_STOP);
        struct q6apm_dai_rtd *r=calloc(1,sizeof(*r));
        rt.private_data=r;
        r->substream=&sub;
        r->voice=voice;
        r->graph=g=open_id(5);
        assert(!q6apm_graph_start(g));
        r->state=Q6APM_STREAM_RUNNING;
        assert(q6apm_dai_prepare(&comp,&sub)==-ETIMEDOUT);
        assert(g->ar_graph->start_count==1 && counts[1]==1 && configs==0);
        assert(q6apm_dai_prepare(&comp,&sub)==-EUCLEAN);
        assert(q6apm_graph_start(g)==-EUCLEAN && counts[3]==1);
        assert(q6apm_dai_close(&comp,&sub)==-EUCLEAN && counts[1]==1);
    }
    puts("PASS STOP timeout blocks voice/PCM reprepare, no subsequent configuration or START");
    struct snd_soc_dai dai={.dev=&dev, .id=5};
    for (int dir=0; dir<2; ++dir) {
        reset(APM_CMD_GRAPH_STOP);
        sub.stream=dir;
        backend.is_port_started[5]=true;
        backend.graph[5]=g=open_id(5);
        assert(!q6apm_graph_start(g));
        assert(q6apm_lpass_dai_prepare(&sub,&dai)==-ETIMEDOUT);
        assert(backend.is_port_started[5] && !backend_formats && counts[1]==1);
        q6apm_lpass_dai_shutdown(&sub,&dai);
        assert(!backend.graph[5] && !backend.is_port_started[5] && counts[1]==1);
    }
    puts("PASS LPASS playback/capture stop failure, no format command or repeated STOP on shutdown");
    for (int dir=0; dir<2; ++dir) {
        for (int retry=0; retry<=1; ++retry) {
            reset(-1);
            struct q6apm_dai_rtd *r=calloc(1,sizeof(*r));
            rt.private_data=r;
            r->substream=&sub;
            sub.stream=dir;
            r->graph=g=open_id(5);
            rt.periods=r->periods=4;
            r->pcm_size=4*1920;
            format_error=-EIO;
            assert(q6apm_dai_prepare(&comp,&sub)==-EIO && !r->state);
            pending_buffer=dir ? g->tx_data.buf : g->rx_data.buf;
            assert(pending_buffer);
            if (retry) {
                format_error=0;
                rt.periods=r->periods=6;
                r->pcm_size=6*960;
                assert(!q6apm_dai_prepare(&comp,&sub));
                struct audioreach_graph_data *data=dir ? &g->tx_data : &g->rx_data;
                assert(!pending_buffer && data->num_periods==6 && data->buf[0].size==960);
                pending_buffer=data->buf;
            }
            assert(!q6apm_dai_close(&comp,&sub) && !pending_buffer && !rt.private_data);
            assert(buf_freed_after_port_free);
        }
    }
    puts("PASS playback/capture format failure, direct close and resized retry, descriptors released after port drain");

    /* Close ordering: port stays registered across GRAPH_CLOSE, flushed packets absorbed, drained outside graph_lock */
    reset(-1);
    struct q6apm_dai_rtd *r = calloc(1, sizeof(*r));
    rt.private_data = r;
    r->substream = &sub;
    sub.stream = SNDRV_PCM_STREAM_CAPTURE;
    r->graph = g = open_id(5);
    r->periods = 4;
    r->pcm_size = 4 * 1920;
    format_error = 0;
    assert(!q6apm_dai_prepare(&comp, &sub));
    r->state = Q6APM_STREAM_RUNNING;
    read_requeues = 0;
    period_elapsed_count = 0;
    pending_buffer = g->tx_data.buf;
    active_close_graph = g;
    active_stop_rtd = r;
    on_stop_hook = read_done_during_stop;
    on_close_hook = flush_during_close;
    assert(!q6apm_dai_close(&comp, &sub));
    assert(counts[APM_CMD_GRAPH_CLOSE] == 1);
    assert(cb_invocations == 0);
    assert(read_requeues == 0 && period_elapsed_count == 1);
    assert(port_freed_after_close && port_freed_outside_graph_lock && buf_freed_after_port_free);
    assert(!pending_buffer);
    puts("PASS GRAPH_CLOSE keeps GPR port registered, absorbs flushed replies, clears state before STOP");

    /* Header-only SPF readiness query: positive reply caches state, silent DSP times out without leaking port */
    a.dev = &dev;
    dev.apm = &a;
    a.gdev = (void *)1;
    a.state = 0;
    g_apm = &a;
    spf_reply_enabled = true;
    spf_zero_payload_seen = false;
    spf_separate_port_freed = false;
    spf_alloc_count = spf_free_count = spf_send_count = 0;
    fake_jiffies = 0;
    assert(q6apm_wait_for_spf(&a) == true);
    assert(spf_zero_payload_seen && spf_separate_port_freed && spf_free_count == 1);
    assert(READ_ONCE(a.state) == 1 && q6apm_is_adsp_ready() == true && spf_send_count == 1);

    a.state = 0;
    spf_reply_enabled = false;
    spf_separate_port_freed = false;
    spf_alloc_count = spf_free_count = spf_send_count = 0;
    fake_jiffies = 0;
    assert(q6apm_wait_for_spf(&a) == false);
    assert(spf_send_count > 1 && spf_separate_port_freed && spf_free_count == 1 && READ_ONCE(a.state) == 0);
    puts("PASS header-only SPF readiness query caches reply and frees separate port on timeout");
    return 0;
}
