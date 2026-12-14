#define _GNU_SOURCE
#include <errno.h>
#include <inttypes.h>
#include <poll.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

#include "onnxruntime_c_api.h"

static const OrtApi *ort;
static OrtAllocator *allocator;
static volatile sig_atomic_t stopping;
static const char provider[] = "QNNExecutionProvider";
static const char *input_names[] = {"image"};

typedef struct {
    const char *name;
    int64_t dims[3];
} Output;

typedef struct {
    const char *name;
    uint32_t id;
    int64_t input_dims[4];
    size_t assigned_nodes;
    size_t output_count;
    Output outputs[9];
    OrtSession *session;
    OrtValue *input;
    float *pixels;
    uint32_t input_size;
    uint32_t output_size;
} Model;

static Model models[] = {
    {
        .name = "detection", .id = 1, .input_dims = {1, 3, 640, 640},
        .assigned_nodes = 120, .output_count = 9,
        .outputs = {
            {"scores8", {1, 12800, 1}}, {"scores16", {1, 3200, 1}}, {"scores32", {1, 800, 1}},
            {"boxes8", {1, 12800, 4}}, {"boxes16", {1, 3200, 4}}, {"boxes32", {1, 800, 4}},
            {"kps8", {1, 12800, 10}}, {"kps16", {1, 3200, 10}}, {"kps32", {1, 800, 10}},
        },
    },
    {
        .name = "recognition", .id = 2, .input_dims = {1, 3, 112, 112},
        .assigned_nodes = 133, .output_count = 1, .outputs = {{"embedding", {1, 512, 0}}},
    },
};

static void stop(int sig) {
    (void)sig;
    stopping = 1;
}

static void fail(const char *message) {
    fprintf(stderr, "%s\n", message);
    exit(1);
}

static void check(OrtStatus *status) {
    if (status)
        fail(ort->GetErrorMessage(status));
}

static void path(char buffer[4096], const char *directory, const char *file) {
    if (snprintf(buffer, 4096, "%s/%s", directory, file) >= 4096)
        fail("Path is too long");
}

static const OrtEpDevice *register_qnn(OrtEnv *env, const char *libdir) {
    char plugin[4096];
    path(plugin, libdir, "libonnxruntime_providers_qnn.so");
    check(ort->RegisterExecutionProviderLibrary(env, provider, plugin));
    const OrtEpDevice *const *devices;
    size_t count;
    check(ort->GetEpDevices(env, &devices, &count));
    const OrtEpDevice *descriptor = NULL;
    for (size_t index = 0; index < count; index++) {
        const OrtEpDevice *device = devices[index];
        if (strcmp(ort->EpDevice_EpName(device), provider))
            continue;
        OrtHardwareDeviceType type = ort->HardwareDevice_Type(ort->EpDevice_Device(device));
        if (type == OrtHardwareDeviceType_NPU)
            return device;
        if (type == OrtHardwareDeviceType_CPU)
            descriptor = device;
    }
    if (!descriptor)
        fail("QNN device descriptor is unavailable");
    return descriptor;
}

static void assignments(const Model *model, bool htp, const char *profile_dir) {
    FILE *table = NULL;
    if (profile_dir) {
        char filename[4096];
        path(filename, profile_dir, "assignment.tsv");
        table = fopen(filename, "w");
        if (!table)
            fail("Could not open assignment.tsv");
        fputs("provider\tpartition\tdomain\toperator\tname\n", table);
    }
    const OrtEpAssignedSubgraph *const *partitions;
    size_t partition_count, qnn = 0, other = 0;
    check(ort->Session_GetEpGraphAssignmentInfo(model->session, &partitions, &partition_count));
    for (size_t index = 0; index < partition_count; index++) {
        const char *ep;
        const OrtEpAssignedNode *const *nodes;
        size_t count;
        check(ort->EpAssignedSubgraph_GetEpName(partitions[index], &ep));
        check(ort->EpAssignedSubgraph_GetNodes(partitions[index], &nodes, &count));
        if (!strcmp(ep, provider))
            qnn += count;
        else
            other += count;
        if (!table)
            continue;
        for (size_t node = 0; node < count; node++) {
            const char *domain, *op, *name;
            check(ort->EpAssignedNode_GetDomain(nodes[node], &domain));
            check(ort->EpAssignedNode_GetOperatorType(nodes[node], &op));
            check(ort->EpAssignedNode_GetName(nodes[node], &name));
            fprintf(table, "%s\t%zu\t%s\t%s\t%s\n", ep, index, domain, op, name);
        }
    }
    if (table && fclose(table))
        fail("Could not write assignment.tsv");
    printf("assignment\t%s\tQNNExecutionProvider=%zu\tother=%zu\n", model->name, qnn, other);
    if (htp && (qnn != model->assigned_nodes || other))
        fail("Unexpected HTP graph assignment");
}

