/* Run one quantized ReLU through QAIRT's HTP backend, with a CPU control. */
#include <dlfcn.h>
#include <inttypes.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "HTP/QnnHtpCommon.h"
#if __has_include("HTP/QnnHtpDeviceConfigShared.h")
#include "HTP/QnnHtpDeviceConfigShared.h"
#else
#include "HTP/QnnHtpDevice.h"
#endif
#include "HTP/QnnHtpProfile.h"
#include "QnnInterface.h"
#include "QnnOpDef.h"
#include "QnnSdkBuildId.h"

enum { CPU_BACKEND_ID = 3, ELEMENTS = 32, QUANTIZED_ZERO = 128 };

static void log_message(const char *format, QnnLog_Level_t level, uint64_t timestamp,
                        va_list args)
{
    fprintf(stderr, "QAIRT[%d:%" PRIu64 "] ", level, timestamp);
    vfprintf(stderr, format, args);
    fputc('\n', stderr);
}

static bool check(Qnn_ErrorHandle_t status, const char *step)
{
    fprintf(stderr, "%s: %" PRIu64 " (code %" PRIu64 ")\n", step,
            (uint64_t)status, (uint64_t)QNN_GET_ERROR_CODE(status));
    return status == QNN_SUCCESS;
}

static Qnn_Tensor_t make_tensor(const char *name, Qnn_TensorType_t type, uint32_t *dimensions)
{
    Qnn_Tensor_t tensor = QNN_TENSOR_INIT;
    tensor.v1.name = name;
    tensor.v1.type = type;
    tensor.v1.dataFormat = QNN_TENSOR_DATA_FORMAT_FLAT_BUFFER;
    tensor.v1.dataType = QNN_DATATYPE_UFIXED_POINT_8;
    tensor.v1.quantizeParams.encodingDefinition = QNN_DEFINITION_DEFINED;
    tensor.v1.quantizeParams.quantizationEncoding = QNN_QUANTIZATION_ENCODING_SCALE_OFFSET;
    tensor.v1.quantizeParams.scaleOffsetEncoding = (Qnn_ScaleOffset_t){1.0f, -QUANTIZED_ZERO};
    tensor.v1.rank = 4;
    tensor.v1.dimensions = dimensions;
    tensor.v1.memType = QNN_TENSORMEMTYPE_RAW;
    return tensor;
}

/* Only the graphExecute call receives this fresh profile. Host RPC, graph
 * preparation and simulator estimates do not count as accelerator time. */
static bool has_accel_time(const QNN_INTERFACE_VER_TYPE *api,
                           const QnnProfile_EventId_t *ids, uint32_t count)
{
    for (uint32_t i = 0; i < count; ++i) {
        QnnProfile_EventData_t event = QNN_PROFILE_EVENT_DATA_INIT;
        if (api->profileGetEventData(ids[i], &event) != QNN_SUCCESS)
            return false;
        if (event.value > 0 &&
            ((event.type == QNN_HTP_PROFILE_EVENTTYPE_GRAPH_EXECUTE_ACCEL_TIME_CYCLE &&
              event.unit == QNN_PROFILE_EVENTUNIT_CYCLES) ||
             (event.type == QNN_HTP_PROFILE_EVENTTYPE_GRAPH_EXECUTE_ACCEL_TIME_MICROSEC &&
              event.unit == QNN_PROFILE_EVENTUNIT_MICROSEC))) {
            fprintf(stderr, "HTP execute type=%u unit=%u value=%" PRIu64 "\n",
                    event.type, event.unit, (uint64_t)event.value);
            return true;
        }
        const QnnProfile_EventId_t *children = NULL;
        uint32_t n = 0;
        if (api->profileGetSubEvents(ids[i], &children, &n) == QNN_SUCCESS &&
            n && has_accel_time(api, children, n))
            return true;
    }
    return false;
}

