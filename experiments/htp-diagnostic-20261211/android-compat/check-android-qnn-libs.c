#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>

int main(void)
{
    const char *const libraries[] = {"libcdsprpc.so", "libQnnHtpV73Stub.so", "libQnnHtp.so"};
    const char *const symbols[] = {"remote_handle64_open", "remote_handle64_invoke", "remote_session_control"};
    void *handles[3] = {0};
    int result = EXIT_FAILURE;

    for (size_t i = 0; i < sizeof(libraries) / sizeof(libraries[0]); ++i) {
        handles[i] = dlopen(libraries[i], RTLD_NOW | RTLD_LOCAL);
        if (!handles[i]) {
            fprintf(stderr, "dlopen %s: %s\n", libraries[i], dlerror());
            goto done;
        }
        printf("Loaded %s\n", libraries[i]);
    }

    for (size_t i = 0; i < sizeof(symbols) / sizeof(symbols[0]); ++i) {
        if (!dlsym(handles[0], symbols[i])) {
            fprintf(stderr, "Missing FastRPC symbol %s: %s\n", symbols[i], dlerror());
            goto done;
        }
        printf("Resolved %s\n", symbols[i]);
    }
    result = EXIT_SUCCESS;

done:
    for (size_t i = sizeof(handles) / sizeof(handles[0]); i > 0; --i)
        if (handles[i - 1])
            dlclose(handles[i - 1]);
    return result;
}
