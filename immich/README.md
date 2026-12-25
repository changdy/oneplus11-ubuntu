# OnePlus 11 (`PHB110`) Immich 硬件加速部署与适配指南（AI 一键交接版）

本目录是面向国行一加 11 `PHB110`（SM8550 / 骁龙 8 Gen 2，Ubuntu 26.04 `resolute` ARM64）的 **自包含 Immich 硬件加速部署包**。所有脚本仅按自身相对路径引用同目录文件，可整目录复制给任何 AI 或工程师，一步到位驱动 **CPU + Qualcomm Iris VPU（硬解/硬编）+ Adreno 740 Turnip Vulkan（HDR 色调映射/缩放）+ Hexagon v73 NPU（人脸/CLIP 搜图/OCR）**。

> **致接手部署的 AI**：先执行 `sudo bash deploy-all.sh --check-only` 检查宿主前置条件；全部满足后按下面「一键部署」章节执行。切勿违反「七条稳定性红线」，也不要在任何日志、文档或提交中记录 `.env`、`DB_PASSWORD`、设备序列号或测试账号密码。

---

## 1. 硬件加速架构原理（为什么官方 Immich 能跑在 8 Gen 2 上）

Immich 业务代码、Web UI、数据库结构和官方 App 接口**零改动**，全部通过外围标准接口适配：

| 硬件单元 | 实现方式 | 隔离与安全性 |
| --- | --- | --- |
| **CPU（ARM64）** | 官方 `immich-server:v4.0.1`、`postgres:19-vectorchord1.5.0`、`valkey:9` 原生 ARM64 运行 | 标准容器限额，合计上限 ~9.25 GiB / 14 GiB RAM |
| **视频硬解/硬编（Qualcomm Iris VPU）** | 将宿主 `+salami1` FFmpeg `7:8.0.1-3ubuntu2+salami1` 完整闭包提取到容器 `/opt/salami-media/`（独立 glibc loader），挂载 `/dev/video0`（解）、`/dev/video1`（编）；通过 `patch-immich-dist.mjs` 给 `dist/` 增加 `v4l2m2m` 调度规则 | 不替换 Debian Trixie 宿主 glibc；遇到 EOF 断言自动回退 SW 解码/软编 |
| **GPU（Adreno 740 Vulkan）** | 同一 `/opt/salami-media/` 内打包 `+salami1` Mesa `26.2.4` Turnip ICD 与 `libplacebo360`，挂载 `/dev/dri/renderD128`；10-bit HDR10/HLG 使用 `libplacebo` 做 Vulkan HDR→SDR `bt709` 色调映射 | 着色器缓存持久化在 `/srv/immich/vk-cache` 与 `/srv/immich/libplacebo-cache` |
| **AI 芯片（Hexagon v73 NPU）** | 复用未修改的官方 `immich-machine-learning:qnn`（`onnxruntime-qnn 2.8.0` / QNN `2.52.0`）。宿主机 `salami-cdsp-npu.service` 在私有挂载命名空间运行 `cdsprpcd` 并只读挂载 `soc_id=603` / `QCS8550`（同芯工业版 SM8550）、`dsp_a` shell 与匹配 `libQnnHtpV73Skel.so`；`salami_qnn_hook.py` 剥离视觉模型开头不兼容的 `uint8 Cast→Transpose(→Sub)` 节点并开启 HTP 缓存与性能调优 | 宿主机 `/sys/devices/soc0/soc_id`（`519`）、`machine`（`SM8550`）与 `/usr/lib/rfsa` **全程保持未改动** |

---

## 2. 目录结构

