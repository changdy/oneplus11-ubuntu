# PHB110 四路 RAW10 交付帧率

2026 年 12 月 15 日，国行一加 11 PHB110（22811），ColorOS 15 `PHB110_15.0.0.831(CN01)` 底包，Linux 7.3.5。**四颗镜头依次开流，每颗连续出队 300 帧，实测 29.90 至 30.27 帧/秒。** 仍为临时 RAM 验证，未集成到内置 Ubuntu。

## 2026 年 12 月 25 日 `libcamera +salami2` 自动对焦闭环与硬件编码录像

在内置 `unified-v2`（`boot_a` `6bfd4116...` 未改）上将用户态 `libcamera` 升至 `0.7.0-1ubuntu2+salami2`（新增 Simple IPA 水平梯度对比度统计、`soft.mojom` 镜头接口及 `Af` 状态机，保留 `+salami1` 与原版 `.deb` 回退），并修复 `salami-camera-bringup.service` 冷启动 WirePlumber 竞态：

- **对焦与切换**：三颗后摄手动屈光度 `0.0 / 4.0 / 7.0` 精准写入 VCM `0 / 409 / 716`（重启复测 `5.0 → 512`）；连续 CDAF 80 帧 `RC=0` 无抽焦（暗场 `luma≈79.9`、`score=0.4066→0.4907`，按 `minContrast=12.0` 安全停靠 `hyperfocal`）；前摄 `s5k3p9` `WARNS=0`；GPU SoftISP 12/12 切换 `PASS=12/12 FAIL=0`。
- **硬件编码录像**：1080p30 H.264/AAC（137 帧 / 4.25s；冷重启后复测 112 帧 / 3.73s = **30.01 fps**）、720p30 H.265/Opus（4.82s）及 GNOME Snapshot 同款 `encodebin`（自动选通 `v4l2h264enc0` + `lamemp3enc0`，134 帧 / 4.47s = **30.00 fps**）全部解码零错；闪光灯安全脉冲 `32 → 0` 无故障。详细日志见[验证记录](validation.md#12-月-25-日相机自动对焦salami2硬件编码录像与开机竞态修复)。

## 2026 年 12 月 25 日 `libcamera 0.7.0-1ubuntu2+salami1` 与 GPU SoftISP

在内置 `split-cam1` 上仅升级用户态 `libcamera0.7`、`libcamera-ipa` 与 `gstreamer1.0-libcamera` 至 `0.7.0-1ubuntu2+salami1`（原版 `0.7.0-1ubuntu2` 备份于 `build/camera-opt-20261225/stock-debs/`），补齐四摄 `CameraSensorProperties`、`CameraSensorHelper`（`blackLevel_=4096` 与各自硬件模拟增益曲线）及 Simple IPA 调优 YAML（锁定黑电平、AWB、初始保中性 D65 `Ccm`、Adjust、AGC）。

- **警告清零与黑电平锁定**：`640×480`、`1280×960`、`1920×1080` × 四摄 × `cpu`/`gpu` 共 24 组 30 帧基准全部 **`warns=0`**；暗光黑电平从误猜的 `12/255` 锁定为硬件值 `16/255`（`0.0627451`），暗场 `luma_p50` 由 `38.4` 降至 `1.7–8.1`。
- **GPU vs CPU SoftISP**：启用 `Ccm` 后，`imx581 cpu 1280×960` 异常退出（`rc=134`）且多颗镜头暗光通道失衡；**Adreno GPU eGL SoftISP 12/12 基准全部 `rc=0`** 且三色比例稳定（`r/g 1.12–1.43`、`b/g 1.07–1.37`）。已将 `/etc/systemd/user/wireplumber.service.d/99-salami-camera.conf` 默认设为 `LIBCAMERA_SOFTISP_MODE=gpu`。
- **切换压测与冷重启**：`gpu`/`cpu` 各自 12/12 切换均 `PASS=12/12 FAIL=0`（零真实内核错误）；冷重启复验时捕获既有偶发 `salami-prepare-gpu.service` 延迟探测超时，重启该服务与 PipeWire 后 **`failed_units=0`**、枚举 4 路 `[libcamera]`、`POST_BOOT_PIPEWIRE_GPU=PASS`、**`POST_GPU_RETRY_SWITCH PASS=12/12 FAIL=0 WARNS=0`**。完整记录与日志索引见[验证记录](validation.md#12-月-25-日摄像头校准升级libcamera-salami1-gpu-softisp与-immich-原生-npu-常驻落地)；实屏目视与亮场色卡精调待机主复核。

## cam26

[采集明细](../build/camera-20261215/cam26/camera.txt) · [接收端](../build/camera-20261215/cam26/active.txt) · [卸载后](../build/camera-20261215/cam26/drivers.txt) · [校验报告](../build/camera-20261215/cam26/report.txt)

| 镜头 | RAW10 尺寸 | 原帧/秒 | cam26 帧/秒 | 帧间隔范围，毫秒 | 平均重新入队，毫秒 |
| --- | --- | ---: | ---: | ---: | ---: |
| 主摄 IMX890 | 4096×3072 | 4.83 | 30.01 | 32.84–33.83 | 0.047 |
| 前摄 S5K3P9 | 2304×1728 | 15.00 | 30.27 | 30.05–35.86 | 0.099 |
| 超广角 IMX581 | 4000×3000 | 5.10 | 29.90 | 29.15–62.98 | 0.090 |
| 长焦 IMX709 | 3136×2352 | 8.11 | 30.08 | 32.43–34.05 | 0.057 |

主摄原值取 [cam24](#cam24-的缓冲区对照) 的 SG 组，副摄取 [cam23](camera-aux.md#cam23)，每组 30 帧。原长焦有一次 CCI 超时。各版的分辨率、行跨度和像素格式相同，用户态采样工作量不同。帧率按首尾 V4L2 缓冲区完成时间戳之差计算，300 帧对应 299 个间隔。只衡量接收端交付，不包含启动等待、图像处理、显示或编码。

- 四路均用 4 个 MMAP 缓冲区，逐帧检查有效载荷、错误标志和时间戳，每帧均做稀疏像素统计。各 300 次出队序号为 0–299，VFE 完成和 CSID 完成中断各 300 次。ECC、CRC、写入溢出、尺寸和 SMMU 错误计数均为零。超广角有 1 个间隔超过 50 毫秒，其余三路为 0。序号连续无法排除传感器到接收端之间的漏帧。
- 只对主摄和长焦在采集时申请 CPU0 唤醒延迟不超过 1000 微秒，每组读回并恢复。前摄和超广角始终采用默认策略。增益码 128，曝光分别按短、长、短各取 100 帧。短曝光 100 行，主摄长曝光 3400 行，其他为 2200 行。控件均成功返回，控制器恢复自动并挂起。此前 [cam17](camera.md#cam17) 及 cam23 的偶发 CCI 超时本轮未复现，仍需长时间复核。
- 相邻帧的采样和、同色邻点差值和均未出现二者同时相等。该检查只能辅助发现数据停滞。现场光照和朝向未知，各路采样均值接近 64，无法据此验收亮场曝光响应、图案、对焦、色彩或画质。每路约 10 秒，没有验证长时热稳定性、多摄并发、预览或录像。只保留统计和筛选日志，没有留存或导出图像。

## cam24 的缓冲区对照

[同一次临时启动](../build/camera-20261215/cam24/camera.txt)，主摄保持 4096×3072、每行 5120 字节、每帧 15,728,640 字节。前三组各出队 30 帧，其中 12 帧参与统计。表内 QBUF 是每次重新入队的平均墙钟时间，采样列是整组用户态统计和输出累计时间。

| 主摄分组 | 交付帧/秒 | QBUF 毫秒 | 采样累计毫秒 |
| --- | ---: | ---: | ---: |
| SG，原采样密度 | 4.83 | 112.459 | 896 |
| DC，原采样密度 | 3.14 | 0.066 | 11463 |
| DC，稀疏采样 | 28.10 | 0.097 | 375 |

[内核计时](../build/camera-20261215/cam24/active.txt)显示 SG 的 vb2 内存准备回调每次平均 112.277 毫秒，交还 CPU 的回调平均 208.117 毫秒。回调会受抢占和中断影响，不能直接相加，初始排队也不计入。DC 原密度组分别约 0.001 和 0.004 毫秒。单独换分配器会让 CPU 密集读像素更慢，第二组性能反降。

[CAMSS 实验补丁](../patches/phb110-camera-perf.patch)仅对 8550 上尚无缓冲区的新 MMAP 请求选择 `vb2_dma_contig_memops`，按分配器类型读取 DMA 地址。沿用 DMA API 的一致性语义，未跳过缓存同步。DC 指设备可见的连续地址，不要求物理页连续。计时仅适用于本次单路、依次开流的 RAM 环境。

[统计代码](../scripts/probes/imx890/capture.c)在每个采样位置读相邻两行、每行 4 个像素。网格间距从 16×8 改为 128×64，保留 Bayer 各相位。主摄抽样像素从每帧 786432 个降为 12288 个，完整 RAW10 帧仍由接收端写入。使用相同稀疏网格、每路交付 120 帧、每路只抽查 12 帧时，主摄、前摄、超广角和长焦分别为 28.81、30.26、30.00、16.34 帧/秒。

## cam25 的唤醒延迟对照

[中断记录](../build/camera-20261215/cam25/active.txt)显示本次 RAM 环境的 CSID 中断由 CPU0 处理。对同一镜头按默认、1000 微秒、100 微秒、恢复默认的顺序测试 CPU0 的 `pm_qos_resume_latency_us`。数字是允许的最大唤醒延迟请求，0 表示撤销请求。每组 120 帧，12 帧参与统计。cam25 起单次读出每组 RAW10 的 4 个高字节和 1 个低位打包字节，以免反复访问 DMA 映射。

| 镜头 | 默认 | 1000 微秒 | 100 微秒 | 恢复默认 |
| --- | ---: | ---: | ---: | ---: |
| 主摄，帧/秒 | 29.02 | 30.01 | 30.01 | 29.02 |
| 主摄，超过 50 毫秒的间隔数 | 4 | 0 | 0 | 4 |
| 长焦，帧/秒 | 16.88 | 30.08 | 30.08 | 16.64 |
| 长焦，超过 50 毫秒的间隔数 | 93 | 0 | 0 | 96 |

[采集日志](../build/camera-20261215/cam25/camera.txt)显示限制生效时长焦恢复到约 33 毫秒一帧，撤销限制后又出现大量约 67 毫秒的间隔。这支持接收端对中断响应延迟敏感的解释。尚无传感器帧起始与中断进入的配对时间戳，不能定位具体漏掉了哪个硬件事件。前摄和超广角默认设置已达到 30.26 和 30.00 帧/秒。未升频或改供电参数，尚未量化功耗代价。内置系统的 IRQ 分配可能变化，不能照搬固定 CPU0 的做法。

## 卸载和回程

[cam24](../build/camera-20261215/cam24/drivers.txt) 和 [cam25](../build/camera-20261215/cam25/drivers.txt) 虽返回 `finished rc=0`，卸载后仍能看到 `imx890_power_on+0x110` 和 `imx890_i2c_driver_exit` 的调用栈。之前的筛选没有保存完整告警，离线校验器将这两次标为内核诊断异常。它发生在采集完成后，与 cam16 停流时的迟到中断分开记录。

Linux 驱动解绑会尝试恢复已挂起的设备。该模块中上述位置对应启用 MCLK 的调用返回点。cam26 在卸载主摄模块期间保持 CCI0 活动，之后恢复自动策略，并增加内核告警计数。卸载前后均为 0，模块全部移除，原调用栈未复现。尚未单独证明告警根因。

| RAM 构建 | 参数 | 发送至回到 Fastboot，UTC+8 | boot.img SHA-256 | 本地证据 |
| --- | --- | --- | --- | --- |
| cam24 | `--ram-perf` | 23:22:55–23:26:04 | `96f838c26ccd1190eaaf893ed33157d316307d671a86d79d8a6de33ba973fc19` | [QEMU](../build/camera-20261215/cam24/qemu.txt) · [报告](../build/camera-20261215/cam24/report.txt) · [回程](../build/camera-20261215/cam24/after.log) |
| cam25 | `--ram-latency` | 23:34:23–23:37:33 | `c2135b4e44720fedcff2555375b643cd657ef9c6bb20b9333a3f344c0edef01f` | [QEMU](../build/camera-20261215/cam25/qemu.txt) · [报告](../build/camera-20261215/cam25/report.txt) · [回程](../build/camera-20261215/cam25/after.log) |
| cam26 | `--ram-fast` | 23:42:00–23:45:12 | `7c9a0aa6f74c06d5d190eef01037f508bab9abbe7d2a49cd613d2189b76f7b34` | [QEMU](../build/camera-20261215/cam26/qemu.txt) · [供电](../build/camera-20261215/cam26/power.log) · [回程](../build/camera-20261215/cam26/after.log) |

三次均在 Bootloader 确认解锁、A 槽可启动且成功后用 `fastboot boot` 临时加载，180 秒计时从 initramfs 开始。自动回到 Fastboot 后重新核对槽位并普通重启。最后一次在内置系统启动第 150 秒完成复核，Ubuntu 26.04.1 `full-phb110-20261215-01`、启动组和六盘主备 GPT 匹配，USB SSH、登录服务、Wi-Fi 和 IMS 就绪，无失败服务。未刷写、切槽或修改底包，未目视确认。

## 离线复核

[构建脚本](../scripts/peripherals/build-phb110-camera.sh)（或 `scripts/build.sh camera`）使用已固化的 [IMX890 寄存器表补丁](../patches/phb110-imx890-salami-tables.patch)（源自 [salami-camera-cphy 源码](../references/salami-camera-cphy)）和 [同底包副摄驱动](../drivers/camera/phb110-aux/README.md)。[版本清单](../build/camera-20261215/cam26/SOURCES.txt)、[输入摘要](../build/camera-20261215/cam26/inputs.sha256)和[产物摘要](../build/camera-20261215/cam26/SHA256SUMS)随构建保留。各轮先校验镜像、设备树、供电故障回滚和 ARM64 QEMU。模拟环境覆盖 SG / DC / SG 切换、DMA 地址、RAW10 统计、总线恢复、卸载和定时重启，帧率数据均来自实机。

2026-12-16 `cam28` 实拍流程的可复用核心已整理入 [`tools/camera/`](../tools/camera/README.md)，可通过 `--ram-still` 复建单帧 RAW10 采集镜像，并用 `tools/camera/raw` 与 `encode-rgb.py` / `encode.ps1` 在本地完成离线解包、去马赛克和转图（仓库不包含任何原始照片或单次场测脚本）。

从仓库根目录执行，`OUT` 和 `TEST` 取 Linux 文件系统中两个新的输出目录。下列命令不连接手机。最后一行读取本机已取回的 cam26 日志。

```sh
bash scripts/probes/with-phb110-gcc.sh bash scripts/peripherals/build-phb110-camera.sh \
    "$BASE1" "$STABLE_DIR" "$OUT" --ram-fast
python3 -B scripts/probes/imx890/power.py "$OUT"
python3 -B scripts/probes/test-salami-aux.py "$OUT"
VIRTUAL_TIMER=1 bash scripts/probes/imx890/run.sh "$OUT" "$TEST"
python3 -B scripts/probes/test-salami-perf-report.py
python3 -B scripts/probes/report-salami-perf.py build/camera-20261215/cam26
```

## 2026 年 12 月 24 日增益、对焦马达与 3000 帧长测（cam6–cam11）

同机 PHB110（22811）、ColorOS 15 `PHB110_15.0.0.831(CN01)` 底包、Linux 7.3.5、解锁 A 槽。全部实机测试仅通过 Bootloader Fastboot 的 `fastboot boot` 临时加载到 RAM，未刷写 `boot_a` 或改动任何内置分区。无人值守运行期间后摄面朝暗处，亮场光学对焦锐度对比与人眼画质验收仍需现场配合。

| RAM 构建 | 模式 | `boot.img` SHA-256 | 关键结论 |
| --- | --- | --- | --- |
| `cam6` | `--ram-cal` | `919d3d61410680e535a5601b11cda9708af69179b0cb5511b5718ad15e955e99` | 驱动内延迟约束 `driver_qos=1000`、`cpu0_sysfs_qos=0` 四摄全 `over_50ms=0`；实测确认 `imx581` 为 10 位 `1024/(1024-reg)`（16× 上限 `960`）、`imx709` 为 14 位 `16384/(16384-reg)`（16× 上限 `15360`）、`s5k3p9` 上限 `512`（`reg/32`）；`ak7377 3-0074` 与 `dw9800s 4-000c` 首次激活扫焦成功，`2-0074` 返回 `-ENXIO`（后经只读解析原厂 `odm_a` 模组证实主摄马达为 7 位 `0x0c`） |
| `cam7` | `--ram-still` | `34f653113182bd6f48dc6184ace40cf36d73ae81dc672325e4b888e835ea1113` | `capture_rc=0`；四张 RAW10 实拍图经 USB 校验并本地解码为 PPM；`imx890`（`gain=15360`）、`s5k3p9`（`gain=349`，`mean` 66.45→143.39）、`imx581`（`gain=960`）、`imx709`（`gain=15360`）；三颗后摄马达 `ak7377 2-000c`（`best_pos=160`）、`ak7377 3-0074`（`best_pos=432`）、`dw9800s 4-000c`（`best_pos=432`）全部完成粗→细对比度扫焦并归位 `enabled=0`；`imx709` 偶发 1 次 `133.00 ms` 间隔 |
| `cam8` | `--ram-soak` | `102a76a70165cdfb4aa23ea3d28d464ad46ffcc65fdcdab6254639d6bd4c8dac` | `capture_rc=0`；合计 3,000 帧、549 次流中 CCI 写入（曝光 + 增益 + 后摄对焦）`errors=0`、ECC/CRC/溢出/SMMU/内核告警全 0；中断拆分实测生效（CSID0..2 全在 CPU1，CCI0/1 全在 CPU2）；`imx890`/`s5k3p9`/`imx581` 全 `over_50ms=0`；定位 `imx709` 49 次 `>50 ms` 精确对应 `dw9800s` 49 次冗余软件步进轮询 |
| `cam9` | `--ram-soak` | `ff6fa09e608bc390866eefbe14eb974ab09850abbb872fe712104721cfe24986` | 已合入 `dw9800s` 硬件 SAC3 直写修复（[phb110-vcm.c](../drivers/camera/phb110-vcm/phb110-vcm.c)）；离线单测与 ARM64 QEMU 回归通过（后被包含 `libcamera` 适配的最新构建 `cam11` 替代实测） |
| `cam11` | `--ram-soak` | `6320b1e72f9615fa126029c5374f822c2d996ad46abaa1ffd82409521478863a` | 基于最新 `phb110-aux.c`（`HBLANK`/`VBLANK`/`get_selection`/`fwnode_properties`）与惰性激活 `phb110-vcm.c`（`dw9800s` 硬件 SAC3 直写）；`capture_rc=0`；**四摄 3,000 帧全部 `over_50ms=0`、`gaps=0`、`adjacent_equal_stats=0`，549/549 次流中 CCI 写入 `errors=0`，ECC/CRC/溢出/SMMU/内核告警全 0** |

`cam8` 四摄 3,000 帧实测明细（启用 [phb110-camera-latency.patch](../patches/phb110-camera-latency.patch) `salami_latency_us=1000`、[phb110-cci-fix.patch](../patches/phb110-cci-fix.patch) `scl_stretch_en=1`，`cpu0_sysfs_qos=0`）：

| 镜头 | 帧数 | 交付帧/秒 | `gaps` | `over_50ms` | 帧间隔范围，毫秒 | 流中 CCI 写入 / 错误 | ECC / CRC / 溢出 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 主摄 IMX890 | 750 | 30.01 | 0 | 0 | 33.17–33.43 | 147 / 0 | 0 / 0 / 0 |
| 前摄 S5K3P9 | 600 | 30.28 | 0 | 0 | 32.90–33.16 | 78 / 0 | 0 / 0 / 0 |
| 超广角 IMX581 | 900 | 30.01 | 0 | 0 | 32.10–34.54 | 177 / 0 | 0 / 0 / 0 |
| 长焦 IMX709 | 750 | 26.53 | 0 | 49 | 33.15–166.26 | 147 / 0 | 0 / 0 / 0 |

中断亲和性（`/proc/interrupts` 实测累计，拆分前掩码均为 `ff`）：`ac15000.cci`（IRQ 167）迁至 CPU2（`04`，CPU0=5 / CPU2=2488），`ac16000.cci`（IRQ 168）迁至 CPU2（`04`，CPU0=5 / CPU2=16567）；`csid0..2`（IRQ 182/183/184）迁至 CPU1（`02`，CPU0=0 / CPU1=601, 902, 1506）。超广角 IMX581 在 900 帧 + 177 次 CCI 写入下最大间隔 34.54 ms，历史 62.98 ms / 54.42 ms 抖动未再复现。

`cam8` 中长焦 IMX709 的 `49` 次 `>50 ms` 与每 15 帧触发的 `749 / 15 = 49` 次 `dw9800s` 对焦切换（`256↔768`）一一对应：此前驱动对已启用硬件 SAC3 阻尼的 `dw9800s` 仍做 16 步软件拆分并逐级轮询 `0x05`，阻塞单线程 `VIDIOC_QBUF` 约 130 ms。改为直接调用 `vcm_set_pos()` 交由硬件 SAC3 完成阻尼移动后，`cam11` 实机复测结果如下（`capture_rc=0`、`driver_qos=1000`、`cpu0_sysfs_qos=0`）：

| 镜头 | 帧数 | 交付帧/秒 | `gaps` | `over_50ms` | 帧间隔范围，毫秒 | 流中 CCI 写入 / 错误 | ECC / CRC / 溢出 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 主摄 IMX890 | 750 | 30.01 | 0 | 0 | 33.23–33.40 | 147 / 0 | 0 / 0 / 0 |
| 前摄 S5K3P9 | 600 | 30.28 | 0 | 0 | 32.94–33.10 | 78 / 0 | 0 / 0 / 0 |
| 超广角 IMX581 | 900 | 30.01 | 0 | 0 | 33.06–33.57 | 177 / 0 | 0 / 0 / 0 |
| 长焦 IMX709 | 750 | 30.08 | 0 | 0 | 33.15–33.37 | 147 / 0 | 0 / 0 / 0 |

`cam11` 中断亲和性（`/proc/interrupts`）：`ac15000.cci`（IRQ 167）迁至 CPU2（CPU0=5 / CPU2=2488），`ac16000.cci`（IRQ 168）迁至 CPU2（CPU0=5 / CPU2=3579）；`csid0..2`（IRQ 182/183/184）迁至 CPU1（CPU0=0 / CPU1=601、902、1503）。`SMMU fault messages=0`，`Kernel warnings=0`。随后正常返回 Bootloader 并重启回内置 `split1`。

## 2026 年 12 月 24 日 `libcamera 0.7` / PipeWire / `gnome-snapshot` 临时实机验证（cam-app4–cam-app6）

使用 [build-phb110-camera-trial.sh](../scripts/peripherals/build-phb110-camera-trial.sh) 基于 `k1` 内核树构建完整 Ubuntu 临时试启动镜像（**仅通过 `fastboot boot` 临时运行**：六个 UFS 盘全只读 `ro=1`、`userdata` 使用 `ro,noload`、内存 OverlayFS 叠加 `libcamera-ipa 0.7.0`、`libspa-0.2-libcamera 1.6.2`、`cam` 及 7 分钟自动返回定时器与 8 分钟内核兜底，未刷写分区）。所有候选构建均先通过 ARM64 QEMU 六盘只读回归。

- **`cam-app2` / `cam-app3`（失败排查，已自动回退，`pstore` 为空）**：`cam-app2` 因打包脚本 `umask 077` 导致叠加层 `/etc` 权限为 `0700`（已修复并加入 QEMU 非 root 读校验）；`cam-app3` 冷启动并发自动加载相机模块触发 SSH 握手超时（由 480s 兜底返回 `split1`）。
- **`cam-app4`**（`694136a35bfad6833e1940809e624e05c4779b6c210e3a21a1b714ae9686d89a`）：冷启动阶段屏蔽 5 个相机模块后 63 秒连通 SSH；手动顺序加载 `system_heap`、`cma_heap`、`i2c-qcom-cci`、`imx890`、`phb110-aux`、`phb110-vcm`、`qcom-camss` 全 `RC=0`。定位并修复 `dma_heap` 命名差异（内核导出 `default_cma_region`（128 MiB）+ `reserved` + `system`，`libcamera 0.7` 按序查找 `linux,cma` → `reserved` → `system`）；软链 `/dev/dma_heap/linux,cma -> system` 后：
  - `s5k3p9`（`-c 1`）：**30.28 fps**（5/5 帧，15,925,248 B）
  - `imx709`（`-c 2`）：**30.08 fps**（5/5 帧，29,503,488 B）
  - `imx581`（`-c 3`）：**30.01 fps**（5/5 帧，48,384,000 B）
  - `LIBCAMERA_SOFTISP_MODE=cpu gst-launch-1.0 libcamerasrc ! video/x-raw,width=640,height=480 ! fakesink num-buffers=5` **0.46 秒 EOS 通过**；未设 `LIBCAMERA_SOFTISP_MODE=cpu` 时自动尝试 Adreno OpenGL ES 3.2 eGL SoftISP 并在 15 秒内未完成。
  - PipeWire（`_greetd` 活动席位）枚举全部 4 颗 `[libcamera]` 设备与 `Video/Sources`（1 颗内置前摄 + 3 颗内置后摄）。
- **`cam-app5`**（`deb23d5d13ab3793e39dfa3dd0e245f2c3fc377e31ae84907602d6df23a673da`）：新增开机后服务 `salami-camera-bringup.service` 自动顺序加载并创建 `linux,cma -> system`；单独先测主摄 `imx890`（`-c 4`）**30.03 fps**（5/5 帧，50,331,648 B，`CSID0 done_irqs=14 ecc=0 crc=0 overflow=0`、`frame count=23/25 read err=0`）。
- **`cam-app6`**（`7d0f88c47dc7f974b9ed3a0996d2d8ef3281552033fefda5306e9af9023a7af0`）：将 `LIBCAMERA_SOFTISP_MODE=cpu` 固化至 `/etc/systemd/user/wireplumber.service.d/99-salami-camera.conf`。**机主实屏打开 `gnome-snapshot` 50.0（“相机”），确认零报错进入实时取景画面**；内核日志记录同一会话内依次切换全部四摄：`s5k3p9`（589 帧）→ `imx890`（284 帧、`read err=0`）→ `imx581`（690 帧）→ `imx709`（264 帧）→ `s5k3p9`（147 帧），以上全部 `ecc=0 crc=0 overflow=0`。

**实机目视确认后待修的两项体验问题：**

1. **色彩与亮度异常（按机主选择暂缓）**：`libcamera 0.7` 目前回退至 `uncalibrated.yaml`，且 `ipa_soft_simple.so` 缺少四颗传感器的 `CameraSensorHelper`（日志提示 `Failed to create camera sensor helper for s5k3p9 / imx709 / imx581 / imx890`）。
2. **切回主摄时卡死（已修复并通过真机验收）**：使用超广角 `imx581`（`cci0` master 1）后再切回主摄 `imx890`（`cci0` master 0）时，首条寄存器写入 `0x0136` 曾稳定复现 `i2c-qcom-cci ac15000.cci: master 0 queue 0 timeout irq=0x00000000 cur=1 exec=3 report=0x00000000`（`-110`），且异常恢复路径伴随 `call_s_stream+0xec / video_start_streaming+0x124` 内核警告。

## 2026 年 12 月 24 日切换卡死修复（cam-app7）与内置常驻集成（split-cam1）

- **根因与补丁**：[`patches/phb110-cci-fix.patch`](../patches/phb110-cci-fix.patch) 增加 CCI 互斥锁与 `last_master` 跟踪，在 `cci_resume_runtime()` 及跨 master 切换时调用 `cci_reset()`；新增 [`patches/phb110-camss-unwind.patch`](../patches/phb110-camss-unwind.patch) 在 `video_start_streaming()` 失败时逆序调用已开启子设备的 `s_stream(0)`。
- **临时启动 `cam-app7`（`12a81330dca770a17dc4df86dafedd4b81246c3c6a67387dbf952c72c7e300a3`）**：真机运行 `stress-switch.sh`（`cam` CLI）完成 12 轮四摄切换（含背靠背及 2.2s 自动挂起后的 `imx581`↔`imx890`），**`PASS=12/12 FAIL=0 GST_RC=0`**（0.468s），0 CCI `-110` 超时、0 内核警告、0 ECC/CRC/溢出/SMMU 错误。
- **内置常驻 `split-cam1`（`15a77e4333e4a8c9e8f0fdd7e4dfa0b0d896795bab23a445894d3a75e75463b7`）**：由 [`scripts/peripherals/build-phb110-split-camera.sh`](../scripts/peripherals/build-phb110-split-camera.sh) 构建，通过 ARM64 QEMU 可读写 + 磁盘 1–5 零写入 + `split1` 回退启动回归；仅安装官方签名 `libcamera-ipa` 与 `libspa-0.2-libcamera`（复用已有 `libcamera0.7`），并同步更新 `phb110-dockerd`、`salami-audio-fix/apply` 与 `salami-ssc-display/bin/boards`。先经临时 `fastboot boot` 演练通过（`ALL_VERIFY_TRIAL_PASS`），再原子写入 `boot_a` 并完成 192 MiB `O_DIRECT` 回读验证；普通重启后 **`ALL_VERIFY_INSTALLED_PASS`**（`SYS_STATE=running`、零失败单元、PipeWire 冷启动自动枚举 4 路 `[libcamera]`、GStreamer `libcamerasrc` 12/12 切换 0.25–0.48s、`ZERO_NEW_ERRORS`）。回退基线保留 `split1`（`295225e1...`）与 `k2`（`8bfc017f...`）。详见 [验证记录](validation.md#12-月-24-日四摄切换卡死修复与内置常驻集成split-cam1)。重启后实屏目视待机主确认。

## 2026 年 12 月 25 日用户态 `libcamera +salami3`（单机 EEPROM 校准、GPU LSC 与端到端声画/相机应用闭环）

在 `unified-v2`（`boot_a=6bfd4116...` 未改写）上完成三轮纯用户态迭代并保留 `+salami2`、`+salami1` 与原版 `0.7.0-1ubuntu2` `.deb` 回退包：

- **`+salami3` 关键指标**：只读提取四摄出厂 EEPROM OTP（跳过序列号 `0x00A0..0x00CD`）并接入 `17×13` GPU `DebayerEGL` LSC 与 `3100K/5100K` AWB 锚点，移除激进未标定 CCM 并加入高光中性化。`imx581` 四角均值 `72.7→80.1`（`+10.2%`，中心 `139.7→139.8`），`imx890` 四角均值 `112.0→130.6`（`+16.6%`，中心 `230.8→230.8`），两摄高光洋红裁切比例均降至 **`0.00%`**；`imx890` AF 精扫锁定于 `bestPos=918`（突破旧 `720` 上限）；GPU SoftISP 12/12 四摄切换 **`PASS=12/12 FAIL=0`**、`ZERO_NEW_ERRORS`。
- **PipeWire 桌面与声画闭环**：中文命名四摄并隐藏内部 `qcom-camss`/`video-codec` V4L2 节点；修复 `dma_heap` POSIX ACL（`group::rw-`）使非席位 SSH/VNC 会话正常跑通 GPU SoftISP；默认开启 Snapshot 硬件编码。10 秒扬声器→麦克风声画回环 + `720p30` H.264/AAC MP4 达 **`483` 帧 / `16.10s`（30.00 fps）**、`AV_DECODE=PASS`、`MEAN_LUMA=195.36`、Goertzel 三音调 SNR `64.7–69.3 dB`；GNOME Snapshot 50.0 真实 GUI 成功枚举四摄、配置硬编并进入实时取景画面。详见 [验证记录](validation.md#12-月-25-日单机模组-eeprom-出厂校准salami3暗角与高光紫边修复及声画相机应用闭环验收)。
