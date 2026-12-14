# PHB110 原位搜星对照

> 试验源码见[试验分支](archive.md#试验分支与恢复工作树) `archive/phb110-lab-20261214`。文中试验命令按该分支的文件执行。

2026 年 12 月 14 日 11:53 至 12:09，北京时间。国行一加 11，PHB110 / 22811，COS15 `PHB110_15.0.0.831(CN01)` 基带，内置 Ubuntu 构建 `phb110-ubuntu-userdata-20261205T050700Z`，内核 `7.3.5-salami-phosh-adsp-rpmh-trial`，[ModemManager +salami3](gnss.md)。沿用同次启动的机型、基带文件和进程摘要核验，以及[当天 Fastboot 的 A 槽与解锁读数](../build/mm-lab-20261214/series-P2/P/fastboot.log)。手机保持原位，USB 为 `high-speed`，使用本机独立模式，未启动网络辅助会话。所有实机记录只含汇总信息。

**此前的 2 颗是原位观测峰值。相同软件现已同时跟踪 3 颗，尚无有效坐标。** 默认会话中有 81 份卫星列表同时跟踪到 2 颗 GPS L1 C/A 和 1 颗 QZSS L1 C/A。普通独立三维解算需同时估计三个坐标和接收机钟差，通常至少需要 4 颗提供可用测距的卫星。[ESA 对解算条件的说明](https://gssc.esa.int/navipedia/index.php/An_intuitive_approach_to_the_GNSS_positioning)。跟踪状态也不能保证有可用于解算的完整测量。

## 原厂配置和其他项目

核对了[原厂 vendor](../build/peripheral-goal-20261210/cos15-sms-vendor-extract.log)，另从同一份 OTA 离线验签并提取 [odm](../build/phb110-gnss-fix-20261214/compare-1152/odm.log) 和 [my_bigball](../build/phb110-gnss-fix-20261214/compare-1152/bigball.log)。原厂 `libgps.utils.so` 包含 ODM 和 my_bigball 配置路径，后者没有 GPS 配置。可在[配置比对](../build/phb110-gnss-fix-20261214/compare-1152/config.log)核对摘要。这些是文件内容，未运行 ColorOS 抓取覆盖次序或最终下发值。

| 比较项 | 发现和判断 |
| --- | --- |
| vendor、ODM 和 [LineageOS 一加 SM8550](https://github.com/LineageOS/android_device_oneplus_sm8550-common/blob/lineage-22.2/configs/gps.conf) | 共同配置为内置基带、AP 生成 NMEA、`INTERMEDIATE_POS=0`、`LPP_PROFILE=2`，GPS、北斗等信号的 `RF_LOSS_*` 均为 0。[LineageOS 的构建规则](https://github.com/LineageOS/android_device_oneplus_sm8550-common/blob/lineage-22.2/common.mk)将文件装入 ODM。高通在[上报信号时处理 RF 损耗补偿](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/LocApiV02.cpp#L3537)，调大该校正值不能提高天线接收能力。 |
| `A_GLONASS_POS_PROTOCOL_SELECT` | 通用 vendor 为 0，ODM 与 LineageOS 为 15。该项选择辅助定位协议。本机以独立模式实际跟踪过 GLONASS G1，不需要靠这个值打开 GLONASS。 |
| `izat.conf` 和系统层 | ODM 选择 `SAP=PREMIUM_ENV_AIDING`，启用 XTRA 守护进程，关闭部分其他进程。系统层另有 `sys_gps_lbs_config.xml` 的 SV 策略和弱信号提示。没有证据表明这些字段限制跟踪数。未向基带写入 ODM 的二进制 `gps*.cfg`。 |
| [一加 Android 15 设备树](../references/oneplus11-android15/README.md)与三个一加 11 移植项目 | 核对公开的 .860 版 22811 设备树以及 `oneplus11-mainline-linux@f0dde10`、`salami-mainline@ffcc607`、`ubuntu-oneplus-salami@d52d8c6`。未找到可用于 .831 真机的独立 GNSS 天线增益控制依据。没有试写 GPIO、射频校准项或 NV。 |
| [一加 10 Pro 的接收增益观察](../references/oneplus-negroni-arch-linux/docs/gnss.md)与 [postmarketOS 的辅助数据方案](https://gitlab.com/postmarketOS/gnss-share/-/issues/10) | 借鉴前者按频段和测量状态取证的做法，并核实预测轨道数据是否在基带内生效。后者讨论了基于 ModemManager 的辅助数据流程。这台 PHB110 已直接通过 QMI 刷新 XTRA。 |

## 基带直接回读

[空闲状态](../build/phb110-gnss-fix-20261214/compare-1152/before.log)显示时间已同步，XTRA 仍在有效期。[只读配置查询](../build/phb110-gnss-fix-20261214/compare-1152/config-query.log)依据[高通星座状态](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L20940)和[多频掩码](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L23913)解读。

- GPS 状态 0 表示强制启用，北斗、GLONASS、Galileo、QZSS 为 1，表示内部启用。NavIC 为 101，内部关闭。副频段掩码为 29（`0x1d`），包含 GPS、北斗、Galileo 和 QZSS。配置为启用不能证明本次已收到相应信号。
- 解算最低仰角为 5°。基带返回的六项屏蔽掩码均为 0，未返回 GPS 屏蔽掩码。全局省电查询 `0x41` 返回 QMI 46，不能判断此全局设置。后续试验只改本次会话功率请求。
- [70 秒引擎报告](../build/phb110-gnss-fix-20261214/compare-1152/engine.log)中，GPS、北斗、Galileo、GLONASS、QZSS 的 XTRA 掩码分别置位 32、35、26、16、3 个。这些是辅助数据覆盖数。引擎时钟不确定度 16.029–16.036 ms，未观察到请求补充时间、位置或预测轨道的事件。定位进度里的来源 13 代表未知，不能据此判定引擎时间无效。[高通时间注入](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/LocApiV02.cpp#L752)使用传入的时间误差。配置里的 `AP_TIMESTAMP_UNCERTAINTY=10` 另用于 [AP 时间戳](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/LocApiV02.cpp#L2539)，未据此把 UTC 注入误差强行缩到 10 ms。

## 同位置软件对照

前四轮的会话均为 1 Hz、高精度，只有中间两轮显式加上 `powerMode=1`。按[高通接口](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L1001)，该请求让接收机全功率工作。每轮独立停止并恢复原锁，时间间隔不同，卫星几何与遮挡未受控。

| 入口与日志 | 时长 | 同时跟踪峰值 | 观测 |
| --- | ---: | ---: | --- |
| [默认 A1](../build/phb110-gnss-fix-20261214/compare-1152/survey.log) | 80 秒 | 3 条 | GPS L1 C/A、QZSS L1 C/A。第一轮按跟踪记录数计，后续增加同一份列表内按星座和卫星编号去重。 |
| [全功率 B1](../build/phb110-gnss-fix-20261214/compare-1152/survey-m1.log) | 80 秒 | 1 颗 | QZSS L1 C/A。 |
| [全功率 B2](../build/phb110-gnss-fix-20261214/compare-1152/survey-m1-2.log) | 80 秒 | 2 颗 | 分时跟踪过 GPS、GLONASS G1、QZSS。各星座峰值不能相加。 |
| [默认 A2](../build/phb110-gnss-fix-20261214/compare-1152/survey-default-2.log) | 80 秒 | 3 颗 | 77 份有列表的报告中有 45 份达到 3 颗。 |
| [默认加测量报告](../build/phb110-gnss-fix-20261214/compare-1152/measurement-baseline.log) | 90 秒 | 3 颗 | 87 份列表中有 81 份达到 3 颗。162 条跟踪测量都有星历，其中 152 条已知卫星毫秒时间。测量条数包含跨秒重复观测。 |
| [仅最终位置](../build/phb110-gnss-fix-20261214/compare-1152/qualcomm-final-only.log) | 100 秒 | 2 颗 | 参照[高通高精度请求](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/LocApiV02.cpp#L10669)，关闭进度报告和假定高度字段，设两个间隔为 1 秒。收到 100 份引擎报告、630 份测量报告，无最终位置。只复现请求字段，未运行原厂 Android 服务。 |
| [恢复默认位置请求](../build/phb110-gnss-fix-20261214/compare-1152/default-final.log) | 100 秒 | 2 颗 | 同样收到 100 份引擎、630 份测量报告，另有 100 份定位进度。97 份列表中 90 份跟踪到 2 颗。 |

最后一轮，GPS、QZSS、北斗、Galileo 和 GLONASS 在单份报告中处于 SEARCH 的数量各自最多为 16、2、25、16、5。仅 GPS 和 QZSS 有有效且非零的载噪比，跟踪项为 22.4 至 29.8 dB-Hz。就本轮信号而言，瓶颈出现在从搜索到稳定跟踪的阶段，早于 NMEA、GeoClue 和地图应用。

各轮有效定位均为 0。全功率和关闭进度报告均未显示可重复的收益，也不能据此判定全功率会降低灵敏度。继续使用原来的按需启动参数。位置报告也承担现有助手的超时检测，直接关闭进度报告会在持续搜星时误报超时，因此测试工具对这个模式单独监测卫星事件。

[高通频段定义](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L22175)给出 GEN9 的参考值。前四轮 Band 1 增益为 −2 至 +4 dB，GPS L1 的 I/Q 幅度约 154–207。未复现一加 10 Pro 曾记录的增益贴住 −12 dB 且幅度超限的情况。Band 5 增益为 +6 dB，L5 幅度约 112–114，偏离该表的标称区间，仍在表列限值内。跟踪报文未显示 L5。引擎和测量报告的干扰掩码未置位，部分固件可选的 AGC 状态未返回。上述数据不能证明天线、接收机或电磁环境完全正常。

## 可复验的诊断工具

诊断脚本（`scripts/probes/compare-salami-gnss.py`）复用手机上 `+salami3` 的助手和互斥锁。按[原有 USB SSH 方式](gnss.md#复查与后续验收)将脚本经标准输入传给手机上的 `python3 -I -B -`，在末尾选择一组参数。运行前核对设备、底包和空闲状态。无需安装新包或重启服务。

| 参数 | 行为 |
| --- | --- |
| `--config` | 仅读取星座、多频、屏蔽、仰角和省电配置。 |
| `--seconds 100 --measurements --engine` | 限时统计卫星、接收增益、测量有效位、时钟和请求。仅订阅本客户端的测量报告，退出时清除订阅。 |
| 追加 `--full-power` 或 `--final-only` | 分别对照全功率或只报告最终坐标。 |

先看 `fixes`，再看 `max_unique` 和 `simultaneous_unique_hist`。仅计同一份报文中状态有效且为 TRACK、系统和编号均有效的卫星。没有列表的报告单列。每个频段的 `track_band_rows` 可能重复统计同一颗卫星。脚本只输出汇总，限时试验的退出码 2 表示未定位。测试工具[源码校验](../build/phb110-gnss-fix-20261214/compare-1152/inputs.sha256)和 [ARM64 回归](../build/phb110-gnss-fix-20261214/compare-1152/arm64.log)包含 5 项新增测试和 10 项既有助手测试。

下一项最有区分度的测试是用同一版软件在开阔天空下复测，先保持 USB 和摆放方式一致，再单独比较脱线状态。如果能持续获得 4 颗以上独立可用测距仍未解算，继续检查测量有效位、信号几何和解算状态。如果开阔处仍只跟踪少量 L1 信号，进一步核查板级天线、供电和射频共存。当前不能把问题归因于单一硬件故障或室内遮挡。

[12:09 收尾核对](../build/phb110-gnss-fix-20261214/compare-1152/after.log)确认会话互斥锁已释放、引擎锁为 `all`、两个卫星来源均已关闭，桌面用户位置开关仍关闭。LTE 已连接，ModemManager 和 81voltd 的 PID 与自动重启数未变。本轮只从标准输入运行测试，未更新手机安装包或重启服务。
