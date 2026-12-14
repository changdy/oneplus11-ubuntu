#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <time.h>
#include <sys/ioctl.h>
#include <misc/fastrpc.h>
#include <libhexagonrpc/handle.h>
#define NANO 1000000000LL
struct request { uint32_t proc; uint32_t padding; int64_t offset; };
static long long ns(uint64_t counter, uint64_t freq) {
    return counter/freq*NANO+(counter%freq*NANO+freq/2)/freq;
}
int main(int argc, char **argv) {
    struct timespec now;
    uint64_t ticks,hz;
    int fd;
    uint32_t hdl=0;
    char err[256]={0};
    const char *name="file:///libsns_remote_proc_state_skel.so?sns_remote_proc_state_skel_handle_invoke&_modver=1.0&_dom=adsp";
    if (!getenv("HEXAGONRPC_FD")) return ns(19200000+9600000,19200000)==1500000000LL && sizeof(struct request)==16 ? 0:1;
    if (argc!=1) return 4;
    fd=atoi(getenv("HEXAGONRPC_FD"));
    if (fd<3 || fd>=256) return 4;
    sleep(2);
    if(hexagonrpc_open(fd,name,&hdl,sizeof(err),err)) {
        printf("Sensor timer open failed %.250s\n",err);return 2;
    }
    if(clock_gettime(CLOCK_BOOTTIME,&now))return 3;
    asm volatile("isb; mrs %0, cntvct_el0" : "=r"(ticks));
    asm volatile("mrs %0, cntfrq_el0" : "=r"(hz));
    if(hz!=19200000) {printf("unexpected freq %lu\n",hz);hexagonrpc_close(fd,hdl);return 3;}
    struct request r={2,0,now.tv_sec*NANO+now.tv_nsec-ns(ticks,hz)};
    struct fastrpc_invoke_args arg={.ptr=(uintptr_t)&r,.length=sizeof(r),.fd=-1};
    struct fastrpc_invoke call={.handle=hdl,.sc=0x02010000,.args=(uintptr_t)&arg};
    int rc=ioctl(fd,FASTRPC_IOCTL_INVOKE,&call);
    printf("Sensor clock alignment offset=%ld ns result=%d\n",r.offset,rc);
    if (rc<0)perror("align");
    hexagonrpc_close(fd,hdl);
    return rc?1:0;
}