static size_t tensor_size(const OrtTensorTypeAndShapeInfo *info, const int64_t *dims, size_t rank) {
    ONNXTensorElementDataType type;
    int64_t found_dims[4];
    size_t found_rank, count;
    check(ort->GetTensorElementType(info, &type));
    check(ort->GetDimensionsCount(info, &found_rank));
    if (type != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT || found_rank != rank)
        fail("Unexpected tensor type or rank");
    check(ort->GetDimensions(info, found_dims, rank));
    if (memcmp(dims, found_dims, rank * sizeof(*dims)))
        fail("Unexpected tensor shape");
    check(ort->GetTensorShapeElementCount(info, &count));
    return count * sizeof(float);
}

static size_t output_rank(const Output *output) {
    return output->dims[2] ? 3 : 2;
}

static size_t io_size(const Model *model, const char *name, const int64_t *dims, size_t rank, int index) {
    OrtTypeInfo *type;
    char *found_name;
    if (index < 0) {
        check(ort->SessionGetInputName(model->session, 0, allocator, &found_name));
        check(ort->SessionGetInputTypeInfo(model->session, 0, &type));
    } else {
        check(ort->SessionGetOutputName(model->session, (size_t)index, allocator, &found_name));
        check(ort->SessionGetOutputTypeInfo(model->session, (size_t)index, &type));
    }
    if (strcmp(name, found_name))
        fail("Unexpected tensor name");
    check(ort->AllocatorFree(allocator, found_name));
    const OrtTensorTypeAndShapeInfo *info;
    check(ort->CastTypeInfoToTensorInfo(type, &info));
    if (!info)
        fail("Expected tensor type info");
    size_t size = tensor_size(info, dims, rank);
    ort->ReleaseTypeInfo(type);
    return size;
}

static void load(Model *model, OrtEnv *env, const OrtEpDevice *device, const char *backend,
                 const char *directory, const char *profiles, OrtMemoryInfo *memory) {
    OrtSessionOptions *options;
    check(ort->CreateSessionOptions(&options));
    check(ort->SetIntraOpNumThreads(options, 2));
    check(ort->SetInterOpNumThreads(options, 1));
    check(ort->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_BASIC));
    check(ort->AddSessionConfigEntry(options, "session.record_ep_graph_assignment_info", "1"));
    check(ort->AddFreeDimensionOverrideByName(options, "batch", 1));
    if (model->id == 1) {
        check(ort->AddFreeDimensionOverrideByName(options, "height", model->input_dims[2]));
        check(ort->AddFreeDimensionOverrideByName(options, "width", model->input_dims[3]));
    }
    char model_profile[4096], ort_profile[4096], qnn_profile[4096];
    if (profiles) {
        path(model_profile, profiles, model->name);
        if (mkdir(model_profile, 0770))
            fail("Could not create model profile directory");
        path(ort_profile, model_profile, "ort");
        path(qnn_profile, model_profile, "qnn.csv");
        check(ort->EnableProfiling(options, ort_profile));
    }
    if (device) {
        const char *keys[] = {"backend_path", "soc_model", "htp_arch", "profiling_level", "profiling_file_path"};
        const char *values[] = {backend, "43", "73", "basic", qnn_profile};
        check(ort->SessionOptionsAppendExecutionProvider_V2(options, env, &device, 1, keys, values, profiles ? 5 : 3));
    }
    char model_dir[4096], filename[4096];
    path(model_dir, directory, model->name);
    path(filename, model_dir, "full-nchw.onnx");
    check(ort->CreateSession(env, filename, options, &model->session));
    ort->ReleaseSessionOptions(options);
    size_t inputs, outputs;
    check(ort->SessionGetInputCount(model->session, &inputs));
    check(ort->SessionGetOutputCount(model->session, &outputs));
    if (inputs != 1 || outputs != model->output_count)
        fail("Unexpected model input or output count");
    model->input_size = (uint32_t)io_size(model, input_names[0], model->input_dims, 4, -1);
    for (size_t index = 0; index < outputs; index++) {
        const Output *output = &model->outputs[index];
        model->output_size += (uint32_t)io_size(model, output->name, output->dims, output_rank(output), (int)index);
    }
    assignments(model, device != NULL, profiles ? model_profile : NULL);
    model->pixels = malloc(model->input_size);
    if (!model->pixels)
        fail("Could not allocate input buffer");
    check(ort->CreateTensorWithDataAsOrtValue(memory, model->pixels, model->input_size, model->input_dims, 4,
                                             ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT, &model->input));
}

