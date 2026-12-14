#include <inttypes.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>

#include "onnxruntime_c_api.h"

static const OrtApi *ort;
static const char provider[] = "QNNExecutionProvider";

static void fail(const char *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    vfprintf(stderr, format, arguments);
    va_end(arguments);
    fputc('\n', stderr);
    exit(1);
}

static void check(OrtStatus *status) {
    if (status)
        fail("ORT: %s", ort->GetErrorMessage(status));
}

static void path(char buffer[4096], const char *folder, const char *name) {
    if (snprintf(buffer, 4096, "%s/%s", folder, name) >= 4096)
        fail("Path is too long: %s/%s", folder, name);
}

static FILE *open_file(const char *name, const char *mode) {
    FILE *stream = fopen(name, mode);
    if (!stream)
        fail("Could not open %s", name);
    return stream;
}

static double now(void) {
    struct timespec time;
    if (clock_gettime(CLOCK_MONOTONIC, &time))
        fail("Could not read CLOCK_MONOTONIC");
    return time.tv_sec + time.tv_nsec / 1e9;
}

static const OrtEpDevice *qnn_device(OrtEnv *env, const char *library,
                                    OrtHardwareDeviceType expected) {
    const OrtEpDevice *const *devices;
    size_t count;
    check(ort->RegisterExecutionProviderLibrary(env, provider, library));
    check(ort->GetEpDevices(env, &devices, &count));
    const OrtEpDevice *selected = NULL, *cpu_descriptor = NULL;
    for (size_t index = 0; index < count; index++) {
        const OrtEpDevice *device = devices[index];
        const char *name = ort->EpDevice_EpName(device);
        OrtHardwareDeviceType type = ort->HardwareDevice_Type(ort->EpDevice_Device(device));
        printf("device\t%s\t%d\n", name, type);
        if (strcmp(name, provider))
            continue;
        if (!selected && type == expected)
            selected = device;
        if (!cpu_descriptor && type == OrtHardwareDeviceType_CPU)
            cpu_descriptor = device;
    }
    if (selected)
        return selected;
    if (expected == OrtHardwareDeviceType_NPU && cpu_descriptor) {
        printf("device_selection\tQNN registration via CPU descriptor; backend path selects HTP\n");
        return cpu_descriptor;
    }
    fail("No %s device with hardware type %d", provider, expected);
    return NULL;
}

static size_t record_assignments(OrtSession *session, const char *folder) {
    char filename[4096];
    path(filename, folder, "assignment.tsv");
    FILE *table = open_file(filename, "w");
    fputs("provider\tpartition\tdomain\toperator\tname\n", table);
    const OrtEpAssignedSubgraph *const *partitions;
    size_t count, qnn_nodes = 0, cpu_nodes = 0;
    check(ort->Session_GetEpGraphAssignmentInfo(session, &partitions, &count));
    for (size_t index = 0; index < count; index++) {
        const char *ep;
        const OrtEpAssignedNode *const *nodes;
        size_t node_count;
        check(ort->EpAssignedSubgraph_GetEpName(partitions[index], &ep));
        check(ort->EpAssignedSubgraph_GetNodes(partitions[index], &nodes, &node_count));
        if (!strcmp(ep, provider))
            qnn_nodes += node_count;
        if (!strcmp(ep, "CPUExecutionProvider"))
            cpu_nodes += node_count;
        for (size_t node = 0; node < node_count; node++) {
            const char *name, *domain, *op;
            check(ort->EpAssignedNode_GetName(nodes[node], &name));
            check(ort->EpAssignedNode_GetDomain(nodes[node], &domain));
            check(ort->EpAssignedNode_GetOperatorType(nodes[node], &op));
            fprintf(table, "%s\t%zu\t%s\t%s\t%s\n", ep, index, domain, op, name);
        }
    }
    if (fclose(table))
        fail("Could not write %s", filename);
    printf("assignment\tQNNExecutionProvider=%zu\tCPUExecutionProvider=%zu\n", qnn_nodes, cpu_nodes);
    return qnn_nodes;
}