static bool run_relu(const QNN_INTERFACE_VER_TYPE *api, Qnn_ContextHandle_t context,
                     Qnn_ProfileHandle_t profile)
{
    uint32_t dimensions[] = {1, 1, 1, ELEMENTS};
    Qnn_Tensor_t input = make_tensor("input", QNN_TENSOR_TYPE_APP_WRITE, dimensions);
    Qnn_Tensor_t output = make_tensor("output", QNN_TENSOR_TYPE_APP_READ, dimensions);
    Qnn_GraphHandle_t graph = NULL;
    Qnn_OpConfig_t relu = QNN_OPCONFIG_INIT;
    relu.v1.name = "relu";
    relu.v1.packageName = QNN_OP_PACKAGE_NAME_QTI_AISW;
    relu.v1.typeName = QNN_OP_RELU;
    relu.v1.numOfInputs = 1;
    relu.v1.inputTensors = &input;
    relu.v1.numOfOutputs = 1;
    relu.v1.outputTensors = &output;

    if (!check(api->graphCreate(context, "salami_relu", NULL, &graph), "graphCreate") ||
        !check(api->tensorCreateGraphTensor(graph, &input), "input tensor") ||
        !check(api->tensorCreateGraphTensor(graph, &output), "output tensor") ||
        !check(api->graphAddNode(graph, relu), "graphAddNode") ||
        !check(api->graphFinalize(graph, NULL, NULL), "graphFinalize"))
        return false;

    uint8_t values[ELEMENTS];
    uint8_t result[ELEMENTS] = {0};
    for (size_t i = 0; i < ELEMENTS; ++i)
        values[i] = QUANTIZED_ZERO - ELEMENTS / 2 + i;
    input.v1.clientBuf = (Qnn_ClientBuffer_t){values, sizeof(values)};
    output.v1.clientBuf = (Qnn_ClientBuffer_t){result, sizeof(result)};
    if (!check(api->graphExecute(graph, &input, 1, &output, 1, profile, NULL), "graphExecute"))
        return false;

    for (size_t i = 0; i < ELEMENTS; ++i) {
        uint8_t expected = values[i] < QUANTIZED_ZERO ? QUANTIZED_ZERO : values[i];
        if (result[i] != expected) {
            fprintf(stderr, "output[%zu]: expected %u, got %u\n", i, expected, result[i]);
            return false;
        }
    }
    if (profile) {
        const QnnProfile_EventId_t *ids = NULL;
        uint32_t count = 0;
        if (!check(api->profileGetEvents(profile, &ids, &count), "profileGetEvents") ||
            !has_accel_time(api, ids, count)) {
            fprintf(stderr, "Missing positive HTP accelerator execution time\n");
            return false;
        }
    }
    return true;
}

