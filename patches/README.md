# 补丁索引

本目录按功能分组记录当前项目中的全部补丁，标注对应构建入口与当前状态。

## 1. 主线启动、USB、RPMh 与显示（`scripts/build.sh` / `rebuild-phb110-boot.sh`）

| 补丁 | 入口 | 状态与用途 |
| --- | --- | --- |
| `usb-root.patch` | `build.sh` | 外置 USB 根分区筛选（仅接受 `salami_phosh_usb`） |
| `salami-usb-gadget-retry.patch` | `build.sh` / `rebuild-phb110-boot.sh` | USB NCM gadget 启动重试 |
| `probe-image-only.patch` | `build.sh` / `rebuild-phb110-boot.sh` | RAM 探针仅输出启动镜像 |
| `adsp-probe-evidence.patch` | `build.sh`（带 ADSP 固件的探针） | ADSP 早期探针证据导出 |
| `adsp-early-drm-kms.patch` | `build.sh`（带 ADSP 固件） | PMIC GLINK 选中的 AUX HPD 依赖 KMS helper |
| `probe-ucsi-log.patch` / `probe-otg-vbus-log.patch` | `build.sh`（`SALAMI_PROBE_*_LOG=1`） | UCSI 与 OTG VBUS 诊断日志 |
| `phosh-torch-name.patch` / `salami-torch-enable-rollback.patch` | `build.sh` | 手电筒命名与使能失败回滚 |
| `salami-usb-soft-connect.patch` / `salami-usb-831-device.patch` / `salami-usb-repeater-init-unwind.patch` / `salami-usb-role-rollback.patch` / `salami-usb-ncm-flush.patch` / `salami-usb-ncm-retry-order.patch` | `build.sh`（`phosh`） | PHB110 COS15 `.831` USB/NCM 栈修复 |
| `sm8550-mdss-smmu-handoff.patch` / `salami-ipa-gsi-irq-lock.patch` | `build.sh`（`phosh` 或 `SALAMI_RPMH_TRIAL=1`） | MDSS SMMU 交接与 IPA GSI 中断锁修复 |
| `salami-rpmh-tcs.patch` / `salami-rpmh-irq-drain.patch` / `salami-rpmh-request-lifetime.patch` / `salami-rpmh-bounded-claim.patch` / `salami-rpmh-mm-stall-guard.patch` / `salami-rpmh-bcm-stall-preflight.patch` / `salami-rpmh-mm-boot-retry.patch` / `salami-rpmh-irq-watch.patch` | `build.sh` / `rebuild-phb110-boot.sh` / `build-phb110-usb-voice.sh` | RPMh 请求生命周期、阻塞保护与中断分流 |
| `salami-ufs-boot-guard.patch` / `salami-ufs-runtime-guard.patch` | `build.sh` / `rebuild-phb110-boot.sh` | UFS 启动和运行时保护 |
| `salami-mm-boot-continuity.patch` / `salami-mm-history.patch` / `salami-mm-history-votes.patch` / `salami-mm-history-cn1.patch` / `salami-mm-frame-handoff.patch` / `salami-mm0-keepalive.patch` / `salami-mm0-idle-window.patch` / `salami-mm0-runtime-min.patch` | `build.sh` / `rebuild-phb110-boot.sh` / `build-phb110-usb-voice.sh` | MM0/MM1 互连交接与投票观测 |
| `salami-mdss-runtime-hold.patch` / `salami-mdss-icc-errors.patch` / `salami-mdss-probe-resume.patch` / `salami-mdss-dsi-boot-fix.patch` / `salami-mdss-checked-resume.patch` / `salami-mdss-reg-first.patch` / `salami-msm-checked-commit.patch` / `salami-iris-icc-confirmed-vote.patch` | `build.sh` / `rebuild-phb110-boot.sh` / `build-phb110-full-modules.sh` | 显示唤醒、ICC 投票与提交检查 |
| `salami-panel-power-readback.patch` / `salami-panel-model-id.patch` / `salami-panel-fhd-trial.patch` | `build.sh`（`SALAMI_RPMH_TRIAL=mdss-panel*`） | 面板读回、型号识别与 FHD 试验 |
| `salami-q6apm-spf-ready.patch` | `build.sh`（`phosh` 且未启用 `SALAMI_VOICE_AUDIO`） | 常规音频 SPF 就绪等待 |
| `salami-q6apm-close-order.patch` | `build.sh`（`phosh` 且未启用 `SALAMI_VOICE_AUDIO`） | 常规音频关闭时先关图再注销 GPR 端口并保护回调 |
| `gnome-session-subscribe-shutdown.patch` | `build-rpmh-ram-trial.sh` | 诊断镜像下 gnome-session 关机订阅 |