```text
immich/
├── README.md                                  # 本指南（架构/前置/一键部署/红线/升级/排错）
├── deploy-all.sh                              # 一键总控：预检 → NPU → 构建 server-hw → 部署栈 → 验收
├── verify-immich-hw.sh                        # 独立只读验收脚本（校验宿主隔离/看门狗/GPU/VPU/NPU/4 容器）
├── stack/                                     # 4 容器生产栈与防火墙
│   ├── deploy-salami-immich.sh                # 栈部署器（幂等，保留已有 .env 与数据）
│   ├── docker-compose.yml                     # 全量 Compose（并发=1、REQUEST_THREADS=1、内存/CPU 上限）
│   ├── .env.example                           # 环境变量模板（无真实密码）
│   ├── salami-immich.service                  # systemd 开机自启（依赖 docker + salami-cdsp-npu + 护栏）
│   ├── salami-immich-guard.service            # 蜂窝端口阻断服务
│   └── salami-immich-guard.nft                # 阻断 wwan*/rmnet* 访问 2283（含 Docker 转发）
├── server-hw/                                 # immich-server:salami-hw 构建与补丁
│   ├── Dockerfile                             # 基于官方 immich-server:v4.0.1 叠加 /opt/salami-media
│   ├── harvest-salami-media.sh                # 从宿主提取 +salami1 FFmpeg + Turnip Vulkan 闭包
│   ├── ffmpeg-wrapper.sh                      # 隔离启动 ffmpeg（含 ICD 与缓存环境变量）
│   ├── ffprobe-wrapper.sh                     # 隔离启动 ffprobe
│   ├── patch-immich-dist.mjs                  # 构建期向 server/dist 注入 V4l2m2m + Vulkan 调度
│   ├── 0001-v4l2m2m-vulkan-hwaccel.patch      # 上游 TypeScript 参考补丁（供跨版本升级核对）
│   └── docker-compose.server-hw.yml           # 单独引用 server-hw 的 Compose 片段
└── npu/                                       # Hexagon v73 CDSP / FastRPC / QNN 运行时
    ├── install-salami-npu.sh                  # 安装 /usr/lib/salami-npu 与 systemd 单元
    ├── salami-cdsp-npu.sh                     # CDSP 启停与私有命名空间 cdsprpcd 管理
    ├── salami-cdsp-npu.service                # 无循环依赖的 systemd 单元
    ├── salami_qnn_hook.py                     # 预处理剥离 + HTP 调优 + 上下文缓存 + _QNN_LOCK
    ├── sitecustomize.py                       # Python 启动自动挂载 hook
    └── docker-compose.immich-ml-npu.yml       # 单独引用 NPU ML 的 Compose 片段（含 REQUEST_THREADS=1）
```

---

## 3. 宿主机前置条件（PHB110 底座）

在运行 `deploy-all.sh` 前，宿主机需满足：

1. **设备与系统**：`oneplus,salami`（PHB110 / ColorOS 15 `.831`），Ubuntu 26.04 `resolute` ARM64，已配置 **Docker 默认网桥**（`phb110-dockerd` 配对当前内核，`docker network inspect bridge` 成功）。
2. **媒体与显卡节点**：`/dev/video0`、`/dev/video1`、`/dev/dri/renderD128` 存在。
3. **宿主加速库**（用于 `harvest-salami-media.sh` 提取闭环）：
   - `+salami1` FFmpeg（`ffmpeg -encoders` 含 `h264_v4l2m2m`、`hevc_v4l2m2m`）；
   - `+salami1` Mesa Turnip Vulkan（`/usr/lib/aarch64-linux-gnu/libvulkan_freedreno.so`、`libplacebo360`）。
4. **看门狗内核（强烈建议）**：`unified-wdt-20261225` 或更高版本，开启 `nmi_watchdog=1`、`hardlockup_panic=1` 与 `softdog` + systemd `RuntimeWatchdogSec=60s`。
5. **Docker 镜像**：
   - `immich-machine-learning:qnn`（本地已加载，或提前导入；QNN `2.52.0`）；
   - `ghcr.io/immich-app/immich-server:v4.0.1`、`postgres:19-vectorchord1.5.0`、`valkey:9`（可连 `ghcr.io`，离线模式传 `--skip-pull`）。
6. **首次安装 NPU 运行时的额外输入（`--npu-staged DIR`）**：
   - 若机内已存在 `/usr/lib/salami-npu/fastrpc-rootpd/cdsprpcd`，`deploy-all.sh` 会原地刷新脚本与 hook，无需此参数；
   - 全新机器需提供含以下内容的目录：
     - `cdsp-firmware/CDSP-SHA256SUMS`（SHA-256 校验值 `11c24f83d6fe2d991f5481ec53c041cd292a66df921eaf4cec9f85b9b96ae672`）及配套 COS15 `.831` CDSP 固件；
     - `fastrpc-rootpd/cdsprpcd`（glibc Root PD 监听器）；
     - `deps/`（FastRPC 运行库依赖；`install-salami-npu.sh` 会自动补入宿主 `libatomic.so.1`）；
     - 可选 `--qnn-skel PATH`（不传时自动从 `immich-machine-learning:qnn` 容器内提取匹配的 `libQnnHtpV73Skel.so`）。
   - `dsp_a` 内的 `fastrpc_shell_3` 等文件由 `salami-cdsp-npu.sh` 启动时通过 `debugfs` **只读**提取并校验哈希。

