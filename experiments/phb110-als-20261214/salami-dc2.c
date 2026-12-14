#include <sys/ioctl.h>
#include <sys/mman.h>
#include <misc/fastrpc.h>
#include <libhexagonrpc/handle.h>
#include <linux/dma-buf.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <stdlib.h>
#include <unistd.h>
#define N 65536u
static int fd=-1;
static uint32_t h;
static int rpc(uint32_t sc,struct fastrpc_invoke_args *args) {
    struct fastrpc_invoke call={.handle=h,.sc=sc,.args=(uintptr_t)args};
    int r=ioctl(fd,FASTRPC_IOCTL_INVOKE,&call);
    if (r<0) perror("rpc");
    return r;
}
#define BUF(d,n) { .ptr=(uintptr_t)(d),.length=(n),.fd=-1 }
static int send_request(uint32_t id,const uint8_t *b,uint32_t len) {
    uint32_t hdr[2]={id,len};
    struct fastrpc_invoke_args a[]={BUF(hdr,sizeof hdr),BUF(b,len)};
    return rpc(0x03020000,a);
}
static int run(int dmabuf,unsigned char *data){
    uint8_t buf[]={10,10,13,0,0,0,0,21,0,0,0,0,16,1};
    uint32_t n=sizeof buf,id=0,size=N;
    memcpy(buf+3,&dmabuf,4);
    memcpy(buf+8,&size,4);
    struct fastrpc_invoke_args a[]={BUF(&n,4),BUF(buf,n),BUF(&id,4)};
    int rc=rpc(0x02020100,a);
    printf("create generic channel status=%d\n",rc);
    if(rc)return 1;
    struct timespec t;
    clock_gettime(CLOCK_BOOTTIME,&t);
    uint64_t ticks,hz;
    asm volatile("isb; mrs %0, cntvct_el0" : "=r"(ticks));
    asm volatile("mrs %0, cntfrq_el0" : "=r"(hz));
    uint64_t ts=((uint64_t)t.tv_sec-ticks/hz)*1000000000ull+t.tv_nsec-((ticks%hz*1000000000ull+hz/2)/hz);
    uint8_t offset[]={0xb2,6,9,9,0,0,0,0,0,0,0,0};
    memcpy(offset+4,&ts,8);
    rc=send_request(id,offset,sizeof offset);
    printf("timestamp sync status=%d\n",rc);
    /* Generic channel: request the SUID of ambient_light, no resampling. */
    uint8_t req[]={0xa2,6,0,13,0,2,0,0,18,24,10,18,9,
       0xab,0xab,0xab,0xab,0xab,0xab,0xab,0xab,17,
       0xab,0xab,0xab,0xab,0xab,0xab,0xab,0xab,16,0,24,0,
       26,19,18,17,10,13,'a','m','b','i','e','n','t','_','l','i','g','h','t',16,0};
    req[2]=sizeof req-3;
    if(!rc)rc=send_request(id,req,sizeof req);
    printf("light discovery request status=%d\n",rc);
    if(!rc){
       sleep(3);
       struct dma_buf_sync sync={.flags=DMA_BUF_SYNC_START|DMA_BUF_SYNC_READ};
       if(ioctl(dmabuf,DMA_BUF_IOCTL_SYNC,&sync))perror("read sync");
       unsigned k=0;
       for(unsigned i=0;i<N;i++)if(data[i])k=i+1;
       printf("light discovery response extent=%u\n",k);
       for(unsigned i=0;i<k&&i<160;i++)printf("%02x",data[i]);
       puts("");
       sync.flags=DMA_BUF_SYNC_END|DMA_BUF_SYNC_READ;
       ioctl(dmabuf,DMA_BUF_IOCTL_SYNC,&sync);
    }
    struct fastrpc_invoke_args del[]={BUF(&id,4)};
    printf("delete status=%d\n",rpc(0x04010000,del));
    return rc;
}
int main(void) {
    const char *fdtext=getenv("HEXAGONRPC_FD");
    if(!fdtext)return sizeof(struct fastrpc_invoke)==16?0:1;
    setvbuf(stdout,NULL,_IOLBF,0);
    fd=atoi(fdtext);
    if(fd<3||fd>=256)return 3;
    sleep(2);
    char err[256]={0};
    const char *name="file:///libsns_direct_channel_skel.so?sns_direct_channel_skel_handle_invoke&_modver=1.0&_dom=adsp";
    if(hexagonrpc_open(fd,name,&h,sizeof err,err)){
        printf("direct channel open failed: %.230s\n",err);return 2;
    }
    puts("direct channel open OK");
    int rc=1;
    struct fastrpc_alloc_dma_buf dma={.size=N};
    if(ioctl(fd,FASTRPC_IOCTL_ALLOC_DMA_BUFF,&dma)){perror("alloc");goto done;}
    unsigned char *buf=mmap(NULL,N,PROT_READ|PROT_WRITE,MAP_SHARED,dma.fd,0);
    if(buf==MAP_FAILED){perror("mmap");goto closebuf;}
    memset(buf,0,N);
    struct fastrpc_mem_map m={.fd=dma.fd,.flags=FASTRPC_MAP_FD_DELAYED,.length=N,.vaddrin=(uintptr_t)buf};
    int mapped=ioctl(fd,FASTRPC_IOCTL_MEM_MAP,&m);printf("map dma status=%d\n",mapped);if(mapped){if(mapped<0)perror("map dma");goto unmap;}
    rc=run(dma.fd,buf);
    struct fastrpc_mem_unmap u={.fd=dma.fd,.length=N,.vaddr=m.vaddrout};
    if(ioctl(fd,FASTRPC_IOCTL_MEM_UNMAP,&u))perror("unmap dma");
unmap: munmap(buf,N);
closebuf:close(dma.fd);
done: hexagonrpc_close(fd,h);
    puts("direct channel closed");
    return rc?1:0;
}
