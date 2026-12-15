// SPDX-License-Identifier: GPL-2.0-only
// Local DSP, ALSA and GPR fixtures. The test runner extracts the built driver functions.
#include <stdbool.h>
#include <stdint.h>
#include <errno.h>
#include <stdlib.h>
#include <stdio.h>
#include <stddef.h>
#include <assert.h>
#include <pthread.h>
static pthread_mutex_t *acquire(pthread_mutex_t *m) { assert(!pthread_mutex_lock(m)); return m; }
static void release(pthread_mutex_t **m) { assert(!pthread_mutex_unlock(*m)); }
#define guard(x) pthread_mutex_t *guard_lock __attribute__((cleanup(release))) = acquire
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x,b) ((x)=(b))
#define mutex_lock(x) assert(!pthread_mutex_lock(x))
#define mutex_unlock(x) assert(!pthread_mutex_unlock(x))
#define mutex_init(x) assert(!pthread_mutex_init(x,NULL))
#define init_waitqueue_head(x) ((void)0)
#define ERR_PTR(x) ((void*)(intptr_t)(x))
#define IS_ERR(x) ((uintptr_t)(x)>=(uintptr_t)-4095)
#define ERR_CAST(x) ((void*)(x))
#define PTR_ERR(x) ((int)(intptr_t)(x))
#define kzalloc_obj(x) calloc(1,sizeof(x))
#define kfree(x) free(x)
#define dev_err(...) ((void)0)
#define dev_dbg(...) ((void)0)
#define dev_info(...) ((void)0)
#define APM_CMD_GRAPH_STOP 1
#define APM_CMD_GRAPH_CLOSE 2
#define APM_CMD_GRAPH_START 3
#define SNDRV_PCM_STREAM_PLAYBACK 0
#define SALAMI_TEST_GRAPH 3
#define dev_get_drvdata(x) ((x)->apm)
#define q6apm_graph_get_module_iid(...) (-1)
#define gpr_alloc_port(...) ((void*)1)
#define gpr_free_port(...) ((void)0)
#define gpr_free_port_sync(...) ((void)0)
#define audioreach_graph_free_buf(...) ((void)0)
#define container_of(x,t,f) ((t*)((char*)(x)-offsetof(t,f)))
struct kref { int n; };
#define kref_get_unless_zero(x) ((x)->n?++(x)->n:0)
#define kref_get(x) (++(x)->n)
#define kref_init(x) ((x)->n=1)
#define kref_put(x,cb) do { if (!--(x)->n) cb(x); } while(0)
struct q6apm {void *graph_idr[16],*graph_info_idr[16],*hostless_owner; pthread_mutex_t lock,graph_lock; int topology_uncertain; struct {int opcode,status;} result;};
struct audioreach_graph_info {int id; bool is_push_pull_mode;};
struct audioreach_graph {struct q6apm *apm;struct audioreach_graph_info *info;int id; void *graph;struct audioreach_graph *adopted;struct kref refcount;int start_count;struct {int rc,opcode,status,seen;} open_result;};
typedef void* q6apm_cb;
struct device {struct device *parent; struct q6apm* apm;};
struct audio_buffer { int size,phys; };
struct audioreach_graph_data { int dsp_buf,num_periods; struct audio_buffer *buf; };
struct q6apm_graph {struct audioreach_graph_data rx_data,tx_data; pthread_mutex_t lock;struct audioreach_graph *ar_graph;struct q6apm *apm;struct audioreach_graph_info *info;int id,shm_iid;void *cb,*priv,*dev,*port;};
#define idr_find(a,b) ((*(a))[b])
#define idr_alloc(a,b,c,...) ((*(a))[c]=(b),(c))
#define idr_remove(a,b) ({void *r=(*(a))[b];(*(a))[b]=NULL;r;})
static bool merged;
#define q6apm_voice_rx_backend_info(a,b) (merged?(a)->graph_info_idr[9]:NULL)
#define audioreach_alloc_graph_pkt_merged(...) malloc(1)
#define audioreach_alloc_graph_pkt(...) malloc(1)
static int fail_cmd,counts[5],fail_at;
#define APM_CMD_GRAPH_PREPARE 4
static int response(int cmd) {
    counts[cmd]++;
    return cmd==fail_cmd && (!fail_at || counts[cmd]==fail_at)?-ETIMEDOUT:0;
}
#define q6apm_send_cmd_sync(...) response(0)
#define audioreach_graph_mgmt_cmd(a,b) response(b)

#define SNDRV_PCM_STREAM_CAPTURE 1
#define SND_AUDIOCODEC_PCM 0
#define Q6APM_STREAM_IDLE 0
#define Q6APM_STREAM_RUNNING 1
#define SALAMI_TEST_SHMEM 0
#define phys_addr_t uintptr_t
#define kzalloc_objs(t,n) calloc(n,sizeof(t))
struct snd_pcm_runtime {void* private_data; int periods,rate,channels;};
struct snd_pcm_substream {struct snd_pcm_runtime *runtime;int stream;};
struct snd_soc_component {struct device *dev;};
struct q6apm_dai_rtd {struct q6apm_graph *graph;int tx_test,state,bits_per_sample,voice,last_pos_index,pcm_count,pcm_size,periods,push_pull_size,phys;};
struct audioreach_module_config {int direction,sample_rate,num_channels,bit_width,fmt;};
static int format_error;
static void *pending_buffer;
static void counted_free(void *x) { if(pending_buffer==x) pending_buffer=NULL; free(x); }
#undef kfree
#define kfree(x) counted_free(x)
#undef audioreach_graph_free_buf
#define snd_soc_component_get_drvdata(c) ((void*)1)
#define snd_pcm_lib_period_bytes(...) 1920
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
#define q6apm_read(...) ((void)0)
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
    for (int i=0; i<5; ++i) counts[i] = 0;
}

static struct q6apm_graph *open_id(int id)
{
    return q6apm_graph_open(&dev, NULL, NULL, id, 1);
}

static void *concurrent_open(void *arg)
{
    return open_id(5);
}

int main(void)
{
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
        r->voice=voice;
        r->graph=g=open_id(5);
        assert(!q6apm_graph_start(g));
        r->state=1;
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
        }
    }
    puts("PASS playback/capture format failure, direct close and resized retry, descriptors released");
    return 0;
}