---

## 4. 一键部署与验收步骤

将本 `immich/` 目录上传到 PHB110（例如 `/tmp/immich`）：

### 第 1 步：只读环境预检
```bash
sudo bash /tmp/immich/deploy-all.sh --check-only
```
确认输出 `IMMICH_PREFLIGHT_PASS`。

### 第 2 步：一键部署（自动完成 NPU + 构建 `immich-server:salami-hw` + 部署 4 容器 + 验收）
- **机内已有 `/usr/lib/salami-npu`（刷新脚本/重打包/重部署）**：
  ```bash
  sudo bash /tmp/immich/deploy-all.sh
  ```
- **全新机器（首次安装 NPU 运行时）**：
  ```bash
  sudo bash /tmp/immich/deploy-all.sh --npu-staged /path/to/staged-htp
  ```
- **离线复用已有 `immich-server:salami-hw` 镜像（仅更新 Compose/hook/服务）**：
  ```bash
  sudo bash /tmp/immich/deploy-all.sh --skip-build --skip-pull
  ```

部署脚本结束时会自动调用 `verify-immich-hw.sh`，看到 `IMMICH_HW_VERIFY_PASS` 和 `IMMICH_DEPLOY_ALL_PASS` 即完成。

### 第 3 步：随时单独复验
```bash
sudo bash /tmp/immich/verify-immich-hw.sh --target-dir /srv/immich
```

### 第 4 步：可选端到端功能实测
在同一局域网打开 `http://<手机IP>:2283` 注册并上传几张照片（含人像、文字）和 1–2 段 1080p/HDR10 视频。确认：
- 转码日志含 `Transcoding video ... with V4L2M2M-accelerated encoding and decoding`；
- HDR10 转码输出为 `1280x720 h264 yuv420p bt709`；
- AI 容器日志含 `qnn=... cpu=0` 且无 `CreateHtpPowerConfigId` 报错；
- `dmesg` 无 `skip power collapse`、`Runtime PM usage count underflow`。

---

## 5. 七条稳定性红线（PHB110 实机踩坑总结，必须遵守）

1. **禁止在同一 FFmpeg 进程中同时开启 `v4l2m2m` 双路硬编解 + Vulkan 滤镜**
   - 会间歇性卡死 `qcom-iris` 固件（`skip power collapse`）。`V4l2m2mHwDecodeConfig` 已按路径严格拆分：8-bit SDR = 硬解 + CPU scale + 硬编；HDR/10-bit = 软解 + Adreno Vulkan `libplacebo` 色调映射 + 硬编。
2. **禁止在运行态对 `qcom-iris` 执行 `pkill -9 ffmpeg` 后强行 `unbind/rebind`**
   - 会触发 `Runtime PM usage count underflow!`，并使后续视频/AI 并发操作整机硬卡死。
3. **禁止在 QNN `2.52.0` 上将 `SALAMI_QNN_PERF_MODE` 设为 `burst`**
   - PHB110 上会触发 `CreateHtpPowerConfigId` 失败。保持默认 `sustained_high_performance` + `htp_perf_mode_post_run=low_power_saver`。
4. **必须保留三重并发保护**
   - `salami_qnn_hook.py` 内的 `_QNN_LOCK = threading.RLock()`（串行化 QNN 会话构建、缓存加载与 `OrtGraph` 推理）；
   - `immich-machine-learning` 的 `MACHINE_LEARNING_REQUEST_THREADS=1`；
   - `immich-server` 各重型后台任务并发 `=1`（缩略图/元数据/人脸/智能搜索/OCR/转码）。
5. **禁止在 `salami-cdsp-npu.service` 的 `After=` 中写 `multi-user.target`**
   - 会与 `salami-immich.service`（`WantedBy=multi-user.target`）构成 systemd 循环依赖，导致开机时 `docker` 早于 `/dev/fastrpc-cdsp` 拉起 ML 容器并失败退出（`Exited (255)`）。
6. **禁止修改宿主机 `/sys/devices/soc0/soc_id` 或 `/usr/lib/rfsa`**
   - 只能通过私有命名空间和容器只读绑定挂载伪装 `603` / `QCS8550`；宿主必须保持 `519` / `SM8550` 且无 `/usr/lib/rfsa`。