## 2. 四颗摄像头（`scripts/build.sh camera` 与 `SALAMI_CAMERA=1`）

| 补丁 | 说明 |
| --- | --- |
| `salami-imx890-power-up.patch` | IMX890 顺序上电与失败回滚 |
| `phb110-imx890-cphy.patch` | PHB110 IMX890 六路供电、ID 与 CSIPHY2 序列 |
| `phb110-imx890-salami-tables.patch` | 从 GPL `references/salami-camera-cphy`（`37cf951f`）固化的 IMX890 74+109 项寄存器表 |
| `phb110-imx890-salami-mode.patch` | IMX890 Salami 4096×3072 RAW10 模式与 1500 预设参数 |
| `phb110-imx890-rx.patch` | CSID/CSIPHY 接收诊断与两档速率对照 |
| `phb110-imx890-rdi.patch` | 全帧 RDI0 接收路径配置 |
| `phb110-imx890-rup.patch` | 延迟至 RX 配置后执行初始 RUP/AUP 更新 |
| `phb110-imx890-refill.patch` | 仅 RAM 对照模式 `--ram-refill` 使用的多时序比较补丁 |
| `phb110-imx890-stream.patch` | 先清中断再交付/回填缓冲区（连续 30 帧基线） |
| `phb110-imx890-stop.patch` | 停流前屏蔽中断并同步排空 |
| `phb110-camera-aux.patch` | 副摄 S5K3P9 / IMX581 / IMX709 所需的 CAMSS RDI0 与 skew-cal 调整 |
| `phb110-camera-perf.patch` | SM8550 `vb2_dma_contig_memops` 分配器选择（约 30 fps 交付） |
| `phb110-camera-latency.patch` | `qcom-camss` 开流期间自动申请 `cpu_latency_qos`（`salami_latency_us` 默认 `1000`），替代用户态固定 CPU0 sysfs 约束 |
| `phb110-camss-unwind.patch` | `video_start_streaming()` 失败时沿已开启子设备逆序调用 `s_stream(0)` 回滚，避免残留流状态与 `call_s_stream` 警告 |
| `phb110-cci-fix.patch` | 将 CCI `FAST_PLUS` 模式的 `scl_stretch_en` 置为 `1`，串行化 `cci_xfer()`，在 runtime resume 与切换 master（如 `imx581`↔`imx890`）时执行 `cci_reset()`，并在队列超时时打印 `irq/cur/exec/report` 寄存器 |
| `libcamera-imx890-gain.patch` | **用户态离线候选**（未接入默认构建）：注册 libcamera `CameraSensorHelperImx890`，见 [`tools/camera/README.md`](../tools/camera/README.md) |

后摄对焦马达树外驱动位于 [`drivers/camera/phb110-vcm/`](../drivers/camera/phb110-vcm/README.md)（支持 `ak7377` 主摄 `0x0c` / 超广 `0x74` 及 `dw9800s` 长焦 `0x0c`，首次 `V4L2_CID_FOCUS_ABSOLUTE` 写入时惰性激活，`dw9800s` 采用硬件 SAC3 直写，已接入 `scripts/build.sh`、`build-phb110-camera-trial.sh` 与 `--ram-cal/--ram-still/--ram-soak`）。

## 3. 通话语音（`scripts/build.sh voice` 与 `SALAMI_VOICE_AUDIO=1`）

| 补丁 | 入口 | 状态与用途 |
| --- | --- | --- |
| `salami-voice-audioreach.patch` / `salami-voice-tx-logging.patch` | `build.sh`（`SALAMI_VOICE_AUDIO=1`） | 通话 AudioReach 驱动与上行日志 |
| `salami-voice-session.patch` | `build.sh`（`SALAMI_VOICE_SESSION_TRIAL=1`） | VCPM 会话配对试验 |
| `salami-voice-graph-guard.patch` / `salami-voice-cal-guard.patch` / `salami-voice-graph-close.patch` | `build.sh`（`SALAMI_VOICE_RECOVERY=1`） / `voice` / `build-phb110-server-extras.sh` | 通话图与校准生命周期保护、先关图再注销 GPR 端口与回调保护 |
| `salami-voice-spf-ready.patch` | `build.sh`（`SALAMI_VOICE_AUDIO=1`） / `voice` / `build-phb110-server-extras.sh` | 通话音频 SPF 仅头就绪查询（消除开机 5 秒 APM 超时） |
| `salami-voice-graph-close-tx.patch` / `salami-voice-uplink-test.patch` / `salami-voice-drift.patch` | `build.sh voice`（环境变量控制） | 上行测试音、TX 漂移对照与对应关闭补丁（仅按需试验） |

