# 当前进度

[下一步与通过条件](../TODO.md) · [服务器八项对照](../TODO.md#服务器八项) · [手机硬件清单](../TODO.md#手机硬件) · [历次验证](validation.md)

> **12 月 27 日 22:48 [Waydroid 与 `unified-binder-20261227-01` 内核](waydroid.md)已获机主授权正式写入 A 槽并完成冷重启验收（`SYS=running`、`FAILED=0`）。** `boot_a` 更新为 `2a5cf5ad66b6...`（保留 `unified-psi` `e079aeade40a...` 作优先回退，`boot_b` `82f663277cbf...` 与 6 盘主备 GPT 原封未动）；同步更新音频修复、传感器与三段拨杆配套表，启用 `dev-binderfs.mount` 与最小范围免密桌面启停权限。冷重启（约 42s）后音频（`salamisnd`）、传感器、三段拨杆、GPU、IRQ 分流、Immich（`200`）、Incus（`200`）全部正常，无终端免密桌面图标模拟启动约 16s（`560` DPI 标准手机比例 + 原生 `FD740` 加速 + 安卓 HTTPS `204`）并干净退出。实屏观感、触控、外放与日常商业 App 待机主现场确认。

> **12 月 27 日 [Waydroid 安卓环境临时试跑](waydroid.md)通过（未改启动分区，实屏目视待机主确认）。** 基于 `unified-psi` 离线构建并经 QEMU 全项验证 `unified-binder` 临时启动镜像（补开 Android Binder/BinderFS），临时 `fastboot boot` 启动后部署 `waydroid 1.6.3` 与纯净版 LineageOS 20（Android 13 `arm64_only`），设为按需手动开关、整屏桌面模式。**原生 Adreno 740 显卡硬件加速开箱即用（`GLES: freedreno, FD740, OpenGL ES 3.2 Mesa 26.0.8`）**，`verify-salami-waydroid.sh` **`PASS=14 FAIL=0`**（安卓外网 HTTPS `204`，与 Immich 4/4 和 Incus 共存正常），5 个个人文件夹已挂接且与 Immich 隔离，已装好 F-Droid 与 Fcitx5-Android 中文输入法并添加桌面临时启停快捷方式。当前手机留在健康的临时试跑状态（Waydroid 已干净关闭，重启一次即可回到原 `unified-psi`），`boot_a` 未改动；是否正式写入开机区及补充 `audio-fix`/`ssc-display`/`hall-slider` 板级表待机主实屏体验后决定。

> **12 月 26 日 [Incus 6.0.7 LTS 系统容器适配](incus.md)已部署并通过独立重启验收（未改启动分区）。** 通过 Zabbly `lts-6.0` 安装（无 `dbus-broker`/桌面包冲突，20 个定制包保持锁定）；配置 `dir` 存储池 `default`、`incusbr0`（`10.118.0.1/24`）、`core.https_address="[::]:8443"` 及 `salami-incus-docker-coexist.service` 与 Immich/Docker 共存，`salami_net_guard` 继续拦截蜂窝口 `8443`。临时容器验证 `uid_map`、AppArmor、DNS/HTTPS、cgroup v2（`memory.max`、`cpuset` 核绑定、`cpu.max` 时间配额）和 `proxy` 转发均通过；真实普通重启（57 秒恢复，`0` 失败单元）后 Immich 4/4 健康、`ubuntu-demo` 自启联网正常，USB 与 Wi-Fi 的 Web UI `/ui/` 及客户端证书 `/1.0` API 均通过。
>
> **12 月 26 日[连续重启压测](reboot-stress-2026-12-26.md)：普通重启 25/25 通过，旧故障未复发；经 Bootloader Fastboot 再 `fastboot reboot` 的路径第 7 轮卡在 Orange State（机主按键恢复），根因未定位，已搁置。** 另确认本机 ramoops 黑匣子从未生效（冷复位清空 DDR），暖复位会导致黑屏无法开机，禁止启用。日常只用系统内重启。
>
> **12 月 25 日 11:08 已完成用户态相机 `+salami3` 单机出厂 EEPROM 校准、暗角/高光紫边修复与声画/相机应用闭环验收（未改启动分区）。** 部署 [`libcamera 0.7.0-1ubuntu2+salami3`](validation.md#12-月-25-日单机模组-eeprom-出厂校准salami3暗角与高光紫边修复及声画相机应用闭环验收)（严格跳过序列号区间读取四摄单机 3100K/5100K 白平衡、Paged-255 `17×13` GPU 暗角补偿与三后摄马达行程）：`imx581`/`imx890` 四角亮度提升 **`+10.2%`/`+16.6%`**、高光紫边降至 **`0.00%`**、`imx890` 自动对焦锁定 **`bestPos=918`**、GPU 12/12 切换零错。完成中文四摄命名与内部原始节点隐藏、`dma_heap` 权限/ACL 修复、GNOME Snapshot 默认硬件编码，并通过 10 秒扬声器→麦克风 `720p30` H.264/AAC 声画回环（`AV_DECODE=PASS`，SNR `64.7–69.3 dB`）与 Snapshot 50.0 真实 GUI 实时取景截图验收。`boot_a`/`boot_b` 未改动，`FINAL_HEALTH_CHECK=PASS`、零失败单元；保留 `+salami2`、`+salami1` 与原版 `.deb` 供回退。
>
> **12 月 25 日 09:31 已完成用户态相机 `+salami2` 自动对焦闭环、硬件编码录像与冷启动识别竞态修复（未改启动分区）。** 部署 [`libcamera 0.7.0-1ubuntu2+salami2`](validation.md#12-月-25-日相机自动对焦salami2硬件编码录像与开机竞态修复)（三颗后摄手动对焦与连续对比度自动对焦闭环均实测通过、前摄不受影响、GPU SoftISP 12/12 切换零错），修复冷重启时桌面多媒体服务早于相机加载的竞态（重启后 `_greetd` 自动列出全部 4 路 `[libcamera]`），实测通过 1080p30 H.264/AAC、720p30 H.265/Opus 与 GNOME Snapshot 同款 `encodebin`（自动选通 `v4l2h264enc` 30.00 fps）录像及闪光灯安全脉冲校验。`boot_a`（`6bfd4116...`）与 `boot_b`（`82f66327...`）未改动，冷重启 `SYS_STATE=running`、零失败单元；保留 `+salami1` 与原版 `.deb` 供回退。
>
> **12 月 25 日 11:36 [Firefox WebGL / Mesa `llvmpipe` SVE 崩溃修复（`mesa +salami1`）](validation.md#12-月-25-日-firefox-webgl-与-mesa-llvmpipe-sve-非法指令崩溃修复mesa-salami1) 已安装并完成真机验证。** 确认原版 Mesa `26.2.4` 在 `aarch64` 漏调 `getHostCPUFeatures()` 导致在无 SVE 的 Cortex-X3 上触发 `ptrue p0.s` 非法指令（`SIGILL`）；回移上游 Mesa 26.2.5 修复（`26.2.4-1ubuntu1~26.04.1+salami1`，7 包闭环，未改启动分区）后，`llvmpipe`（含绑核超大核）、`freedreno` FD740、Vulkan Turnip/Lavapipe 以及 Firefox 161.0.1 在软件虚拟显示和 Adreno 硬件路径上的 WebGL 1/2 3D 测试全部通过，相机 GPU SoftISP 回归正常；实屏视觉效果待机主按需确认。
>
> **12 月 25 日 07:54 [统一内置升级版 unified-v2 与网络/共享/远程桌面套件](validation.md#12-月-25-日统一内置升级unified-v2-与网络共享远程桌面套件) 已写入 A 槽并完成冷重启验收。** 汇总四摄修复、音频修复、IRQ 分流、服务器八项、内核 NFSv4、AppArmor、ZRAM 2 GiB LZ4、三档拨杆（冷启动 90s/30s 超时修复）、传感器、`BT_RFCOMM`/`UHID`/`DM_CRYPT`/`XFS` 与 `node-bf3d.local` 共享/发现/远程桌面套件。冷重启 `SYS_STATE=running`、零失败单元、`boot_b` 与六盘主备 GPT 原封未动；默认仅开 SMB + mDNS + WS-Discovery + 蜂窝防护，NFS/WebDAV/VNC/Cockpit 默认关闭并均通过实机启用/跨协议读写/关闭烟测。`libcamera0.7=0.7.0-1ubuntu2+salami1`、`libavcodec62=7:8.0.1-3ubuntu2+salami1` 与 `dbus-daemon` 完整保留（无 `dbus-broker`）。实屏目视、实体拨杆手感和振动、外放/录音实听、相机 App 取景及蓝牙配对仍待机主现场确认；保留 `split-cam1`（`15a77e43...`）、`split1`（`295225e1...`）和 `k2`（`8bfc017f...`）回退基线。
>
> **12 月 25 日已完成摄像头 `libcamera 0.7.0-1ubuntu2+salami1` 校准升级（默认启用 GPU SoftISP）与 Immich 原生 Hexagon v73 NPU 常驻落地。** 四摄在 `640×480`/`1280×960`/`1920×1080` 下零告警运行并锁定硬件黑电平，12/12 切换压测与 PipeWire GPU 出流全过；`salami-cdsp-npu.service` 冷重启自启成功，原版 `immich-machine-learning:qnn` 四颗模型（人脸检测/识别 + CLIP 图像/文本）全部跑通 AI 芯片加速（人脸 **10.4×**、CLIP **3.1–3.2×**，余弦均 `≥ 0.99996`）。详见[12 月 25 日验证记录](validation.md#12-月-25-日摄像头校准升级libcamera-salami1-gpu-softisp与-immich-原生-npu-常驻落地)。实屏目视与亮场色卡精调待机主醒后复核；冷重启时复现既有偶发 `salami-prepare-gpu.service` 超时（重试即恢复）。
>
> **12 月 24 日 23:04 [四摄常驻集成版 split-cam1](validation.md#12-月-24-日四摄切换卡死修复与内置常驻集成split-cam1) 已写入 A 槽并完成普通重启。** `SYS_STATE=running`、零失败单元，PipeWire 冷启动自动枚举四路 `[libcamera]`，GStreamer 12/12 轮四摄切换（含 `imx581`↔`imx890`）零超时零错误，音频修复、光感/旋转、Docker、Wi-Fi、蓝牙、USB NCM 与 IRQ 分流全部正常。重启后实屏目视待机主确认，色彩/亮度校准按机主选择暂缓。保留 `split1`（`295225e1...`）与 `k2`（`8bfc017f...`）回退基线。
>
> **12 月 16 日 15:29 [split1 服务器联合版](phb110-split-server-2026-12-16.md)在同一次完整 Ubuntu 临时启动中通过八项实机测试，已自动返回原 A 槽。** 图形登录、GPU 渲染节点、USB NCM、Wi-Fi、蓝牙、IMS 和 IRQ 分流正常。蜂窝 LTE 绑定 HTTPS 在临时版和原 split1 均未通过。已恢复临时 Wi-Fi 保活，未持久化服务器改动。
>
> **12 月 16 日 14:21 [服务器纯内存探针](phb110-server-2026-12-16.md#纯内存探针实机验证)通过六项实机测试并自动返回 split1。** CPU 限额、内核 CIFS 挂载、WireGuard、ZRAM、I/O 限速和双栈策略路由在临时环境生效。前一次 ram4 未连通。
>
> **12 月 16 日 11:15 [split1 Wi-Fi 对照](phb110-stability-2026-12-16.md#split1-空闲断线复测)复现空闲断线。** 两次都在空闲约 300 秒后收到解除认证帧。重连扫描约 15.27 秒，有时与 NetworkManager 超时重叠。间隔 228 秒访问两次的 619 秒对照未掉线。仍需核对接入点记录。
>
> **12 月 16 日 08:16 [中断分流版 split1](phb110-irq-2026-12-16.md#现场安装) 已写入 A 槽并完成普通重启。** 现场验证 RPMh 中断在 CPU1、UFS 中断在 CPU2 持续计数。USB、Wi-Fi、IMS、图形登录进程和 Docker 网桥已恢复。实屏未目视确认，12 月 15 日 17:38 的卡死尚未确认根因或长期修复效果。
>
> **12 月 16 日 08:00 [过夜测试](phb110-stability-2026-12-16.md)结束。** 内置整合版 k2 未复现整机假死，USB 稳定。Wi-Fi 空闲连续性未通过，共中断 34 段，均自行恢复。下一步换接入点复测空闲断线。
>
> **12 月 16 日 21:01 已在 split1 部署[统一升级包](phb110-mobile.md)。**
> 一次普通重启后拨杆和传感器自动启动，读到中档和六路传感器数据。自动亮度已开启，旋转锁已关闭。
> 实屏亮度、旋转和三档反馈仍待现场复测。[部署与采样记录](validation.md#12-月-16-日-phb110-外设统一升级)

更新于 2026-12-25。验收设备是国行一加 11 `PHB110`（Salami，项目号 `22811`），沿用 ColorOS 15 `PHB110_15.0.0.831(CN01)` 底包和 A 槽。内置系统为 Ubuntu 26.04.1 ARM64，构建 `phb110-ubuntu-userdata-20261205T050700Z`，最近确认的内核 `7.3.5-salami-phosh-adsp-rpmh-trial`。内置根是原厂 `userdata` 上的 ext4，约 456.2 GiB。当前 [split1 配套清单](../config/phb110-split1-20261216.sha256)中的启动镜像摘要以 `295225e10b80` 开头。优先回退至 [k2](full-2026-12-15.md)，另保留 [link6](stable-2026-12-15.md) 和[12 月 13 日内置启动修复版](boot-a-2026-12-13.md)。

**回退基线 [`phb110-stable-2026.12.15.1`](full-2026-12-15.md)** 启动镜像摘要以 `8bfc017f64f4` 开头。两次内置普通重启验证 GPU、IMS、限充和 USB。连续 87 次传输双向各 1,856 MiB。5G、LTE、Docker 桥接和 HTP 独立模型通过。传感器开机自动初始化、真实定位、实屏和真人通话仍有缺口。

**稳定标签 [`phb110-stable-2026.12.15`](stable-2026-12-15.md)** 记录内置 `link6`、IMS 开机修复和限充开关。两次并行重建均与内置启动镜像一致。真机 USB 压测 67 次通过，双向各 1,600 MiB，载波、错误和丢弃计数未变。实屏、长时间运行和真实通话仍需单独确认。

12 月 14 日晚，Wi-Fi 和 USB SSH 先后恢复。[光感试验回程](ambient-light.md#回到内置系统时连接异常)最初失联的原因仍不明确。12 月 15 日完整整合版的两次内置普通重启均恢复了网络。

12 月 13 日，启动修复通过五项 ARM64 模拟验证。共 16 次真机临时启动均到登录页，前五轮中有两轮在同一启动内复查通过。随后将同一镜像写入 `boot_a`，恢复 Fastboot 清除的 A 槽成功标志。两次普通重启均通过。保留根盘原始驱动和 Iris v3 配置，开机时由镜像校验并加载配套驱动。长期稳定性和耗电待验证。

原 [F1.1 + USB 启动镜像与配套包](phb110-f1-1-2026-12-14.md#主线组合与重建)仅做过离线回归。下文区分原始试验与包含完整模块、通话配套和 USB 修复的新构建。

[12 月 15 日 USB 和通话整合版](usb-voice-2026-12-15.md#真机记录)沿用内置显示配置。首次临时启动发现内置设备树缺少配套属性，修正版经离线复验和临时启动后写入 `boot_a`。普通重启后 USB、Wi-Fi、图形登录服务、通话驱动和上行路由均正常。整合版首次普通重启时 IMS 未注册。部署[开机修复](phb110-ims-boot-2026-12-15.md#真机验证)后接连三次普通重启均自动注册，无需重试，语音、短信与 IMS 数据会话在第 180 秒均就绪。第二轮 GPU 准备超时，渲染已正常，第三轮无失败服务。实屏和实际通话听感未确认。

## 真机验收

以下为各次实测的累计结果。12 月 16 日的[蜂窝复查](cellular.md)优先于旧版通过记录。F1.1 配套包使用 ModemManager `+salami1`，最后确认的内置系统运行定位试验版 `+salami3`，短信候选仅在离线环境测试。

| 项目 | 结论 | 主要证据 |
| --- | --- | --- |
| 启动、存储和救援 | 内置启动通过，外置救援盘已验证 | 安装器回读根镜像，临时启动内置根，再写入并回读 `boot_a`。普通重启后保留数据，六个 UFS LUN 的主备 GPT 均与原档匹配。从内刷恢复 ColorOS 的完整流程尚未演练。 |
| 假死与关机 | 12 月 15 日又发生软锁死，[split1](phb110-irq-2026-12-16.md) 长稳待验 | 12 月 11 日旧版通过 8 小时 23 分钟夜测，12 日又复现 MM0 等待和根盘阻塞。13 日两轮均收到 MM0、MM1 回执，约 122 秒解除启动保护。熄屏唤醒、120 Hz 刷新、存储直读、启动镜像完整回读和六组主备 GPT 核验通过。[内置验收与回退](boot-a-2026-12-13.md) · [早期诊断](freeze-diagnosis.md) |
| 内屏、触控和 Phosh | 内屏与 GPU 通过，触控有外置系统现场验证 | 正常重启并登录后，内屏以 1440×3216、120 Hz 输出。Phoc 打开 Adreno 渲染节点，有 `msm` 引擎执行时间，Freedreno EGL 像素读回和 Turnip Vulkan 通过。Synaptics 触控在内置系统已枚举，外置系统已现场操作。 |
| Firefox 与 WebGL | 已修复并真机验证通过（实屏目视待复核） | 2026-12-25 定位并修复原版 Mesa `26.2.4` 在 `aarch64` 漏查 CPU 特性引发的 SVE `SIGILL`（[`mesa +salami1`](validation.md#12-月-25-日-firefox-webgl-与-mesa-llvmpipe-sve-非法指令崩溃修复mesa-salami1)）；Firefox 161.0.1 在软件虚拟显示与 Adreno FD740 硬件路径下的 WebGL 1/2 及 30 帧 3D 测试全部通过。实体屏幕观感待机主复核。 |
| 前置光感 | 照度变化通过 | 同一光感 12 → 11 lux，事件相隔 1.025 秒。[全屏白色背景](ambient-light.md#12-月-15-日白屏对照)六轮复现 1 → 14 → 1 lux。 |
| 后置光感 | 照度变化通过 | [手电 64/255](ambient-light.md#12-月-15-日后置手电对照)两轮复现 0 → 约 11 万 → 0 lux。绝对精度待验。 |
| 加速度计 | 静止三轴流通过 | 264 条，平均模长 9.744 m/s²，旋转响应待验。 |
| 陀螺仪 | 静止三轴流通过 | 302 条，平均模长 0.00210 rad/s，运动响应待验。 |
| 磁力计 | 静止三轴流通过 | 121 条，平均模长 238.94 µT，磁干扰、校准和指南针航向待验。 |
| 距离传感器 | 已收到远状态 | 两条采集路径各收到一次 `far`，远近切换待验。 |
| 后置主摄 IMX890 | `+salami3` 单机校准、AF、声画与 Snapshot 取景通过 | 2026-12-25 部署 `libcamera +salami3`（GPU SoftISP + 出厂 EEPROM OTP 白平衡/`17×13` 暗角补偿/AF 端点 `86..903`），四角亮度 **`+16.6%`**、高光紫边 **`0.00%`**、AF 锁定 `bestPos=918`、GPU 12/12 切换零错；10s 扬声器→麦克风 `720p30` H.264/AAC 回环（SNR `64.7–69.3 dB`）与 Snapshot 50.0 实时取景 GUI 验收通过（[验证记录](validation.md#12-月-25-日单机模组-eeprom-出厂校准salami3暗角与高光紫边修复及声画相机应用闭环验收)）。室外日光色感与手持成片观感待机主可选复核。 |
| 前摄、超广角和长焦 | `+salami3` 单机校准与 12/12 切换通过 | 四摄均完成出厂 EEPROM OTP 白平衡与暗角表加载（`imx581` 四角亮度 **`+10.2%`**、高光紫边 **`0.00%`**），后摄三颗接入单机 VCM AF 行程；中文四摄命名/排序并隐藏内部原始节点，`_greetd` 与 `salami` 双会话正常枚举，GPU 12/12 切换零错（[验证记录](validation.md#12-月-25-日单机模组-eeprom-出厂校准salami3暗角与高光紫边修复及声画相机应用闭环验收)）。室外成片观感待可选复核。 |
| Phosh 窗口预览 | 已修复，真机确认 | 12 月 17 日在本机源码构建的 `phosh`/`phoc` `0.54.0-1+salami.preview1`（含 keep-window-preview 与 render-node 补丁）。打开「设置」和 Firefox 后返回抽屉，卡片显示缩略图，30 秒后仍在，启动日志无 `screencopy`/GBM 失败。安装后第一次重启未完成，经机主强制重启恢复；构建依赖副作用见[修复记录](phosh-preview-2026-12-17.md)。后续 Phosh 构建已接入自动源码编译和强制版本检查。[原故障](validation.md#12-月-6-日-phosh-窗口预览) |
| 扬声器和麦克风 | 通过（APM 超时与 GPR 报错已清零） | 重启后两颗 TFA9873 绑定，左右扬声器分别播放测试音，两个麦克风均从硬件 PCM 回录到音调序列。2026-12-24 [音频修复](validation.md#12-月-24-日音频-apm-超时与-gpr-端口未注册报错修复)以无分区改动方式部署（`salami-audio-fix.service`），冷启动报告 `SPF ready before APM registration`，APM 超时与 GPR 端口未注册报错均为 `0` 条；PipeWire 重载与 33 轮 `libasound` 压测通过（未人工实听）。 |
| 80% 限充 | 开关已安装，两次内置普通重启均恢复 75/80 | 保留开启选择，独立虚拟显示已加载按钮。本轮电量起始为 100%，实屏点击与跨阈值充放电待验。[配置与实测](charge-limit.md) |
| 三段拨杆和振动 | split1 冷启动超时已修复（连续 3 次冷启动通过），实拨待复测 | 12 月 14 日机主确认三档切换和振动正常。2026-12-24 [冷启动超时修复](validation.md#12-月-24-日三段拨杆冷启动超时修复)已部署 `salami-hall-slider 1+20261224142155`（`phb110-mobile-20261224T142228Z-d6f794fc4e2b`），连续 3 次普通冷启动均一次成功（`39.6–47.4s`，零失败单元、`upgrade.py check` 通过，初始读到响铃档 `2`）。实体三档切换、振动反馈和屏幕提示待现场复测。[历史验收](hall-slider.md) · [此前升级](validation.md#12-月-16-日-phb110-外设统一升级) |
| 自动亮度和旋转 | 已启用，实屏待验 | 重启后代理报告 6–7 lux 和竖直方向，QEMU 已验证背光和四向旋转。[自动显示](auto-display.md) |
| 蓝牙 | 上电、冷启动和扫描通过 | 用同一台手机原厂地址注册 WCN7850。2026-12-24 清除 `dbus-broker` 回退 `dbus-daemon` 后，冷启动自动拉起 `bluetooth.service`，10 秒扫描发现 16–21 台附近设备（A2DP 端点已注册）。现内核未开 `CONFIG_BT_RFCOMM`/`CONFIG_UHID`（免提/BLE HID 待补），实体配对与实际传输待验收。 |
| Wi-Fi 和 USB 调试 | USB 传输通过，Wi-Fi 空闲会断线 | 12 月 15 日默认队列、无限速，内置普通重启第 134、317 秒均完成 32 MiB 上传、下载及双向回传。[原厂 USB 信号参数](phb110-usb-2026-12-14.md)恢复 480 Mbps 枚举。旧内核实测扩大 NCM 请求队列后仍有重置，加入 USB 对端 TCP 窗口约束后，36 轮各类传输通过，双向各 896 MiB。未设固定速率。重启会清除临时设置。Wi-Fi 自动连接，关闭自动挂起和 Wi-Fi 省电，保留 300 秒熄屏。曾在熄屏空闲 906 秒后新建 Wi-Fi SSH。 |
| 实体 SIM、4G LTE 和重连 | 15 日 k2 通过，16 日 split1 与 k1 绑定 HTTPS 超时 | 整合版普通重启后通过电信上网承载的 IPv4 HTTPS，随后自动接入 5G。12 月 14 日[重连修复](phb110-cellular-reconnect-2026-12-14.md)后三次 LTE 断开重连未崩溃。换卡前门户重定向记录见[历史对照](voice-2026-12-14.md#电信联网跳转的实机截图)。 |
| GPS 与北斗 | 已恢复按需搜星并补齐自动辅助，双频跟踪通过，室外定位待验 | 12 月 14 日内置版 ModemManager `+salami3` 启停通过。12 月 25 日在 `unified-v2` 排除 `rf_cable` GPIO 51 与 `L8B` 两处原厂疑似线索，并部署新版 `/usr/lib/salami/gnss`（自动精准 NTP 授时、按需 XTRA、本地 `0600` 粗略位置注入）。同位无卡 100 秒前后对照下，同时去重跟踪由 **1 颗（27.9 dB-Hz）增至 5 颗（含 `GPS/L5Q` 39.4、`QZSS/L5Q` 34.7、`BDS/B2aQ` 32.6 dB-Hz 及 `BDS/B1I`、`GPS/L1CA`、`QZSS/L1CA`）**，时钟不确定度收敛至 `0.033 ms`，证实双频射频与基带正常；室内 `fixes=0`，待室外开阔处验收。[按需搜星](gnss.md) · [板级排查与补验](phb110-gnss-board-2026-12-14.md) · [原厂配置和跟踪对照](phb110-gnss-tracking-2026-12-14.md) |
| 蜂窝通话 | 旧版下行与上行测试音通过，16 日试拨对端未收到 | [内置通话包与来电修复](voice-installed-2026-12-14.md)已保留。12 月 15 日 09:27 普通号码回拨时对端听到三声升调音。09:46 [上行修补装入服务](voice-uplink-2026-12-15.md#集成到内置通话服务)，关闭测试音后拨电信客服，主麦和回声参考均匹配 8 kHz，挂断清理正常。该轮使用单次 txsrc3，已随重启退出。现机为标准通话拓扑。12 月 15 日下午修复后，真机三次重启均在首次启动 81voltd 后完成 [IMS 自动注册](phb110-ims-boot-2026-12-15.md)。[原启动配置](phb110-volte-boot-2026-12-14.md) · [换卡前呼出](voice-2026-12-14.md) · [此前上行复拨](validation.md#比较麦克风增益并复拨对端) |
| 短信 | 换卡后曾双向通过，16 日发送失败 | 新电信卡、内置 `+salami3` 实测短号往返、普通号码中文短信送达回执及独立来信。尚未验收界面，收件确认补丁仍仅做离线测试。[换卡后结果](voice-installed-2026-12-14.md#换卡与收发实测) · [换卡前发送与定位并行验证](sms-2026-12-14.md) |
| 5G 数据 | 15 日 k2 通过，16 日复查无活动 NR 频段 | [整合版实测](full-2026-12-15.md)核对同一承载、ModemManager、QMI DSD 及活跃 NR 频段。绑定蜂窝接口的 HTTPS 均返回 204，收发计数增长。 |

现有内核从 EL1 启动，[KVM 不可用](kvm-el2-2026-12-11.md)。完整模块整合版在内置系统通过 [Docker NAT 和网桥](server.md#内置版容器网络)、[HTP 独立模型](htp.md)实测。未改动 Immich 常驻服务配置。

详情见 [内置部署](validation.md#12-月-5-日单系统-userdata-安装)、[正常重启后的硬件记录](validation.md#真机正常重启后验收)和 [蜂窝记录](validation.md#12-月-5-日内刷-ubuntu-蜂窝数据复验)。原始日志在建档电脑的 `build/`，文档中链接的相对路径可用于本机定位。

## 接续工作

先核对启动身份和上次启动日志，按[常开可靠性](../TODO.md#常开可靠性)排查掉线与停滞。现场验收和回退条件统一维护在[手机硬件清单](../TODO.md#手机硬件)和[实机验证顺序](build.md#实机验证顺序)。
