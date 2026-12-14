# PHB110 独立模型 HTP 验证

12 月 11 日，国行一加 11，COS15 831。Android 15 Bionic、FastRPC 1.0.10、QAIRT 2.51、ONNX Runtime Android 1.29.0 与 QNN EP 2.7.0 组合在 SM8550 的 Hexagon v73 上完成了独立模型推理。原生 Ubuntu QAIRT 后端不支持此处的型号 43。系统镜像不会安装或自动启动推理服务。

## 实机结果

[量化 ReLU 探针](../scripts/probe-salami-htp.c)的 32 个输出一致。关键条件包括原机 CDSP 固件、system_heap、Root PD 监听器和容器内的 `/vendor/dsp/cdsp/fastrpc_shell_unsigned_3`。已有的[临时 CDSP 入口](../scripts/probe-salami-cdsp-runtime.sh)可在 `--require-fastrpc --` 后运行有时限的测试命令，退出后执行回收。

原始 buffalo_l v2 模型在 HTP 上有硬件计时，但输出误差过大。把类型转换、NHWC 转 NCHW 和减去 127.5 放到 CPU 上后，12 月 11 日 20:15 实测如下。

| 测试 | 检测 | 特征提取 |
| --- | --- | --- |
| QNN 分配节点 | 120 | 133 |
| ORT 和 HTP 执行事件 | 各 3 次 | 各 3 次 |
| 与 CPU 的对照 | 分数头最大绝对差 0.00075445，后处理边框相同 | 固定裁剪，512 维向量余弦相似度 0.99999914 |

检测和识别用的是独立输入。尚未用一次实际 Immich `/predict` 请求串起检测、裁剪和识别。现有服务继续使用 CPU。原始证据保存在本地 `build/htp-diagnostic-20261211/android-compat/immich-ort/diagnostic-usb-20261211-201443/`。

## 复现和回放

仅在受控目录准备自有测试图片和模型。`$inputs` 包含 `portrait.jpg` 和 `cache/facial-recognition/buffalo_l/v2/{detection,recognition}/`，两个目录各有 `model.onnx` 和 `model.safetensors`。使用一张能检出单个人脸的图片。Python 环境使用 NumPy、Pillow、OpenCV、onnx 1.23.2、onnxruntime 1.29.0。`$ndk` 指向 NDK r27d 的 `toolchains/llvm/prebuilt/linux-x86_64`，`$ort` 包含同版 Android 头文件 `include/` 和 ARM64 运行库 `lib/`。

```bash
umask 077
p=scripts/probes/htp
mkdir "$payload"
python3 "$p/prepare.py" fixture "$inputs" "$payload"
python3 "$p/full-nchw.py" "$payload"
"$ndk/bin/clang" --target=aarch64-linux-android34 -std=c17 -O2 -Wall -Wextra -Werror \
    -I "$ort/include" "$p/buffalo-ort.c" -L "$ort/lib" -lonnxruntime -o "$payload/buffalo-ort"
```

[独立运行脚本](../scripts/probes/htp/run-models.sh)仅用于已准备好的实机临时环境。它要求本地已加载 `salami-bionic-qairt:android15-min`，原厂 shell 在 `$window/stock-shells/`，配套的 FastRPC、QAIRT 和 v73 库位于 `$window/lib/`、`$window/hexagon/`。将上述 payload 作为 `$window/immich/`，其 `lib/` 需包含配套的 ONNX Runtime、QNN EP 和 Android 兼容库。测试命令为 `SALAMI_BUFFALO_RESULTS="$results" bash scripts/probes/htp/run-models.sh live "$window"`。结果目录须为事先创建的空目录，使用绝对路径。模型、固件、图片、计算张量和日志均留在 Git 之外。

已有记录可在构建机直接复查。`$results` 是实机 `results/full-nchw`，`$cpu_results` 是配套的 `cpu-detection/` 和 `cpu-recognition/` 所在目录。数值和执行证据均需通过，CPU 运行及无效硬件计时不得算作 HTP 执行。

```bash
python3 "$p/compare.py" htp "$payload/cpu-reference" "$results"
python3 "$p/test-evidence.py" "$results" "$cpu_results"
python3 "$p/prepare.py" replay "$payload/portrait.jpg" "$results/detection" "$decoded"
python3 "$p/compare.py" faces "$payload/cpu-reference/face.json" "$decoded/faces.json"
```