## 4. 外设、传感器与 NFC

| 补丁 | 入口 | 状态与用途 |
| --- | --- | --- |
| `salami-ist8801-safe-unbind.patch` / `salami-ist8801-profile.patch` | `build.sh peripherals --hall-runtime` / `build-phb110-mobile.sh` | 三段拨杆 IST8801 安全解绑与档位配置 |
| `salami-sn110-transport.patch` / `salami-sn110-cmd-error.patch` | `build.sh`（`SALAMI_NFC=1`） / `build.sh peripherals` | NXP SN110T NFC 传输与命令错误修复 |
| `hexagonrpc-salami-odm.patch` / `hexagonrpc-salami-linebuf.patch` / `hexagonrpc-salami-direct.patch` | `build-salami-ssc.sh` / `build-phb110-mobile.sh` | SSC FastRPC ODM 路径、行缓冲输出与直接监听通道 |
| `salami-ssc-proxy-startup.patch` | `build-salami-ssc-proxy.sh` / `build-phb110-mobile.sh` | `iio-sensor-proxy` SSC 启动就绪适配 |
| `salami-ssc-early-trial.patch` | `rebuild-phb110-boot.sh --ssc-trial` | 早期 ADSP `sleepstate` 设备树试验 |

## 5. ModemManager

| 补丁 | 入口 | 状态与用途 |
| --- | --- | --- |
| `modemmanager-netlink-lifetime.patch` | `build.sh modemmanager` | 修复重连时 netlink 对象生命周期崩溃（`+salami1`） |
| `modemmanager-salami-gnss.patch` | `build.sh modemmanager`（`SALAMI_MM_GNSS=1`） | 按需搜星 GNSS 集成（`+salami3`） |
| `modemmanager-wms-ims-ack.patch` | 无自动构建入口 | **离线候选**：短信收件确认（尚未实机验收） |
| `modemmanager-wms-primary-trial.patch` | 无自动构建入口 | **离线候选**：WMS 主通道试验（仅供对照） |

## 6. 孤立离线候选与历史试验补丁

以下补丁保留供追溯与后续评估，**不编入默认构建**：

| 补丁 | 用途与当前状态 |
| --- | --- |
| `phoc-thumbnail-render-node.patch` | Phoc 缩略图缓冲分配器修复（QEMU 通过，待真机回归） |
| `phosh-keep-window-preview.patch` | Phosh 抽屉窗口预览保留修复（QEMU 通过，待真机回归） |
| `salami-haptics-playback-state.patch` | `qcom-spmi-haptics` 只读 `playback_state` sysfs 诊断属性 |
| `ffmpeg-salami-iris-v4l2m2m.patch` | `scripts/build-salami-ffmpeg.sh` | 修复 Ubuntu 26.04 FFmpeg 8.0.1 `v4l2m2m` 编码对齐高度越界段错误、输出裁剪与序列头模式，并注册 `av1_v4l2m2m` 硬解 |
| `mesa-salami-aarch64-cpu-features.patch` | `scripts/peripherals/build-phb110-mesa.sh` | 回移上游 Mesa 提交 `0e230a5ffcf2`（`65b4a553b3f5`，Mesa 26.2.5），在 `aarch64` 启用 `getHostCPUFeatures()` 查询，修复 SM8550 Cortex-X3（无 SVE）下 `llvmpipe`/`lavapipe` 发射 `ptrue p0.s` 触发 `SIGILL`（含 Firefox WebGL 虚拟显示崩溃） |
| `phb110-apparmor-20261216.patch` | 工作区历史 AppArmor 对照补丁（当前主构建已直接集成 `config/phosh-apparmor.config` 与 `scripts/stage-phosh-apparmor.sh`） |
| `display-trials/iris7-inherited-bypass-trial.patch` | Iris7 继承旁路显示试验（已归档） |
| `display-trials/salami-mdss-hold-after-resume-trial.patch` | MDSS 恢复后保持试验（已归档） |
| `display-trials/salami-panel-live-handoff-trial.patch` | 面板热交接试验（已归档） |
| `display-trials/salami-stock-dsi-drive-trial.patch` | 原厂 DSI 驱动参数试验（已归档） |
| `display-trials/salami-stock-dsi-timing-trial.patch` | 原厂 DSI 时序试验（已归档） |