typedef struct {
    char magic[4];
    uint32_t model;
    uint32_t length;
} Frame;

_Static_assert(sizeof(Frame) == 12 && sizeof(float) == 4 && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__,
               "IBF1 uses little-endian 32-bit words");

static int64_t now_ms(void) {
    struct timespec time;
    if (clock_gettime(CLOCK_MONOTONIC, &time))
        fail("Could not read CLOCK_MONOTONIC");
    return time.tv_sec * INT64_C(1000) + time.tv_nsec / 1000000;
}

static bool transfer(int fd, void *buffer, size_t length, bool sending, int64_t deadline) {
    char *cursor = buffer;
    while (length && !stopping) {
        int64_t remaining = deadline - now_ms();
        if (remaining <= 0)
            return false;
        struct pollfd poll_fd = {.fd = fd, .events = sending ? POLLOUT : POLLIN};
        int ready = poll(&poll_fd, 1, (int)remaining);
        if (ready < 0 && errno == EINTR)
            continue;
        if (ready <= 0)
            return false;
        ssize_t count = sending ? send(fd, cursor, length, MSG_NOSIGNAL) : recv(fd, cursor, length, 0);
        if (count < 0 && (errno == EAGAIN || errno == EINTR))
            continue;
        if (count <= 0)
            return false;
        cursor += count;
        length -= (size_t)count;
    }
    return length == 0;
}

static void infer(int fd, bool profiling) {
    Frame frame;
    int64_t deadline = now_ms() + 4000;
    if (!transfer(fd, &frame, sizeof(frame), false, deadline) || memcmp(frame.magic, "IBF1", 4) ||
        frame.model < 1 || frame.model > 2)
        return;
    Model *model = &models[frame.model - 1];
    if (frame.length != model->input_size || !transfer(fd, model->pixels, frame.length, false, deadline))
        return;

    const char *names[9];
    for (size_t index = 0; index < model->output_count; index++)
        names[index] = model->outputs[index].name;
    const OrtValue *inputs[] = {model->input};
    OrtValue *results[9] = {NULL};
    int64_t start = now_ms();
    OrtStatus *status = ort->Run(model->session, NULL, input_names, inputs, 1, names, model->output_count, results);
    if (status) {
        fprintf(stderr, "Inference error for %s: %s\n", model->name, ort->GetErrorMessage(status));
        ort->ReleaseStatus(status);
    } else {
        size_t lengths[9];
        void *data[9];
        for (size_t index = 0; index < model->output_count; index++) {
            OrtTensorTypeAndShapeInfo *info;
            const Output *output = &model->outputs[index];
            check(ort->GetTensorTypeAndShape(results[index], &info));
            lengths[index] = tensor_size(info, output->dims, output_rank(output));
            ort->ReleaseTensorTypeAndShapeInfo(info);
            check(ort->GetTensorMutableData(results[index], &data[index]));
        }
        frame.length = model->output_size;
        deadline = now_ms() + 4000;
        bool sent = transfer(fd, &frame, sizeof(frame), true, deadline);
        for (size_t index = 0; sent && index < model->output_count; index++)
            sent = transfer(fd, data[index], lengths[index], true, deadline);
        if (profiling)
            printf("inference\t%s\tinput_bytes=%" PRIu32 "\tms=%" PRId64 "\tdelivered=%d\n",
                   model->name, model->input_size, now_ms() - start, sent);
    }
    for (size_t index = 0; index < model->output_count; index++) {
        if (results[index])
            ort->ReleaseValue(results[index]);
    }
}

