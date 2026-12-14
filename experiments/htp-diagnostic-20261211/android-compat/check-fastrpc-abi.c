#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/ioctl.h>

#ifdef FASTRPC_USERSPACE_HEADER
#include "fastrpc_ioctl.h"
typedef struct fastrpc_ioctl_invoke invoke_type;
typedef struct fastrpc_ioctl_init_create create_type;
#else
#include <misc/fastrpc.h>
typedef struct fastrpc_invoke invoke_type;
typedef struct fastrpc_init_create create_type;
#endif

#define SHOW_IOCTL(name) printf(#name " %#lx\n", (unsigned long)name)
#define SHOW_OFFSET(type, field) printf(#type "." #field " %zu\n", offsetof(type, field))

int main(void)
{
    SHOW_IOCTL(FASTRPC_IOCTL_ALLOC_DMA_BUFF);
    SHOW_IOCTL(FASTRPC_IOCTL_INVOKE);
    SHOW_IOCTL(FASTRPC_IOCTL_INIT_ATTACH);
    SHOW_IOCTL(FASTRPC_IOCTL_INIT_CREATE);
    SHOW_IOCTL(FASTRPC_IOCTL_MEM_MAP);
    SHOW_IOCTL(FASTRPC_IOCTL_MEM_UNMAP);
    SHOW_IOCTL(FASTRPC_IOCTL_GET_DSP_INFO);
    SHOW_OFFSET(invoke_type, handle);
    SHOW_OFFSET(invoke_type, sc);
    SHOW_OFFSET(invoke_type, args);
    SHOW_OFFSET(create_type, filelen);
    SHOW_OFFSET(create_type, attrs);
    SHOW_OFFSET(create_type, siglen);
    SHOW_OFFSET(create_type, file);
    SHOW_OFFSET(struct fastrpc_invoke_args, ptr);
    SHOW_OFFSET(struct fastrpc_invoke_args, length);
    SHOW_OFFSET(struct fastrpc_invoke_args, fd);
    SHOW_OFFSET(struct fastrpc_invoke_args, attr);
    SHOW_OFFSET(struct fastrpc_ioctl_capability, attribute_id);
    SHOW_OFFSET(struct fastrpc_ioctl_capability, capability);
    return 0;
}
