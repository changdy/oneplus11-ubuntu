# PHB110 前摄、超广角和长焦

**三颗均已在实机连续交付 RAW10。** cam19 至 cam23 共五次 RAM 临时启动，每颗完成七段各 30 帧的采集，合计 630 帧。各段序号连续，cam20 和 cam21 还验证了轮换后重开。[cam23](#cam23) 的前摄和超广角通过开流、控件及停流检查，长焦仍有曝光写入超时。cam21 至 cam23 各路接收 CRC 均为零。

后续 [cam26 帧率复测](camera-performance.md#cam26)中三路各收到 300 帧，前摄、超广角、长焦分别交付 30.27、29.90、30.08 帧/秒，控件均成功返回。2026-12-24 [cam11](camera-performance.md#2026-年-12-月-24-日增益对焦马达与-3000-帧长测cam6cam11) 完成 3,000 帧全零抖动长测（`dw9800s` 硬件 SAC3 直写彻底消除长焦抖动）。同日修复 `imx581`→`imx890` 同总线切换超时并将四摄常驻集成至内置 `boot_a`（`split-cam1`，普通重启后 PipeWire 自动枚举 4 路 `[libcamera]`、GStreamer 12/12 切换零错，详见[验证记录](validation.md#12-月-24-日四摄切换卡死修复与内置常驻集成split-cam1)）；重启后实屏目视与色彩/亮度校准（暂缓）待后续验收。

2026 年 12 月 15 日，国行一加 11 PHB110（22811），`PHB110_15.0.0.831(CN01)`，Salami Linux 7.3.5，解锁的 A 槽。沿用[主摄 cam17](camera.md#cam17) 的临时启动流程。每颗镜头依次开流，依靠 V4L2 缓冲区验证 RAW10 交付。IMX890 在同一设备树中完成识别，副摄试验期间不开主摄。

| 镜头 | 芯片 ID | CCI 总线 / 7 位地址 | MCLK / 复位 GPIO | 接收路径 | RAW10 / 每行字节 |
| --- | --- | --- | --- | --- | --- |
| 前摄 S5K3P9 | 0x3109 | 1.1 / 0x10 | 4 / 120 | D-PHY 4 → CSID0 → VFE0 | 2304×1728 / 2880 |
| 超广角 IMX581 | 0x0581 | 0.1 / 0x1a | 1 / 118 | C-PHY 1 → CSID1 → VFE1 | 4000×3000 / 5008 |
| 长焦 IMX709 | 0x0709 | 1.0 / 0x1a | 0 / 119 | D-PHY 3 → CSID2 → VFE2 | 3136×2352 / 3920 |

## 数据来源和驱动

- 只读核对本机 .831 的 DTBO 和 ODM。DTBO SHA-256 为 `64b6aefe8b7107b6cef0a34dbd7719fabf13332b7b9e35bb1fac3c621d3c1d0d`。对照 [OnePlusOSS Salami 板级配置](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/0241347436d48df011e2a6f6fe2d8740c26a379c/vendor/qcom/proprietary/camera-devicetree/oplus/salami_camera_overlay_common.dtsi) 和 [salami-camera-cphy](https://github.com/fpestudios48/salami-camera-cphy/tree/37cf951f1d4771248b9f2a88a5d264e7b994468b)。本机底包决定模组、供电及时序。
- [提取程序](../drivers/camera/phb110-aux/modes.py) 校验三份原厂模组文件及 [CamX 解析器](../references/oneplus-negroni-arch-linux/scripts/inspect-camera-sensormodule.py) 的 SHA-256，检查地址、ID、上电和下电顺序、分辨率、位深、写入宽度及延时。仅在本机构建目录生成寄存器表。三星 1524 项初始化和 72 项模式设置与内核 s5k3p9.c 对照一致。IMX581 为 171 和 94 项，IMX709 为 1503 和 130 项。
- [设备树](../config/salami-camera-aux.dtsi) 中三路 MCLK 均为 19.2 MHz，依次使用 563.2、421.2、379.8 MHz 链路频率。IMX581 的 L3N 模拟电源在当前 PM8010 驱动中以 16 mV 为一档，原厂 2.904 V 位于两档之间，约束设为 2.896 至 2.904 V，可选档为 2.896 V。未用仪表测量实际电压。共用 N5，超广角另用 PM8550VS_C GPIO4 控制的固定电源。
- [驱动源码](../drivers/camera/phb110-aux/phb110-aux.c) 在探测和每次开流前读 ID，按模组执行供电、复位、模式设置、曝光和增益控制。[CAMSS 补丁](../patches/phb110-camera-aux.patch) 扩展单 VC0 的 RDI0 接收和停流路径，IMX581 使用当前内核的 900 档。没有驱动对焦马达、闪光灯或防抖。

## 验证方法

每次使用新输出目录。构建需要本机已验证的内核基线及三份原厂 `com.qti.sensormodule.*.bin`。输入路径默认是 `build/camera-20261215/stock`，可用 `SALAMI_CAMERA_ODM_DIR`（兼容 `PHB110_AUX_ODM`）指定。可经 `bash scripts/build.sh camera ...` 调用同一脚本；加 `--ram-still` 可构建四摄单帧拍照镜像（使用 [`tools/camera/still.c`](../tools/camera/still.c) 和 [`tools/camera/raw.cpp`](../tools/camera/raw.cpp) 离线解码）。实验构建入口沿用主摄目录，生成的设备镜像与 QEMU 模拟总线分离。

```bash
p=/opt/salami-build
dir=$p/camera-20261215
n=aux-repro-1
bash scripts/probes/with-phb110-gcc.sh bash scripts/peripherals/build-phb110-camera.sh \
    "$p/boot-repro-20261213/base1" "$p/stable-phb110-20261215-01" "$dir/$n" --ram-aux
python3 -B scripts/probes/imx890/power.py "$dir/$n"
python3 -B scripts/probes/test-salami-aux.py "$dir/$n"
VIRTUAL_TIMER=1 bash scripts/probes/imx890/run.sh "$dir/$n" "$dir/test-$n"
```

- 离线检查覆盖实际嵌入的设备树、三颗副摄的 14 处供电或时钟失败及各两轮上下电。ARM64 QEMU 分别模拟错误 ID、模式写入失败、曝光和增益、停流重开、接收完成中断和缓冲区回填。RAM 镜像还验证模块装卸、HTTP 回环与 180 秒返回 Fastboot 的路径。模拟环境不验证真实 MIPI 电气时序或图像。
- 实机每次使用 Bootloader Fastboot 的 `fastboot boot`。先复核设备、底包、内置启动组、槽位、解锁状态、回退路径、镜像摘要和 AVB。只读取日志和统计，未保存照片或 RAW 帧。诊断环境不挂载内置根，倒计时到期返回 Fastboot，再从内置 A 槽正常启动。
- 每次开流固定增益码 128，曝光 100 → 2200 → 100 行，每段取 10 帧。序号 7–9、17–19、27–29 的采样均值各取中位数。帧率用用户态 30 次出队对应的首尾缓冲区时间戳计算，包含排队和统计开销，不能据此判断传感器输出上限。未确认现场光照，前摄亮度接近黑电平。
- 运行 `python3 -B scripts/probes/report-salami-aux.py build/camera-20261215/cam20` 可重新核对媒体链路、每轮分辨率、控件调用、完整帧、序号、接收计数及模块卸载。该轮预期返回非零。CRC 取自 [CSID780 接收器的 0x248](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/0241347436d48df011e2a6f6fe2d8740c26a379c/vendor/qcom/opensource/camera-kernel/drivers/cam_isp/isp_hw_mgr/isp_hw/ife_csid_hw/cam_ife_csid780.h)，是整条接收链的累计计数，无法仅凭这个数判断哪一帧或哪种数据包出错。

## cam19

20:44:15 [临时启动](../build/camera-20261215/cam19/boot.log)，镜像 SHA-256 为 `33138a1a5559cbab293442749cd681309aca4d5ecf6d5b93038112a5f09f9146`。[离线及 QEMU](../build/camera-20261215/cam19/qemu.txt) 通过。[三颗副摄各收到 30 帧](../build/camera-20261215/cam19/camera.txt)，按前摄、超广角、长焦依次为 14.94、5.11、8.28 帧/秒。序号和曝光控制通过，停流后驱动记录三路 `rails=0`。这是驱动维护的使能标志。

[长焦 CRC 为 4](../build/camera-20261215/cam19/active.txt)。先卸载传感器驱动时模块仍被占用，`capture_rc=0`、最终 `finished rc=4`，[严格检查](../build/camera-20261215/cam19/summary.log) 拒绝。20:47:25 [返回 Fastboot](../build/camera-20261215/cam19/return-vars.log)，普通重启后[第 121 秒](../build/camera-20261215/cam19/after.log)核对内置系统、GPT、USB、Wi-Fi 和 IMS 通过。

## cam20

20:50:19 [临时启动](../build/camera-20261215/cam20/boot.log)，镜像 SHA-256 为 `e402894bf8b906e08432e05628286bfc208be4a2a839b33434898567ecb1539e`。摄像头驱动先于 CAMSS 加载，反序卸载时先释放桥接驱动持有的引用。构建时 make 报过时钟偏差，已核对设备树与 cam19 一致，传感器模块只差构建 ID，CAMSS 包含新增计数点，[QEMU](../build/camera-20261215/cam20/qemu.txt) 通过。

[两轮采集](../build/camera-20261215/cam20/camera.txt) 每次 30 帧，序号均为 0–29，停流及模块卸载成功。以下 CRC 依次取每次开流的第 1、10、20、30 次缓冲区完成中断，[停流时的计数](../build/camera-20261215/cam20/active.txt)均与第 30 次一致。

| 镜头 | 两次交付帧率 | 首次 CRC | 重开 CRC |
| --- | --- | --- | --- |
| 前摄 | 14.79 / 14.89 | 0 / 0 / 0 / 0 | 1 / 1 / 1 / 1 |
| 超广角 | 5.03 / 5.10 | 0 / 0 / 0 / 0 | 0 / 0 / 0 / 0 |
| 长焦 | 8.10 / 8.26 | 3 / 4 / 4 / 4 | 3 / 3 / 3 / 3 |

[严格检查](../build/camera-20261215/cam20/summary.log) 保留三次 CRC 异常。20:53:28 [返回 Fastboot](../build/camera-20261215/cam20/return-vars.log)，A 槽解锁、可启动且成功。
[内置系统第 114 秒复核](../build/camera-20261215/cam20/after.log)通过。

## cam21

20:56:22 [临时启动](../build/camera-20261215/cam21/boot.log)，镜像 SHA-256 为 `bfb157e16b0673ea7caaf7713b855d2f01b25bb4b1fa324fc0015730ee25efb9`。一加 [V212 表](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/0241347436d48df011e2a6f6fe2d8740c26a379c/vendor/qcom/opensource/camera-kernel/drivers/cam_sensor_module/cam_csiphy/include/cam_csiphy_2_1_2_hwreg.h)将 D-PHY 最后 16 项标为 `CSIPHY_SKEW_CAL`，[原厂驱动](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/0241347436d48df011e2a6f6fe2d8740c26a379c/vendor/qcom/opensource/camera-kernel/drivers/cam_sensor_module/cam_csiphy/cam_csiphy_core.c)按标志决定是否写入，7.3.5 默认全部写入。试验只在 PHY3 / 379.8 MHz 和 PHY4 / 563.2 MHz、四通道掩码 `0xd5` 下跳过这组校准，另在 PHY1 停流时明确屏蔽中断。[QEMU](../build/camera-20261215/cam21/qemu.txt) 验证了这两个组合以及其他频率的原始写入。

[六次开流](../build/camera-20261215/cam21/camera.txt)共交付 180 帧，[全部 CRC 检查点均为零](../build/camera-20261215/cam21/active.txt)。长焦第二次从 2200 行改回 100 行曝光时，CCI1 主机 0 队列 0 超时，用户态返回 `errno=110`。虽然亮度回落、停流和卸载成功，[本轮仍判失败](../build/camera-20261215/cam21/summary.log)。[主摄 cam17](camera.md#cam17) 有类似超时，发生在另一控制器 CCI0，尚无证据证明原因相同。20:59:31 [返回 Fastboot](../build/camera-20261215/cam21/return-vars.log)，确认仍为解锁且成功的 A 槽。
[第 113 秒](../build/camera-20261215/cam21/after.log)复核内置系统通过。

## cam22

21:02:18 [临时启动](../build/camera-20261215/cam22/boot.log)。7.3.5 的 `i2c-qcom-cci.c` 将运行时自动挂起延迟设为 1 秒。按 cam21 的实测交付时间，长焦和超广角相邻两次曝光写入的间隔可能超过 1 秒。作为对照，[RAM 脚本](../scripts/probes/imx890/ram-init.sh) 只在每次采集期间将对应 CCI 的 `power/control` 从 `auto` 设为 `on`，退出后恢复原策略，再过 3 秒读取运行时状态。未修改总线超时阈值、重试策略或内置系统配置。

[输入清单](../build/camera-20261215/cam22/SOURCES.txt) · [供电失败回归](../build/camera-20261215/cam22/power.log) · [QEMU](../build/camera-20261215/cam22/qemu.txt) · [完整摘要](../build/camera-20261215/cam22/SHA256SUMS)

该轮 `ram/boot.img` SHA-256 为 `3241e366a62fdfdafe31bfa9b2751652888fec2c69e272ea0bc3da98b772f736`。[采集日志](../build/camera-20261215/cam22/camera.txt)显示三颗各交付 30 帧后停止，因控件失败跳过第二轮。[三个接收器 CRC 均为零](../build/camera-20261215/cam22/active.txt)，电源策略均恢复 `auto`，当次检查 CCI0 已挂起，CCI1 仍为活动状态。

长焦写入 2200 行时仍出现 CCI1 队列超时。随后改回 100 行的调用返回成功，[抽样均值](../build/camera-20261215/cam22/summary.log)却为 64.32 → 71.74 → 71.75。这个结果不支持仅靠保持 CCI 活动解决超时。若写操作实际到达了传感器，但驱动收到了超时，V4L2 仍可能缓存上次成功的 100 行，再次请求 100 行时可能省略实际写操作。
21:05:29 [返回 Fastboot](../build/camera-20261215/cam22/return-vars.log)，[普通重启后第 113 秒](../build/camera-20261215/cam22/after.log)复核内置系统通过。

## cam23

新版本为副摄的曝光和模拟增益设置 `V4L2_CTRL_FLAG_EXECUTE_ON_WRITE`，每次显式请求都执行驱动回调。若写入失败，错误照常返回，由后续设置重新写寄存器。为了区分瞬时活动与持续未挂起，恢复原电源策略 3 秒后，若 CCI 仍活动，脚本会再查最多 4 次，间隔 1 秒。

[模拟总线](../scripts/probes/imx890/id-adapter.c) 在写入曝光或增益寄存器后注入 `-ETIMEDOUT`。在相同的 cam23 QEMU 试验环境中只换成 [cam22 副摄模块](../build/camera-20261215/cam23/negative-cam22.log)，虚拟 IMX709 未通过曝光恢复检查。换回 [cam23 模块](../build/camera-20261215/cam23/qemu.txt)，三颗虚拟模组各两次都能识别失败并恢复寄存器。这个对照验证了软件恢复机制，无法确定实机总线超时的起因。

[构建输入](../build/camera-20261215/cam23/SOURCES.txt) · [供电回归](../build/camera-20261215/cam23/power.log) · [全部产物摘要](../build/camera-20261215/cam23/SHA256SUMS)

| 实机镜像及驱动 | SHA-256 |
| --- | --- |
| ram/boot.img | `0df2fef996912d033b21716a5d322c2337f50a1195bb52d05da468a07e64021b` |
| ram/Image | `c10aae1cc0b0370c7be4a7a843f3b4c577b45c0f5263eda1330e9575ca1d0e0e` |
| salami.dtb | `d35d3d9557f58da8ad77ca398eee0af9edb480c2ef8c3121cc1c146cb34f72ab` |
| phb110-aux.ko | `254ac18bc02ccacc5934dc558e0d5e1a08d144a0e35575abe5ebe51173f40021` |
| qcom-camss.ko | `9a153db98160c8593b8bc7d2048c9d130d680eb5cb6372bc58d66988e5aaae30` |

21:07:53 [请求进入 Bootloader](../build/camera-20261215/cam23/enter.log)，服务停止和文件系统同步已记录，SSH 未收到最后一行重启回执。21:08:22 [直接读回 Fastboot 状态](../build/camera-20261215/cam23/entry-vars.log)。随后[重新核对配对设备](../build/camera-20261215/cam23/confirm-fastboot.log)、底包摘要、原始请求时间、解锁及 A 槽状态，保留原请求的 300 秒有效期。21:09:02 [临时启动确认](../build/camera-20261215/cam23/boot.log)。

[逐路采集记录](../build/camera-20261215/cam23/camera.txt)和[驱动计数](../build/camera-20261215/cam23/active.txt)核对如下。采样均值使用 10 位原始码值，未做黑电平扣除。

| 镜头 | 交付帧率 | 100 → 2200 → 100 行的均值 | CSID 包数 | ECC / CRC | 曝光调用 |
| --- | --- | --- | --- | --- | --- |
| 前摄 | 15.00 | 65.52 → 96.75 → 65.51 | 110720 | 0 / 0 | 三次成功 |
| 超广角 | 5.10 | 64.14 → 66.89 → 64.15 | 836786 | 0 / 0 | 三次成功 |
| 长焦 | 8.11 | 64.25 → 69.94 → 64.25 | 412308 | 0 / 0 | 第二次超时，第三次成功 |

每路收到 30 帧，序号均为 0–29，VFE 各完成 31 项。未见尺寸错误、总线溢出或 SMMU 错误。长焦第二次曝光写入 `0x0202` 时 CCI1 主机 0 队列 0 仍超时。此次亮度回落，说明恢复设置已生效。三次停流均成功，传感器驱动的电源使能标志均清零，CCI 电源策略均恢复自动，运行时状态均达到 `suspended`，模块全部卸载。由于一次写入超时，跳过第二轮开流，整批 [finished rc=1](../build/camera-20261215/cam23/status.txt)，[检查脚本](../build/camera-20261215/cam23/summary.log)保留失败。

在独立输出目录 `/opt/salami-build/camera-20261215/cam23-main-repro` 另用 `--ram-stop` 构建了主摄配置，通过 ARM64 QEMU 回归，未在本轮重新测试实机主摄。日志检查器用 `python3 -B scripts/probes/test-salami-aux-report.py` 验证一组完整模拟记录和十种单独注入的错误。

21:12:11 [自动回到 Bootloader](../build/camera-20261215/cam23/return-vars.log)，复查解锁、A 槽可启动及成功标志，再普通重启。[第 118 秒](../build/camera-20261215/cam23/after.log)确认内置 Ubuntu、启动组摘要和六盘主备 GPT 匹配，USB SSH、登录服务、Wi-Fi、IMS 和语音服务就绪。无失败服务或当次启动的严重内核错误。五次测试均未刷写分区、切槽或保存图像，未目视确认实屏。

## 2026 年 12 月 24 日 `cam11` 长测与 `libcamera` 适配

[phb110-aux.c](../drivers/camera/phb110-aux/phb110-aux.c) 已补齐 `hts`、`enum_mbus_code`、`enum_frame_size`、`get_selection`、只读 `HBLANK`/`VBLANK` 与 `v4l2_ctrl_new_fwnode_properties()`；[phb110-vcm.c](../drivers/camera/phb110-vcm/phb110-vcm.c) 改为在首次写入 `V4L2_CID_FOCUS_ABSOLUTE` 时惰性激活，并将 `dw9800s` 改为硬件 SAC3 直写。实机验证见 [cam11 与 cam-app4–cam-app6 记录](camera-performance.md#2026-年-12-月-24-日增益对焦马达与-3000-帧长测cam6cam11)：三颗副摄在 `cam11` 中全部 `over_50ms=0`（长焦 `imx709` 750 帧 `max=33.37 ms`，超广角 `imx581` 900 帧 `max=33.57 ms`，前摄 `s5k3p9` 600 帧 `max=33.10 ms`），并在 `cam-app6` 临时启动中经 `libcamera 0.7` CPU SoftISP + PipeWire 接入 `gnome-snapshot` 50.0 实时预览。