static void save_output(const char *folder, FILE *table, size_t index,
                        const char *name, OrtValue *output) {
    OrtTensorTypeAndShapeInfo *info;
    ONNXTensorElementDataType type;
    size_t count, rank;
    int64_t dims[8];
    void *values;
    check(ort->GetTensorTypeAndShape(output, &info));
    check(ort->GetTensorElementType(info, &type));
    check(ort->GetTensorShapeElementCount(info, &count));
    check(ort->GetDimensionsCount(info, &rank));
    if (type != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT || !count || rank > 8)
        fail("Unexpected tensor type or shape for %s", name);
    check(ort->GetDimensions(info, dims, rank));
    ort->ReleaseTensorTypeAndShapeInfo(info);
    check(ort->GetTensorMutableData(output, &values));
    char filename[4096], basename[40];
    snprintf(basename, sizeof(basename), "%zu.f32", index);
    path(filename, folder, basename);
    FILE *stream = open_file(filename, "wb");
    if (fwrite(values, sizeof(float), count, stream) != count || fclose(stream))
        fail("Could not write %s", filename);
    fprintf(table, "%s\t%s\t", name, basename);
    for (size_t dim = 0; dim < rank; dim++)
        fprintf(table, "%s%" PRId64, dim ? "," : "", dims[dim]);
    fputc('\n', table);
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (argc != 7 && argc != 8)
        fail("usage: buffalo-ort {cpu|htp|qnn-cpu} {detection|recognition} MODEL INPUT RESULTS LIBDIR [no-profile]");
    const char *mode = argv[1], *task = argv[2], *model = argv[3], *input = argv[4];
    const char *results = argv[5], *libs = argv[6];
    bool qnn = strcmp(mode, "cpu") != 0;
    bool htp = !strcmp(mode, "htp");
    bool qnn_profile = argc == 7;
    if ((qnn && !htp && strcmp(mode, "qnn-cpu")) ||
        (argc == 8 && strcmp(argv[7], "no-profile")))
        fail("Unknown mode or profiling option");
    bool detection = !strcmp(task, "detection");
    if (!detection && strcmp(task, "recognition"))
        fail("Unknown task: %s", task);
    int64_t size = detection ? 640 : 112;

    const OrtApiBase *base = OrtGetApiBase();
    ort = base->GetApi(ORT_API_VERSION);
    if (!ort)
        fail("ORT does not support API %d", ORT_API_VERSION);
    printf("runtime\tORT=%s\tmode=%s\ttask=%s\tqnn_profile=%d\n",
           base->GetVersionString(), mode, task, htp && qnn_profile);
    OrtEnv *env;
    OrtSessionOptions *options;
    check(ort->CreateEnv(ORT_LOGGING_LEVEL_WARNING, "buffalo-v2", &env));
    check(ort->CreateSessionOptions(&options));
    check(ort->SetIntraOpNumThreads(options, 2));
    check(ort->SetInterOpNumThreads(options, 1));
    const char *config = getenv("SALAMI_BUFFALO_CONFIG");
    if (!config)
        config = "default";
    if (!strcmp(config, "fp16")) {
        check(ort->AddSessionConfigEntry(options, "ep.qnnexecutionprovider.enable_htp_fp16_precision", "1"));
    } else if (!strcmp(config, "finalize1")) {
        check(ort->AddSessionConfigEntry(options, "ep.qnnexecutionprovider.htp_graph_finalization_optimization_mode", "1"));
    } else if (!strcmp(config, "no-basic")) {
        check(ort->SetSessionGraphOptimizationLevel(options, ORT_DISABLE_ALL));
    } else if (strcmp(config, "default")) {
        fail("Unknown config: %s", config);
    }
    if (strcmp(config, "no-basic"))
        check(ort->SetSessionGraphOptimizationLevel(options, ORT_ENABLE_BASIC));
    printf("config\t%s\n", config);
    const char *dump = getenv("SALAMI_BUFFALO_DUMP");
    if (qnn && dump && !strcmp(dump, "1")) {
        check(ort->AddSessionConfigEntry(options, "ep.qnnexecutionprovider.dump_qnn_ep_input_graph", "1"));
        check(ort->AddSessionConfigEntry(options, "ep.qnnexecutionprovider.dump_qnn_ep_input_graph_dir", results));
        check(ort->AddSessionConfigEntry(options, "ep.qnnexecutionprovider.dump_json_qnn_graph", "1"));
        check(ort->AddSessionConfigEntry(options, "ep.qnnexecutionprovider.json_qnn_graph_dir", results));
    }
    check(ort->AddSessionConfigEntry(options, "session.record_ep_graph_assignment_info", "1"));
    check(ort->AddFreeDimensionOverrideByName(options, "batch", 1));
    if (detection) {
        check(ort->AddFreeDimensionOverrideByName(options, "height", size));
        check(ort->AddFreeDimensionOverrideByName(options, "width", size));
    }

    char ort_profile[4096], qnn_events[4096], plugin[4096], backend[4096];
    path(ort_profile, results, "ort");
    check(ort->EnableProfiling(options, ort_profile));
    if (qnn) {
        path(plugin, libs, "libonnxruntime_providers_qnn.so");
        path(backend, "/probe/lib", htp ? "libQnnHtp.so" : "libQnnCpu.so");
        printf("qnn_backend\t%s\n", backend);
        path(qnn_events, results, "qnn.csv");
        const OrtEpDevice *device = qnn_device(env, plugin,
            htp ? OrtHardwareDeviceType_NPU : OrtHardwareDeviceType_CPU);
        const char *keys[] = {"backend_path", "soc_model", "htp_arch", "profiling_level", "profiling_file_path"};
        const char *values[] = {backend, "43", "73", "basic", qnn_events};
        check(ort->SessionOptionsAppendExecutionProvider_V2(options, env, &device, 1,
              keys, values, htp ? (qnn_profile ? 5 : 3) : 1));
    }

    double start = now();
    OrtSession *session;
    check(ort->CreateSession(env, model, options, &session));
    printf("session_create_s\t%.6f\n", now() - start);
    size_t assigned = record_assignments(session, results);
    OrtAllocator *allocator;
    size_t in_count, out_count;
    check(ort->GetAllocatorWithDefaultOptions(&allocator));
    check(ort->SessionGetInputCount(session, &in_count));
    check(ort->SessionGetOutputCount(session, &out_count));
    if (in_count != 1 || out_count < 1 || out_count > 9)
        fail("Unexpected input/output count: %zu/%zu", in_count, out_count);
    char *input_name, *output_names[9];
    const char *names[9];
    check(ort->SessionGetInputName(session, 0, allocator, &input_name));
    if (strcmp(input_name, "image"))
        fail("Unexpected input: %s", input_name);
    for (size_t index = 0; index < out_count; index++) {
        check(ort->SessionGetOutputName(session, index, allocator, &output_names[index]));
        names[index] = output_names[index];
    }
    OrtTypeInfo *type_info;
    const OrtTensorTypeAndShapeInfo *input_info;
    ONNXTensorElementDataType type;
    size_t rank, elements;
    int64_t dims[4];
    check(ort->SessionGetInputTypeInfo(session, 0, &type_info));
    check(ort->CastTypeInfoToTensorInfo(type_info, &input_info));
    if (!input_info)
        fail("Expected a tensor input");
    check(ort->GetTensorElementType(input_info, &type));
    check(ort->GetDimensionsCount(input_info, &rank));
    if (rank != 4 || (type != ONNX_TENSOR_ELEMENT_DATA_TYPE_UINT8 && type != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT))
        fail("Expected a rank-4 uint8 or float32 input");
    check(ort->GetDimensions(input_info, dims, rank));
    check(ort->GetTensorShapeElementCount(input_info, &elements));
    if (!elements || elements > 8 * 1024 * 1024)
        fail("Unexpected input element count: %zu", elements);
    ort->ReleaseTypeInfo(type_info);
    size_t bytes = elements * (type == ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT ? sizeof(float) : 1);
    void *pixels = malloc(bytes);
    if (!pixels)
        fail("Out of memory");
    FILE *stream = open_file(input, "rb");
    if (fread(pixels, 1, bytes, stream) != bytes || fgetc(stream) != EOF || ferror(stream))
        fail("Expected exactly %zu input bytes in %s", bytes, input);
    fclose(stream);
    printf("input\t%s\ttype=%d\tshape=%" PRId64 ",%" PRId64 ",%" PRId64 ",%" PRId64 "\tbytes=%zu\n",
           input_name, type, dims[0], dims[1], dims[2], dims[3], bytes);

    OrtMemoryInfo *memory;
    OrtValue *tensor, *output[9] = {0};
    check(ort->CreateCpuMemoryInfo(OrtArenaAllocator, OrtMemTypeDefault, &memory));
    check(ort->CreateTensorWithDataAsOrtValue(memory, pixels, bytes, dims, rank, type, &tensor));
    const char *input_names[] = {input_name};
    const OrtValue *inputs[] = {tensor};
    int runs = qnn ? 3 : 1;
    for (int iteration = 0; iteration < runs; iteration++) {
        start = now();
        check(ort->Run(session, NULL, input_names, inputs, 1, names, out_count, output));
        printf("run_s\t%d\t%.6f\n", iteration + 1, now() - start);
        if (iteration + 1 < runs) {
            for (size_t index = 0; index < out_count; index++) {
                ort->ReleaseValue(output[index]);
                output[index] = NULL;
            }
        }
    }
    char table_path[4096];
    path(table_path, results, "outputs.tsv");
    FILE *table = open_file(table_path, "w");
    fputs("name\tfile\tshape\n", table);
    for (size_t index = 0; index < out_count; index++) {
        save_output(results, table, index, names[index], output[index]);
        ort->ReleaseValue(output[index]);
        check(ort->AllocatorFree(allocator, output_names[index]));
    }
    if (fclose(table))
        fail("Could not write %s", table_path);
    char *profile_name;
    check(ort->SessionEndProfiling(session, allocator, &profile_name));
    printf("ort_profile\t%s\n", profile_name);
    check(ort->AllocatorFree(allocator, profile_name));
    check(ort->AllocatorFree(allocator, input_name));
    ort->ReleaseValue(tensor);
    ort->ReleaseMemoryInfo(memory);
    ort->ReleaseSession(session);
    ort->ReleaseSessionOptions(options);
    if (qnn)
        check(ort->UnregisterExecutionProviderLibrary(env, provider));
    ort->ReleaseEnv(env);
    free(pixels);
    struct rusage usage;
    if (!getrusage(RUSAGE_SELF, &usage))
        printf("peak_rss_kib\t%ld\n", usage.ru_maxrss);
    if (htp && !assigned)
        fail("HTP mode produced no QNN graph assignment");
    return 0;
}