static int listen_at(const char *socket_path) {
    struct sockaddr_un address = {.sun_family = AF_UNIX};
    if (strlen(socket_path) >= sizeof(address.sun_path))
        fail("Socket path is too long");
    strcpy(address.sun_path, socket_path);
    int listener = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC | SOCK_NONBLOCK, 0);
    if (listener < 0)
        fail("Could not create Unix socket");
    if (bind(listener, (struct sockaddr *)&address, sizeof(address)))
        fail("Could not bind Unix socket");
    if (listen(listener, 16)) {
        unlink(socket_path);
        fail("Could not listen on Unix socket");
    }
    return listener;
}

int main(int argc, char **argv) {
    bool htp = argc > 1 && !strcmp(argv[1], "htp");
    if ((htp && argc != 6 && argc != 7) ||
        (!htp && ((argc != 4 && argc != 5) || strcmp(argv[1], "cpu"))))
        fail("usage: buffalo-service htp SOCKET MODEL_DIR PLUGIN_DIR HTP_BACKEND [PROFILES] or cpu SOCKET MODEL_DIR [PROFILES]");
    const char *profiles = (htp ? argc == 7 : argc == 5) ? argv[argc - 1] : NULL;
    setvbuf(stdout, NULL, _IOLBF, 0);
    umask(0007);
    signal(SIGTERM, stop);
    signal(SIGINT, stop);
    const OrtApiBase *base = OrtGetApiBase();
    ort = base->GetApi(ORT_API_VERSION);
    if (!ort)
        fail("ORT API is unavailable");
    printf("runtime\tORT=%s\tmode=%s\n", base->GetVersionString(), argv[1]);
    OrtEnv *env;
    OrtMemoryInfo *memory;
    check(ort->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "buffalo-service", &env));
    check(ort->GetAllocatorWithDefaultOptions(&allocator));
    check(ort->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memory));
    const OrtEpDevice *device = htp ? register_qnn(env, argv[4]) : NULL;
    for (size_t index = 0; index < 2; index++)
        load(&models[index], env, device, htp ? argv[5] : NULL, argv[3], profiles, memory);
    int listener = listen_at(argv[2]);
    printf("ready\t%s\n", argv[2]);
    while (!stopping) {
        struct pollfd poll_fd = {.fd = listener, .events = POLLIN};
        if (poll(&poll_fd, 1, 250) <= 0)
            continue;
        int fd = accept4(listener, NULL, NULL, SOCK_NONBLOCK | SOCK_CLOEXEC);
        if (fd < 0)
            continue;
        infer(fd, profiles != NULL);
        close(fd);
    }
    close(listener);
    unlink(argv[2]);
    for (size_t index = 0; index < 2; index++) {
        Model *model = &models[index];
        if (profiles) {
            char *filename;
            check(ort->SessionEndProfiling(model->session, allocator, &filename));
            printf("ort_profile\t%s\t%s\n", model->name, filename);
            check(ort->AllocatorFree(allocator, filename));
        }
        ort->ReleaseValue(model->input);
        ort->ReleaseSession(model->session);
        free(model->pixels);
    }
    ort->ReleaseMemoryInfo(memory);
    if (htp)
        check(ort->UnregisterExecutionProviderLibrary(env, provider));
    ort->ReleaseEnv(env);
    return 0;
}
