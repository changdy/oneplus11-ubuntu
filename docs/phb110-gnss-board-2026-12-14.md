# 一加 11 北斗与 L5 的板级核查

> 试验源码见[试验分支](archive.md#试验分支与恢复工作树) `archive/phb110-lab-20261214`。文中试验命令按该分支的文件执行。

2026 年 12 月 14 日，PHB110，项目 22811，底包 ColorOS 15 `PHB110_15.0.0.831(CN01)`。本轮以原厂量产镜像为准，对照公开源码与 Ubuntu 内核、设备树。**目前没有证据指向某一根漏开的 GNSS 天线使能线或电源。** 原厂有射频排线检测和额外的常开电源配置，是否影响 GNSS 仍待实测。没有在手机上改动引脚、供电、共享内存、固件、NV 或服务。

## 先把北斗和 L5 分开

[国行一加 11 规格](https://www.oneplus.com/cn/11/specs)列出北斗 B1I、B1C、B2a，GPS L1、L5，Galileo E1、E5a，QZSS L1、L5 和 GLONASS G1。下表按[北斗信号定义](https://gssc.esa.int/navipedia/index.php/COMPASS_Signal_Plan)与 [IGS 信号表](https://files.igs.org/pub/data/format/rinex305.pdf#page=90)拆分需要比较的信号。

| 中心频率 | 对照信号 | 能回答的问题 |
| --- | --- | --- |
| 1575.42 MHz | GPS L1、QZSS L1、Galileo E1、北斗 B1C | 已出现前两者的跟踪。这里只能确定接收机能取得部分 L1 信号，无法推断 B1C 是否被调度、可见或可跟踪。 |
| 1561.098 MHz | 北斗 B1I | 需独立检查 B1I 搜索和测量。仅有 1176.45 MHz 通路故障不能解释 B1I 和 B1C 都没跟踪。 |
| 1176.45 MHz | GPS L5、QZSS L5、Galileo E5a、北斗 B2a | 若多系统有明确搜索记录且持续无可用测量，而主频信号稳定，才更值得追查共用副频接收路径。同频不保证同一条物理天线链路。 |

[原位对照](phb110-gnss-tracking-2026-12-14.md)的峰值为同时跟踪 3 颗，尚无有效定位。基带允许 GPS、北斗、Galileo、QZSS 副频段（`0x1d`）。[最后 100 秒](../build/phb110-gnss-fix-20261214/compare-1152/default-final.log)北斗单份报告最多 25 条 SEARCH，Galileo 最多 16 条。只有 GPS 和 QZSS 报出有效非零载噪比，跟踪信号约 22.4–29.8 dB-Hz。这个现象跨星座，不能仅归因于北斗开关。辅助数据中有 35 个北斗卫星标志，不能当作看见了 35 颗卫星。接收机有 L5 幅度和增益读数，也不能当作跟踪成功。

旧探针只对 TRACK 行统计信号类型，原始逐星记录没有保留。历史日志不能反推北斗搜索的是 B1I、B1C 还是 B2a，也无法断定是否实际搜索了 L5。

## 量产设备树与 Ubuntu 的对照

- 用本机 OTA 证书复核 [.831 提取记录](../build/phb110-gnss-fix-20261214/board-1344/stock.log)和[模块分区记录](../build/phb110-gnss-fix-20261214/board-1344/dlkm.log)。从 `vendor_boot` 和 `dtbo` 的[镜像目录](../build/phb110-gnss-fix-20261214/board-1344/dt-list.log)选出四个 Kalama / KalamaP 基树及项目 22811 的叠加树 2、3、8。用 `fdtoverlay` [交叉合成 12 份树](../build/phb110-gnss-fix-20261214/board-1344/merge.log)来检查共同配置。具体由引导程序选中哪一个修订尚未确认。[量产镜像摘要](../build/phb110-gnss-fix-20261214/board-1344/stock-images.sha256)可供复核。
- [公开源码](../references/oneplus11-android15/README.md)来自 .860，内核 `c462ef8f` 和模块与设备树 `02413474`。用它解释量产配置，未假设两个版本一致。
- [本机核查脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-gnss-fix-20261214/board-1344/audit.py)通过 libfdt 解析资源引用，并对照 Ubuntu 7.3.5 内置启动镜像存档 `mm-recovery-20261213/mm1` 和 `sscboot2` 试验树。[核查结果](../build/phb110-gnss-fix-20261214/board-1344/audit.log)包含启动镜像摘要验证和追加 DTB 的逐字节比较。未将存档视作本轮在线回读。

| 核查项 | 原厂与 Ubuntu 的差异 | 判断 |
| --- | --- | --- |
| 射频排线检测 | [22811 设备树](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/kernel_platform/qcom/proprietary/devicetree/oplus/salami-22811-kalama-overlay.dts)及 12 份量产组合中，`oplus,rf_cable` 用 GPIO 51，上拉、输入。[内核实现](../references/oneplus11-android15/android_kernel_oneplus_sm8550/drivers/misc/oplus_rf_cable_monitor.c)读取电平，经 `qcom_smem_get(SMEM_APPS, 136, ...)` 更新状态并处理变化。Ubuntu 无对应节点，GPIO 51 的 SPI6 片选所属控制器禁用。 | [量产正常加载清单及模块符号](../build/phb110-gnss-fix-20261214/board-1344/normal-modules.log)确认打包了此驱动。两个分区的模块相同，引用输入、读取、IRQ 和共享内存接口，未发现输出或使能电源的调用。没有证据表明基带用这个字段控制 GNSS。不能强制拉高或伪造排线状态。 |
| 智能天线 | [公共板级配置](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/kernel_platform/qcom/proprietary/devicetree/oplus/salami_overlay_common.dtsi)的 `oplus,wlan-wsa` 在叠加树 2、3 使用 GPIO 98 和 L15B，在 8 缺失。Ubuntu 定义 L15B，GPIO 98 对应禁用的 PCIe1。 | [驱动](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/oplus/kernel/wifi/oplus_wifi_wsa/oplus_wifismartantenna.c)处理 Wi-Fi 天线切换，不能据此给 GNSS 切天线。 |
| L8B 供电 | 原厂 `ldob8 / pm_humu_l8` 为 1.8 V 常开，Ubuntu 对应 PMIC 未声明这一项。[引用明细](../build/phb110-gnss-fix-20261214/board-1344/rails.log)可追到 `periph-1c8`、Explorer 的 SDIO 和 SDHC 电源。 | 未找到 GNSS 直接使用此电源的声明。Linux 未声明也不能证明实物断电。需实测或有原理图才适合改变供电。 |
| 基带电源、时钟和内存 | 原厂 `cx-supply` 和名为 `mx-supply` 的引用实际指向 `cx.lvl` 与 `mss.lvl`。Ubuntu `qcom,sm8550-mpss-pas` 使用 CX 和 MSS 域（0 和 12），两边均有 XO。基带程序、基带设备树、DSM 的起址和长度均一致。 | Linux 的 `drivers/remoteproc/qcom_q6v5_pas.c` 中 [`sm8550_mpss_resource`](../build/phb110-gnss-fix-20261214/board-1344/linux-mpss.txt) 提供基带启动时的电源请求。这不能证明搜星时天线低噪声放大器得到正确供电。 |

三个保留区的起址和长度依次为 `0x8a800000 / 0x10800000`、`0x9b000000 / 0x80000` 和 `0xd4d00000 / 0x3300000`。原厂 DSM 另列，Ubuntu 放入第三个 `memory-region`。[原厂 modem 镜像与设备树分片摘要](../build/phb110-gnss-fix-20261214/board-1344/modem.sha256)及 ELF 头显示 `modem_dtb.mdt` 只有一个 512 字节的加载段。内含的 [Kailua MTP 树](../build/phb110-gnss-fix-20261214/board-1344/platform-mtp.dts)未列出天线、GNSS 或低噪声放大器控制。未覆盖基带内部射频逻辑、板级校准或实际电压。

[原厂 RPMh 命令数据库](../build/rpmh-field-20261207/stock-rpmh-command-database.txt)分别列出 L8B 与 L15B，地址为 `0x41400` 和 `0x40b00`。12 月 10 日的 [Ubuntu 运行中设备树](../build/peripheral-goal-20261210/hall-rpmh-live-supply-map.log)已有 L15B，未列出 L8B。当时的[稳压器状态](../build/black-screen-20261210/stock-phy-drive-final-health.log)给出 L15B 为 1800 mV、使用计数 7。这是旧内核的软件读数，无法代替本次搜星时的电压实测。未找到能与搜星时间对应的 GPIO 51 电平或 SMEM 136 状态记录。

## 不移动手机的下一轮验证

本轮手机 SSH 未能连通，新增统计仅完成离线回归。恢复已配对连接并复核机型、底包、解锁状态、槽位、运行内核与空闲状态后，可在电脑仓库根目录用 PowerShell 运行诊断脚本（`scripts/probes/compare-salami-gnss.py`），无需改包或重启。

```powershell
$known = (Resolve-Path build/userdata-install-20261205/ready-c/usb-known-hosts).Path
Get-Content -Raw scripts/probes/compare-salami-gnss.py |
    ssh.exe -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$known" salami@192.168.77.2 "tr -d '\r' | python3 -I -B - --seconds 100 --measurements --engine"
```

1. 按[高通卫星表定义](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L2389)读取 `sv_signal_rows` 的 `listed / search / nonzero_cn / track`。掩码缺失、为零或不对齐时标为 `unspecified`。多信号组合只算一行。行数跨秒累积，独立卫星峰值看 `max_unique`。
2. 对照[测量报告](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L15205)的 `measurement_signals`。查看同一信号是否有非零载噪比、跟踪以及同时具备新测量与已知毫秒时间的 `fresh_known_ms`。射频报告只提供北斗 B1 / B2 分组时，不把 B2 当成 B2a。
3. 主频也普遍弱时，先核查共性接收条件和板级状态。主频稳定后，若副频没有可识别报告，先核查调度与固件上报能力。若多系统副频一直搜索但无非零载噪比，才提高副频前端的排查优先级。能收到明确的 B2a 或 E5a 测量时，应重新评估整段不工作的假设。
4. 空闲和搜星时只读对照现有 pinctrl、GPIO 使用者及 regulator 状态，不主动申请 GPIO 或写 SMEM。退出码 2 表示超时无有效定位，结束后复核来源和原锁。探针只输出汇总，不保存坐标、卫星编号或原始测量。

[输入摘要](../build/phb110-gnss-fix-20261214/board-1344/inputs.sha256)与 [ARM64 QEMU 用户态回归](../build/phb110-gnss-fix-20261214/board-1344/arm64.log)覆盖 8 个对照探针测试（`scripts/probes/test-compare-salami-gnss.py`）和 10 个既有助手测试，均通过。模拟测试无法验证实际射频接收。

## 安卓手机为什么能很快显示位置

- **地图第一次显示蓝点。** 应用可先取[上次的位置](https://developer.android.com/develop/sensors-and-location/location/retrieve-current?hl=en)，也可由[融合定位服务](https://developer.android.com/develop/sensors-and-location/location/battery)综合 Wi-Fi、蜂窝和其他传感器给出估计，随后用新位置修正。位置的时间和精度半径很重要。国行系统采用的具体服务商另需查证。
- **卫星首次给出有效解算。** 接收机保留有效的时间、轨道和近似位置时可以缩小搜索范围。[Android 15 定位框架](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-15.0.0_r1/services/core/java/com/android/server/location/gnss/GnssLocationProvider.java#L660-L878)有注入时间、下载预测卫星数据、注入位置和选择 SUPL 辅助模式的代码。具体路径由设备能力和网络配置决定。辅助信息无法代替缺失的卫星测量。
- **这台 Ubuntu 的选择。** 已验证按需启动和 [XTRA 注入](gnss.md#实机修复与结果)。要改善首次显示体验，可在用户许可下由应用先显示有来源、时间和精度半径的缓存或粗略位置，拿到新解算后更新。单独考核卫星首次定位时间，安卓侧可用 [usedInFix](https://developer.android.com/reference/android/location/GnssStatus#usedInFix(int)) 核对参与最近一次解算的卫星。当前未接入第三方网络定位，也没有让 GPS 常驻。
