# PHB110 独立模型 HTP 验证

**2026-12-25 更新：原生 Ubuntu 环境下已完整打通 `immich-machine-learning:qnn`（`onnxruntime 1.31.1`、`onnxruntime-qnn 2.8.0` / QNN `2.52.0`）端到端 HTTP `/predict` 全链路 Hexagon v73 HTP 加速，并已安装启用常驻服务 `salami-cdsp-npu.service`。** 人脸检测/识别（`buffalo_l` v2）热身中位数 **`58.0 ms` vs CPU `605.3 ms`（10.4×）**、`box_delta=0.0 px`、`cosine=0.99996335`；智能搜索（`ViT-B-32__openai` v2）图像 **`48.3 ms` vs `151.4 ms`（3.1×）** `cos=0.99997015`、文本 **`31.0 ms` vs `100.2 ms`（3.2×）** `cos=0.99999533–95`；四颗模型均取得 QNN `qnn.csv` 硬件执行计时证明并通过冷重启复验。详见[2026-12-25 Immich NPU 端到端落地](#immich-原生-npu-端到端落地2026-12-25)。

**2026-12-24 更新：在私有挂载命名空间中将 `soc_id` 映射为 QCS8550（603）并提供 `/usr/lib` 只读 overlay 后，原生 Linux glibc 版 QAIRT `2.53.0.261127`（`aarch64-oe-linux-gcc11.2`）已在 PHB110 实机通过 Hexagon v73 HTP 量化 ReLU 严格硬件验证。** 详见下方[隔离命名空间真机验证](#隔离命名空间真机验证2026-12-24)。

此前截至 2026-12-16，未做型号映射的原生 Linux glibc 版 QAIRT 均未能在 PHB110 上初始化 HTP。真机直接调用了三个版本，ARM64 QEMU 检查了九个 SDK 的 27 种组合。共同阻塞点是 Linux 后端拒绝 SM8550 的 QNN 型号 43。原生 `buffalo_l` v2 模型精度与 Immich `/predict` 仍待独立验证，暂缓直接替换现有服务。Android Bionic 的独立模型结果单列在下方。

## 原生 Linux 真机验证

三次均用 `aarch64-oe-linux-gcc11.2`。每版分两个进程测试。第一个先创建日志，第二个用 `--no-log` 直接指定 SM8550、v73 和 unsigned PD。两列错误码来自不同进程。

| QAIRT 后端构建号 | logCreate | deviceCreate | 系统调用观测 |
| --- | --- | --- | --- |
| [2.34.0.250424201103_119471](../build/htp-glibc-20261216/live1.log) | 4000 | 14001 | 读到 SoC ID，未尝试打开 CDSP 或 system heap |
| [2.51.0.260929181845，12 月 11 日](firmware.md#ubuntu-宿主-htp-推理) | 4000 | 14002 | 成功打开 system heap，未打开 CDSP |
| [2.53.0.261127142438](../build/htp-glibc-20261216/live1.log) | 4000 | 14002 | 打开了 `/dev/fastrpc-cdsp-secure`，记录到的 DSP 信息查询在 ADSP 上 |

12 月 16 日 22:00:54 至 22:01:11（北京时间），PHB110 / 22811、COS15 831、内置 Ubuntu 26.04.1 ARM64 `phb110-ubuntu-userdata-20261205T050700Z`、Linux 7.3.5 split1。通过 USB NCM 核对设备树、SoC ID 519、固件、内核 notes、GPT 标志、两槽启动镜像、占用和前后两次启动日志。Ubuntu 未导出解锁和当前槽字段，经机主同意沿用[当天 15:21 的 Fastboot 已解锁 A 槽记录](../build/split-server-20261216-01/field/launch.log)。

用[临时 CDSP 探针](../scripts/probe-salami-cdsp-runtime.sh)加载已核验的 COS15 固件。CDSP 保持 running 10 秒，FastRPC 端点出现。从 `dsp_a` 只读提取并校验两份原厂 shell。两版各配同版头文件、HTP 库、Prepare、v73 Stub 和 Skel。四次均加载后端 ID 6，均以 1 退出。日志模式明确报 `Unsupported SoC model (SnapdragonModel): 43`。四次跟踪均未见 v73 Stub、Skel 或 QNN CPU 库打开尝试，均未到达图执行。外层脚本的退出码 0 表示采集和回收成功。

本轮没有加载本次开机尚未启用、无卸载入口的 `system_heap`。2.53 尝试访问了该节点。12 月 11 日 2.51 有可用 heap 时同样拒绝 43。下方隔离对照在相同的空设备目录下也能区分型号。2.53 在完整 DMA 和 Root PD 环境中的后续传输能力仍未验证。

CDSP 已恢复 offline，端点撤下，固件路径恢复为空，临时目录已删除。22:01:24 重新连接确认 ADSP、基带、SSH 和图形登录服务正常，失败单元为零。没有重启、刷写、改服务、访问相册或触发实屏测试。[测试载荷摘要](../build/htp-glibc-20261216/files.sha256) · [现场日志](../build/htp-glibc-20261216/live1.log) · [退出复核](../build/htp-glibc-20261216/postflight.log)

## Linux 构建对照与复现

从[高通社区 SDK](https://softwarecenter.qualcomm.com/catalog/item/Qualcomm_AI_Runtime_Community)按 ZIP 成员提取头文件、库和各版的 `QNN/general/overview.html`。九份表与[高通在线支持表](https://docs.qualcomm.com/nav/home/QNN_general_overview.html?product=924033590759186372)一致。SM8550（43）只列 Android，QCS/QCM8550（66）另列 OE Linux gcc11.2。两者均为 v73。[第三方 QCS8550 开发板记录](https://github.com/zhouzengming/qwen3-reranker-qnn/blob/main/docs/NOTES.md)也观察到 2.50 的 gcc11.2 和 gcc9.3 在型号 66 上行为不同。

实测 SDK 为 `2.34.0.250424`、`2.40.0.251030`、`2.45.0.260326`、`2.50.0.260828`、`2.50.40.260831`、`2.51.0.260929`、`2.51.1.261002`、`2.52.0.261104` 和 `2.53.0.261127`。本机 CPython 3.13 manylinux ARM64 的 onnxruntime-qnn 2.6.0、2.9.0 所带 `libQnnHtp.so` 摘要分别与 SDK 2.50.40、2.53.0 的 gcc11.2 版本相同，不重复计数。[QNN EP 版本说明](https://github.com/onnxruntime/onnxruntime-qnn/blob/main/docs/execution_providers/QNN-ExecutionProvider.md) · [逐项来源及 SHA-256](../build/htp-glibc-20261216/sdk-info.tsv)

每版单独交叉编译，核对头文件和加载库的构建号。在无设备的 ARM64 QEMU 用户态 chroot 中只改变模拟的 `/sys/devices/soc0/soc_id`。519 对应 SM8550，603 对应 QCS8550。603 只比较显式设备配置之前的日志初始化。真机未改型号。

| Linux 构建 | 同目录 v73 Stub | 519 日志初始化 | 519 显式设备创建 | 603 日志初始化 |
| --- | --- | --- | --- | --- |
| aarch64-oe-linux-gcc11.2 | 有 | 9 次拒绝 43 | 2.34、2.40 为 14001，其余 14002 | 9 次成功 |
| aarch64-oe-linux-gcc9.3 | 有 | 9 次拒绝 43 | 2.34、2.40 为 14001，其余 14002 | 9 次拒绝 66 |
| aarch64-ubuntu-gcc9.4 | 无 | 9 次拒绝 43 | 均为 14001 | 9 次拒绝 66 |

复现需 Linux、AArch64 GCC、交叉 glibc 和 libstdc++、静态 QEMU。下例从 Git 根运行，`$sdks` 下按版本号分别放置各 SDK 的 `include/QNN` 与 `lib/`。传入实际的 ARM64 FastRPC 库路径和含 `libyaml-0.so.2`、`libbsd.so.0`、`libmd.so.0` 的目录。测试需要 chroot 权限，客体程序以无特权用户运行。

```bash
out=$(mktemp -d)
sudo bash scripts/probes/htp/test-linux-qairt.sh "$out/results" \
    "$rpc/libcdsprpc.so.1" "$deps" "$sdks"/2.*
```

[回归脚本](../scripts/probes/htp/test-linux-qairt.sh)复核现有拒绝行为。新库通过初始化时脚本会停止，需要检查该组日志。[81 次调用汇总](../build/htp-glibc-20261216/results.tsv) · [日志包](../build/htp-glibc-20261216/qemu-logs.tgz) · [工具和输入摘要](../build/htp-glibc-20261216/inputs.txt)

另用 2.34、2.51.0、2.53 的 gcc11.2 CPU 库做对照。519 下三版均报 1006。603 下 2.51.0 和 2.53 的 CPU ReLU 均命中 32 项，2.34 在首项返回 112，预期 128。将 CPU 库传给 HTP 模式的六次测试均被拒绝。[CPU 对照](../build/htp-glibc-20261216/controls/) · [合成计时事件检查](../build/htp-glibc-20261216/profile-checks.log)

独立的 [ARM64 系统级 QEMU 回归](../build/htp-glibc-20261216/system1.log)复用 Linux 7.3.5 的测试副本，替换副本内置的测试 initramfs，使用模拟 remoteproc 和 FastRPC 端点。正常回调及返回 37 的回调都通过离线、端点和搜索路径回收检查。没有在 QEMU 执行 Hexagon 代码。

### 下一版真机通过条件

按[实机要求](../AGENTS.md)复核设备并独占窗口。按[宿主流程](firmware.md#ubuntu-宿主-htp-推理)准备配套库、固件和原厂 shell。在临时回调中运行以下两个独立命令，保留退出码及 `openat,ioctl` 跟踪。

```bash
./probe-salami-htp "$qairt_libs/libQnnHtp.so" htp --require-htp-time
./probe-salami-htp "$qairt_libs/libQnnHtp.so" htp --no-log --require-htp-time
```

[探针](../scripts/probe-salami-htp.c)只选择 HTP 提供者。严格模式要求图执行成功，输入 112 至 143 的 32 个输出逐个等于 `max(x, 128)`，且该次执行的加速器周期数（3003）或微秒数（3004）为正。结合 CDSP 会话、v73 加载、无 CPU 后端及进程成功退出判断。通过后再用下方相同输入与 CPU 基准验证原生 buffalo_l v2 检测和识别。当前 ReLU 探针已在下方隔离命名空间方案通过；原生模型精度及 Immich 请求仍待验。

## Immich 原生 NPU 端到端落地（2026-12-25）

直接复用手机已有未修改镜像 `immich-machine-learning:qnn`（`onnxruntime 1.31.1`、`onnxruntime-qnn 2.8.0` / QNN `2.52.0`），通过 [`scripts/peripherals/install-salami-npu.sh`](../scripts/peripherals/install-salami-npu.sh) 安装至 `/usr/lib/salami-npu/` 并启用 [`config/salami-npu/salami-cdsp-npu.service`](../config/salami-npu/salami-cdsp-npu.service)（启动顺序 `After=local-fs.target multi-user.target salami-prepare-gpu.service greetd.service`）。宿主机 `/sys/devices/soc0/soc_id`（`519`）、`machine`（`SM8550`）与 `/usr/lib` 全程保持未改，仅在 `cdsprpcd` 私有命名空间与容器内只读挂载 `soc_id=603`、`QCS8550`、从 `dsp_a` 只读提取校验的原厂 shell、匹配容器 QNN `2.52.0` 的 `libQnnHtpV73Skel.so` 以及宿主 `libatomic.so.1`（缺少 `libatomic.so.1` 会导致 QNN profiling/后端报 `SetupBackend failed`）。

- **透明预处理挂钩**：[`config/salami-npu/salami_qnn_hook.py`](../config/salami-npu/salami_qnn_hook.py) 与 [`sitecustomize.py`](../config/salami-npu/sitecustomize.py) 在 `MACHINE_LEARNING_QNN=true` 时自动为 `buffalo_l` v2（剥离 `Cast→Transpose→Sub(127.5)`，因模型首层卷积已合并 `1/128`）和 CLIP v2 视觉模型（剥离 `Cast→Transpose`）生成共享 `model.safetensors` 的轻量 `.salami-nchw.onnx` 侧车（33–145 KB，零权重拷贝），并将预处理放在 CPU。
- **Compose 接入入口**：[`config/salami-npu/docker-compose.immich-ml-npu.yml`](../config/salami-npu/docker-compose.immich-ml-npu.yml)（监听 `127.0.0.1:3003`，可通过 `IMMICH_ML_CACHE` 指定原版缓存目录）。

| Immich v2 模型 | QNN / CPU 节点 | 纯 HTP 推理（vs CPU） | 硬件计时（`qnn.csv`） | HTTP `/predict` 热身中位数（vs CPU） | 精度（vs CPU） |
| --- | --- | --- | --- | --- | --- |
| `buffalo_l` 检测 | 120 / 0 | 19.1–23.3 ms（394–414 ms） | `exec=5, accel=10`, 16.5–17.9 ms | 合并 **58.0 ms**（605.3 ms，**10.4×**） | `box_delta=0.0 px`, `score_delta=0.000032` |
| `buffalo_l` 识别 | 133 / 0 | 7.5–8.9 ms（254–274 ms） | `exec=5, accel=10`, 6.4–7.0 ms | 同上 | `cosine=0.99996335` |
| CLIP `ViT-B-32__openai` 图像 | 266 / 0 | 9.1–10.9 ms（103–107 ms） | `exec=5, accel=10`, 9.5–9.6 ms | **48.3 ms**（151.4 ms，**3.1×**） | `cosine=0.99997015`（未剥离预处理仅 `0.45796`） |
| CLIP `ViT-B-32__openai` 文本 | 266 / 0 | 8.7–10.3 ms（71.9–74.5 ms） | `exec=5, accel=10`, 9.3 ms | **31.0 ms**（100.2 ms，**3.2×**） | `cosine=0.99999533–95`，Top-1 排序一致 |

- **回退与生命周期**：无 `/dev/fastrpc-cdsp` 时自动打印 `QNN found no compatible NPU` 并回退 `CPUExecutionProvider`，HTTP 200 返回精确人脸结果。`salami-cdsp-npu.sh` 关闭后台进程继承锁 FD 后，`systemctl stop` 秒级下线 CDSP 并清理 `/dev/fastrpc-cdsp` 与 `/run/salami-npu`。冷重启后 `salami-cdsp-npu.service` 自动 `active`，`docker compose` 四颗模型全部复验通过。原始日志：`build/immich-npu-20261225/`（不含模型权重或图片）。

## 隔离命名空间真机验证（2026-12-24）

12 月 24 日 22:59:59 至 23:00:16（北京时间），PHB110 / 22811、COS15 831、内置 Ubuntu 26.04.1 ARM64 `phb110-ubuntu-userdata-20261205T050700Z`、Linux `7.3.5-salami-phosh-adsp-rpmh-trial`（`kernel/notes` SHA-256 `e643efa2e832...`）。当次启动已具备 `/dev/dma_heap/system` 与 `overlay` 支持，宿主 `/sys/devices/soc0/soc_id` 为 `519`（`SM8550`），未修改分区、启动镜像或持久化文件。

在私有 `/run` tmpfs 目录中打包并通过 SHA-256 校验 QAIRT `2.53.0.261127142438`（`aarch64-oe-linux-gcc11.2`、`libQnnHtpV73Stub.so`、`libQnnHtpV73Skel.so`、`libqnnhtpv73.cat`）、ARM64 glibc FastRPC + Root PD 监听器三件套（`cdsprpcd`、`libcdsp_default_listener.so.1.0.0`、`libcdsprpc.so.1.0.0`）与 COS15 831 CDSP 固件，并从 `dsp_a` 只读提取校验原厂 `fastrpc_shell_3`、`fastrpc_shell_unsigned_3`、`libc++.so.1`、`libc++abi.so.1`。上机前已在 WSL ARM64 QEMU chroot 完成离线预检（`cdsprpcd --help` 退出 0；`519` 拒绝型号 43；`603` 通过 `logCreate` 并加载 v73 Stub；零缺失 RPC 符号）。

真机通过[临时 CDSP 探针](../scripts/probe-salami-cdsp-runtime.sh)拉起 CDSP 10 秒并出现 `/dev/fastrpc-cdsp`，随后在 `unshare --mount --propagation private` 隔离命名空间内将 `soc_id` 绑定映射为 `603`、`machine` 绑定映射为 `QCS8550`，对 `/usr/lib` 挂载只读 overlay 以提供 `/usr/lib/rfsa/adsp` 和 `/usr/lib/dsp` 查找路径，启动 glibc `cdsprpcd rootpd cdsp` 后执行严格模式测试。

| 测试项 | 退出码 | logCreate / deviceCreate / graphExecute | HTP 硬件计时（type=3003 周期数） | 系统调用核验 |
| --- | --- | --- | --- | --- |
| `probe-qcs8550 --require-htp-time` | 0 | 0 / 0 / 0 | 7304 | `/dev/fastrpc-cdsp` 130 次、Stub 1、Skel 2、`fastrpc_shell_unsigned_3` 4、`libc++.so.1` 2、`INIT_CREATE` 1、`INVOKE` 89、`libQnnCpu` 0 |
| `probe-qcs8550 --no-log --require-htp-time` | 0 | 省略 / 0 / 0 | 10032 | 同上，`libQnnCpu` 0 |
| `probe-sm8550 --require-htp-time`（命名空间内未改探针） | 0 | 0 / 0 / 0 | 8328 | 同上，`libQnnCpu` 0 |
| 宿主负对照（`soc_id=519`，命名空间外） | 1 | 4000 / 未到达 / 未到达 | 无 | 报 `Unsupported SoC model (SnapdragonModel): 43` |

三组正测均输出 `PASS htp ReLU, 32 exact outputs` 并返回正的 HTP 加速器周期数，证实纯 Ubuntu glibc 运行时在无需 Android Bionic 容器的情况下，只要隔离映射 `soc_id=603` 并提供原厂 shell/运行库与 `cdsprpcd` 监听，即可在 PHB110 实机驱动 Hexagon v73 执行计算。`probe-sm8550` 同样通过，表明后端在检测到 `soc_id=603` 后忽略了显式传入的 `SM8550` 配置。

退出后已停止 `cdsprpcd`、下线 CDSP、撤下 FastRPC 端点并清空固件覆盖路径；临时上传目录和 `/run` 工作目录均已删除，宿主保持 `soc_id=519`、`machine=SM8550`，`/usr/lib/rfsa` 与 `/usr/lib/dsp` 不存在，`modem`/`adsp` 保持 `running`、`cdsp` 回到 `offline`，`ssh`、`greetd` 正常，窗口内新增内核异常为 0。原始日志保存在本地未跟踪目录 `build/htp-glibc-qcs8550-20261224/`（`qemu-preflight.log`、`live1.log`、`files.sha256`）。下一步若需替换 Android Bionic 方案，可继续用原生 Linux 版 ONNX Runtime + QNN EP 验证 `buffalo_l` v2（保留 CPU 预处理）精度与 Immich `/predict` 端到端链路。

## Android Bionic 独立对照

12 月 11 日，国行一加 11，COS15 831。Android 15 Bionic、FastRPC 1.0.10、QAIRT 2.51、ONNX Runtime Android 1.29.0 与 QNN EP 2.7.0 组合在 SM8550 的 Hexagon v73 上完成了独立模型推理。12 月 16 日仅[回放原始结果](../build/htp-glibc-20261216/bionic-replay.log)并复验[排除 CPU 和无效计时](../build/htp-glibc-20261216/bionic-negative.log)。系统镜像不会安装或自动启动推理服务。

[量化 ReLU 探针](../scripts/probe-salami-htp.c)的 32 个输出一致。关键条件包括原机 CDSP 固件、system_heap、Root PD 监听器和容器内的 `/vendor/dsp/cdsp/fastrpc_shell_unsigned_3`。已有的[临时 CDSP 入口](../scripts/probe-salami-cdsp-runtime.sh)可在 `--require-fastrpc --` 后运行有时限的测试命令，退出后执行回收。

原始 buffalo_l v2 模型在 HTP 上有硬件计时，但输出误差过大。把类型转换、NHWC 转 NCHW 和减去 127.5 放到 CPU 上后，12 月 11 日 20:15 实测如下。

| 测试 | 检测 | 特征提取 |
| --- | --- | --- |
| QNN 分配节点 | 120 | 133 |
| ORT 和 HTP 执行事件 | 各 3 次 | 各 3 次 |
| 与 CPU 的对照 | 分数头最大绝对差 0.00075445，后处理边框相同 | 固定裁剪，512 维向量余弦相似度 0.99999914 |

检测和识别用的是独立输入。尚未用一次实际 Immich `/predict` 请求串起检测、裁剪和识别。现有服务继续使用 CPU。原始证据保存在本地 `build/htp-diagnostic-20261211/android-compat/immich-ort/diagnostic-usb-20261211-201443/`。

### 复现和回放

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