int main(int argc, char **argv)
{
    bool no_log = argc > 3 && !strcmp(argv[3], "--no-log");
    bool timed = argc > 3 && !strcmp(argv[argc - 1], "--require-htp-time");
    if (argc != 3 + no_log + timed || (strcmp(argv[2], "cpu") && strcmp(argv[2], "htp")) ||
        (timed && strcmp(argv[2], "htp"))) {
        fprintf(stderr, "Usage: %s BACKEND_LIBRARY cpu|htp [--no-log] [--require-htp-time]\n", argv[0]);
        return EXIT_FAILURE;
    }
    bool htp = !strcmp(argv[2], "htp");
    void *library = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!library) {
        fprintf(stderr, "dlopen: %s\n", dlerror());
        return EXIT_FAILURE;
    }

    int result = EXIT_FAILURE;
    typedef Qnn_ErrorHandle_t (*GetProviders)(const QnnInterface_t ***, uint32_t *);
    GetProviders get_providers = (GetProviders)dlsym(library, "QnnInterface_getProviders");
    const QnnInterface_t **providers = NULL;
    uint32_t count = 0;
    if (!get_providers) {
        fprintf(stderr, "dlsym: %s\n", dlerror());
        goto done;
    }
    if (!check(get_providers(&providers, &count), "getProviders"))
        goto done;

    const QnnInterface_t *provider = NULL;
    for (uint32_t i = 0; i < count; ++i) {
        const Qnn_Version_t version = providers[i]->apiVersion.coreApiVersion;
        if (providers[i]->backendId == (htp ? QNN_BACKEND_ID_HTP : CPU_BACKEND_ID) &&
            version.major == QNN_API_VERSION_MAJOR && version.minor >= QNN_API_VERSION_MINOR) {
            provider = providers[i];
            break;
        }
    }
    if (!provider) {
        fprintf(stderr, "No compatible %s backend provider\n", argv[2]);
        goto done;
    }

    const QNN_INTERFACE_VER_TYPE *api = &provider->QNN_INTERFACE_VER_NAME;
    Qnn_LogHandle_t logger = NULL;
    Qnn_DeviceHandle_t device = NULL;
    Qnn_BackendHandle_t backend = NULL;
    Qnn_ContextHandle_t context = NULL;
    Qnn_ProfileHandle_t profile = NULL;
    const char *build = NULL;
    if (!check(api->backendGetBuildId(&build), "backendGetBuildId"))
        goto free_handles;
    fprintf(stderr, "QAIRT headers %s, backend %s (id %u)\n", QNN_SDK_BUILD_ID, build,
            provider->backendId);
    if (!no_log && !check(api->logCreate(log_message, QNN_LOG_LEVEL_VERBOSE, &logger), "logCreate"))
        goto free_handles;

    if (htp) {
        QnnHtpDevice_CustomConfig_t htp_options[] = {
            {.option = QNN_HTP_DEVICE_CONFIG_OPTION_SOC, .socModel = QNN_SOC_MODEL_SM8550},
            {.option = QNN_HTP_DEVICE_CONFIG_OPTION_ARCH, .arch = {0, QNN_HTP_DEVICE_ARCH_V73}},
            {.option = QNN_HTP_DEVICE_CONFIG_OPTION_SIGNEDPD, .useSignedProcessDomain = {0, false}},
        };
        QnnDevice_Config_t options[] = {
            {.option = QNN_DEVICE_CONFIG_OPTION_CUSTOM, .customConfig = &htp_options[0]},
            {.option = QNN_DEVICE_CONFIG_OPTION_CUSTOM, .customConfig = &htp_options[1]},
            {.option = QNN_DEVICE_CONFIG_OPTION_CUSTOM, .customConfig = &htp_options[2]},
        };
        const QnnDevice_Config_t *configs[] = {&options[0], &options[1], &options[2], NULL};
        if (!check(api->deviceCreate(logger, configs, &device), "deviceCreate v73 unsigned PD"))
            goto free_handles;
    }

    if (check(api->backendCreate(logger, NULL, &backend), "backendCreate") &&
        check(api->contextCreate(backend, device, NULL, &context), "contextCreate") &&
        (!timed || (check(api->profileCreate(backend, QNN_PROFILE_LEVEL_DETAILED, &profile),
                          "profileCreate") && profile)) &&
        run_relu(api, context, profile)) {
        result = EXIT_SUCCESS;
    }

free_handles:
    if (context && !check(api->contextFree(context, NULL), "contextFree"))
        result = EXIT_FAILURE;
    if (profile && !check(api->profileFree(profile), "profileFree"))
        result = EXIT_FAILURE;
    if (backend && !check(api->backendFree(backend), "backendFree"))
        result = EXIT_FAILURE;
    if (device && !check(api->deviceFree(device), "deviceFree"))
        result = EXIT_FAILURE;
    if (logger && !check(api->logFree(logger), "logFree"))
        result = EXIT_FAILURE;
done:
    dlclose(library);
    if (result == EXIT_SUCCESS)
        printf("PASS %s ReLU, %d exact outputs\n", argv[2], ELEMENTS);
    return result;
}