7. **禁止删除 `/srv/immich/library/*/.immich` 标记文件，并保持蜂窝口防火墙**
   - 缺少任意 `.immich` 标记会导致 `immich_server` 拒绝启动；`salami-immich-guard.service` 防止蜂窝网卡（`wwan*`/`rmnet*`）直接访问 `2283`。

---

## 6. 未来升级 Immich 版本的标准流程

**不要**直接用 `docker compose pull` 覆盖 `immich-server:salami-hw`。升级步骤：

1. 先备份 `/srv/immich/postgres` 与 `/srv/immich/library`（及 `.env`）。
2. 用目标新版镜像重跑 `patch-immich-dist.mjs` 测试：
   ```bash
   sudo bash deploy-all.sh --base-image ghcr.io/immich-app/immich-server:vX.Y.Z
   ```
   - 若 `patch-immich-dist.mjs` 报 `Patch target not found`，说明上游 `enum.js` / `constants.js` / `utils/media.js` 有变动，对照 `server-hw/0001-v4l2m2m-vulkan-hwaccel.patch` 更新精确匹配片段后重试。
3. 若同时更新 `immich-machine-learning:qnn`，确认容器内 QNN 版本是否变化，并在必要时同步更新 `/usr/lib/salami-npu/hexagon/libQnnHtpV73Skel.so`（传 `--npu-staged` 或手动提取替换后重启 `salami-cdsp-npu.service`）。
4. 同步检查 `stack/.env.example` 中 `POSTGRES_IMAGE` / `VALKEY_IMAGE` 与新版 Immich 的版本匹配要求（注意 PG 主版本目录变化）。
5. 跑 `verify-immich-hw.sh` + 混传 1 段普通 1080p 与 1 段 HDR10 视频 + 1 张人像/文字图做回归。

---

## 7. 常用运维、重置与排错

| 场景 | 命令或排查点 |
| --- | --- |
| 清空测试数据回到干净状态（保留缓存与配置） | `sudo docker compose -f /srv/immich/docker-compose.yml down` → 对 `library/{upload,library,thumbs,encoded-video,profile,backups}` 执行 `find ... -mindepth 1 ! -name '.immich' -delete` → `sudo rm -rf /srv/immich/postgres/*` → `sudo systemctl restart salami-immich.service` |
| ML 容器启动报错 `Exited (255)` 或无 `/dev/fastrpc-cdsp` | 检查 `sudo systemctl status salami-cdsp-npu.service` 与 `sudo /usr/lib/salami-npu/salami-cdsp-npu.sh status`，确认 `salami-cdsp-npu.service` 无 `multi-user.target` 循环依赖 |
| 视频转码退回纯 CPU / 报找不到编码器 | 运行 `verify-immich-hw.sh` 检查 `/dev/video0`、`/dev/video1`、`/usr/local/bin/ffmpeg` 与 `IMMICH_CONFIG_FFMPEG_ACCEL=v4l2m2m`；核对 `docker logs immich_server` |
| HDR 转码颜色异常或很慢 | 检查 `/dev/dri/renderD128`、`/opt/salami-media/freedreno_icd.json` 与 `/srv/immich/libplacebo-cache` 权限 |
| AI 推理退回 CPU 或报 `SetupBackend failed` | 确认容器内 `soc_id=603`/`machine=QCS8550`、`/usr/lib/salami-npu/deps/libatomic.so.1` 存在、且 `libQnnHtpV73Skel.so` 与镜像 QNN 版本一致 |
| Docker 网桥消失导致容器无网络 | 检查 `phb110-dockerd` 是否包含当前运行内核的 `kernel.notes` + `runtime.sha256` 配对 |
| `salami_qnn_hook` 报 `CreateHtpPowerConfigId` | 检查 `SALAMI_QNN_PERF_MODE` 是否误设为 `burst`（须为 `sustained_high_performance`） |

---

## 8. 参考与项目验证记录

- 全量验证日志与死机复盘：[../docs/validation.md](../docs/validation.md#12-月-25-日两层看门狗推进与-immich-死机加固)
- HTP / QNN 基准与技术细节：[../docs/htp.md](../docs/htp.md)
- 服务器环境与看门狗方案：[../docs/server.md](../docs/server.md)
- 上游补丁索引：[../patches/README.md](../patches/README.md)
