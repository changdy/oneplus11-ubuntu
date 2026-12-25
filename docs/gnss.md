# 一加 11 在 Ubuntu 下的 GPS 与北斗定位

12 月 15 日主线已收录[定位补丁](../patches/modemmanager-salami-gnss.patch)、[定位助手](../scripts/salami-gnss.py)与回归工具。构建与离线装入根文件系统时均设 `SALAMI_MM_GNSS=1` 选择 `+salami3`，默认仍为仅修复重连的 `+salami1`。[整合版](full-2026-12-15.md)临时启动和内置普通重启后各收到了 14 组成对报文，均未取得有效定位。历史试验保留在[试验分支](archive.md#试验分支与恢复工作树)。

2026 年 12 月 25 日已升级 `scripts/salami-gnss.py` 并部署至 PHB110 `/usr/lib/salami/gnss`（未改分区或重启）：会话启动时按需自动执行精准 NTP 授时（按 `timedatectl timesync-status` 的 `Root distance` 计算 25–500 ms 误差）、自动检查/刷新 XTRA 预测星历（`timeout=5s` 静默回退），并注入本地粗略位置缓存 `/var/lib/salami/gnss-coarse-pos.json`（`0600 root:root`，不入库；首次获得有效定位后自动保留至多两位小数的 5 km 粗略坐标）。同位置无卡 100 秒前后对照下，同时跟踪去重卫星从 **1 颗（仅 `GPS/L1CA`，27.9 dB-Hz）** 跃升至 **5 颗（含 `GPS/L5Q` 39.4 dB-Hz、`QZSS/L5Q` 34.7 dB-Hz、`BDS/B2aQ` 32.6 dB-Hz 与 `BDS/B1I`、`GPS/L1CA`、`QZSS/L1CA`，共 10 条跟踪流、83/98 份报告维持 5 颗）**，引擎时钟不确定度从 `15.0–6000.3 ms` 收敛至 `0.033–60.41 ms`，直接证实双频前端链路（L1/B1 + L5/B2a）均工作正常；室内仍未完成有效定位解算（`fixes=0`），待室外开阔处验收。详见[板级排查与补验](phb110-gnss-board-2026-12-14.md#2026-12-25-补验结果unified-v2)。

2026 年 12 月 14 日，国行 PHB110 的内置 Ubuntu 已安装 **ModemManager 1.25.95-1ubuntu1+salami3**。已验证应用能请求卫星定位，基带能跟踪卫星，停止时能恢复原有引擎锁。**原位最多同时跟踪到 3 颗卫星，尚未得到有效坐标。** 未验收室外首次定位时间、精度、实际地图应用和重启后的表现。

[12:09 原厂配置与原位对照](phb110-gnss-tracking-2026-12-14.md)确认五个星座已启用。90 秒试验中有 81 份卫星报告同时跟踪到 2 颗 GPS L1 C/A 和 1 颗 QZSS L1 C/A，其他轮次还跟踪过 GLONASS G1。北斗和 Galileo 进入搜索，尚未确认跟踪或副频段接收。全功率和只上报最终位置均未改善定位结果，保留原按需参数。

[原厂设备树与射频板级核查](phb110-gnss-board-2026-12-14.md)对照了量产底包和 Ubuntu 的基带、供电与天线相关配置，列出北斗 B1I、B1C、B2a 与 GPS L5 的分频段验证方法，并说明安卓地图快速显示位置的原因。

## 使用和复验

系统保留原有桌面位置权限，`salami` 用户的位置服务仍为关闭。需要地图应用使用位置时，在系统设置中开启位置服务，并按应用提示授权。当前方案在 ModemManager 收到第一个 GPS 请求时启动，最后一个 GPS 来源关闭时停止。没有开机搜星、定时上传位置或常驻的定位助手。

手机上可单独执行以下命令。第一条只查可用来源和已开启来源。第二条需要系统时间已同步，只联系基带给出的高通 HTTPS 服务器，缓存充足时跳过下载。第三条会在本机进行 180 秒的独立搜星，不要和地图或其他定位测试同时运行。测试输出只包含汇总数据。

```bash
mmcli -m any --location-status
/usr/lib/salami/gnss --assist
/usr/lib/salami/gnss --set-coarse-pos <LAT> <LON> --radius-m 10000
/usr/lib/salami/gnss --clear-coarse-pos
/usr/lib/salami/gnss --seconds 180
```

`--set-coarse-pos` 仅将粗略区域坐标以 `0600 root:root` 写入本机 `/var/lib/salami/gnss-coarse-pos.json` 并立即通过 QMI LOC `0x39` 注入基带（不打印坐标、不上传第三方）；`--clear-coarse-pos` 删除本机缓存。后续每次收到有效卫星定位时，助手也会自动将位置四舍五入至两位小数（`radius=5000m`、`source=gnss`）刷新本地缓存，供下次冷启动加速搜星。

独立测试返回 0 表示收到过有效卫星定位，2 表示超时未定位，1 表示执行失败。可在开阔处脱离电脑复验，记录 `fixes`、首次定位秒数 `ttff_s`、最大同时跟踪数 `max_tracking` 和 `peak_cn0`。搜索列表长度、定位进度报告和地图上的网络位置均不能证明卫星定位通过。开发时可用应用接口测试（`scripts/probes/test-salami-gnss-live.py`）分别检查 NMEA、双来源、RAW 和关闭状态。该脚本的 PASS 表示启停和数据传递正常，真实定位需另看 `valid_samples` 与 `also_raw`。

## 实机修复与结果

本轮对照仓库内三个一加 11 移植项目、[一加 10 Pro 的 LOC 探针](../references/oneplus-negroni-arch-linux/artifacts/gnss-20261112/probe.py)与[辅助数据脚本](../references/oneplus-negroni-arch-linux/scripts/gnss-assist.py)，再按 PHB110 的实际响应实现。消息格式参考 [libqmi 1.38.0](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-loc.json) 和[高通 LOC v2 接口](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L2079)。下列结果均来自这台 PHB110，时间为北京时间。

| 验证 | 结果 |
| --- | --- |
| [事件注册对照](../build/phb110-gnss-fix-20261214/register.log) | 11:17，同一个 NMEA 事件掩码，未附框架客户端身份时返回 QMI 48，带 AFW 字段后注册成功。此时引擎仍为 `all`。这能解释注册失败，不能确定旧版启动时缺少能力的原因。 |
| [直接搜星](../build/phb110-gnss-fix-20261214/direct-2.log) | 38 秒内有 38 份进度报告，搜索列表最长 66 项。按扩展卫星表的有效位和跟踪状态 3 计数，最多同时跟踪 2 颗，未完成解算。 |
| [辅助数据更新](../build/phb110-gnss-fix-20261214/assist.log) | 同步时间后，用 `QueryXtraInfo` 获得服务器，从高通 HTTPS 下载 60,735 字节并分 60 块注入，全部收到确认。基带回读有效至 12 月 21 日 10:00。[重复执行](../build/phb110-gnss-fix-20261214/assist-2.log)复用了缓存。没有向服务器提交坐标。 |
| [更新后高精度请求](../build/phb110-gnss-fix-20261214/direct-3.log) | 190 秒内 189 份报告全为进行中，最多跟踪 1 颗，未收到基带 NMEA 事件。[随后 60 秒](../build/phb110-gnss-fix-20261214/helper-60.log)仍为 1 颗，峰值 C/N₀ 约 36 dB-Hz。 |
| [内存试运行](../build/phb110-gnss-fix-20261214/trial.log)与[首次安装](../build/phb110-gnss-fix-20261214/install.log) | 机主授权后在无活动通话时验证，能力位从 9 增至 15。初版 `+salami2` 能传递 GN 前缀的 GGA/RMC，随后因桌面兼容性更新。 |
| [最终版安装和两轮启停](../build/phb110-gnss-fix-20261214/geoclue/upgrade.log) | 11:42 升级为 `+salami3`。11:42:57 蜂窝已连接，IMS 已注册。D-Bus 来源按 9 → 13 → 15 → 11 → 9 切换。两轮分别读取 13 和 7 组成对报文，校验和正确，有效定位均为 0。 |
| [最终版 180 秒独立复测](../build/phb110-gnss-fix-20261214/geoclue/final-180.log) | 11:43 至 11:46，收到 180 份报告，最多跟踪 0 颗，`fixes=0`，返回 2。原位各轮均未达到真实定位验收条件。无法仅凭这些数据区分遮挡、天线或剩余软件问题。 |

[手机状态](../build/phb110-gnss-fix-20261214/geoclue/final-user.log)与[运行进程复核](../build/phb110-gnss-fix-20261214/geoclue/final-root.log)确认 GPS 来源均关闭，引擎锁回到 `all`，无残留定位进程，桌面位置权限仍关闭。ModemManager 与 81voltd 自动重启计数均为零。LTE 已连接，IMS 已注册，语音和短信服务显示可用。本轮未实拨、收发短信或验证蜂窝外网。已[清理临时文件](../build/phb110-gnss-fix-20261214/geoclue/cleanup.log)，未重启手机、切槽、替换内核或改写基带固件。

## 按需定位的实现

- ModemManager 补丁（`patches/modemmanager-salami-gnss.patch`）仅在设备树匹配 Salami、使用 `qcom-soc` 插件且助手可执行时添加 GPS RAW 和 NMEA 能力。沿用 ModemManager 权限检查，首个 GPS 请求才查找 LOC 端口，避免初始化时解锁和等待辅助数据。能力值 15 只说明软件提供这些来源。
- 定位助手（`scripts/salami-gnss.py`）先以 AFW 身份注册位置和卫星事件，再启动会话。遇到原始锁 `all` 时暂用 `mt`，只允许本地发起。最后一个 GPS 来源关闭、父进程管道关闭或收到正常终止信号时，停止自己的会话并恢复原锁。手动诊断、更新辅助数据与应用定位互斥。强制杀死进程或基带故障后需复查引擎锁。
- 按原厂配置在应用处理器生成 NMEA。仅接受同一会话、状态成功、来源含卫星、时间与系统相差不超过 10 秒且经纬度在范围内的报告。其他报告不输出坐标，GGA 质量为 0，RMC 标记为 V。仅在应用请求时通过专用管道传递报文。
- [GeoClue 2.7.2 源码包](https://deb.debian.org/debian/pool/main/g/geoclue-2.0/geoclue-2.0_2.7.2.orig.tar.bz2)的 `src/gclue-modem-manager.c` 第 549、558 行按 `$GPGGA`、`$GPRMC` 查找报文。最终版改为 GP 前缀并重新计算校验和。这个前缀不能用来判断实际参加解算的星座。

## 安装前的只读调查

北京时间 11:03 至 11:10，通过已配对的 USB NCM SSH 复查内置构建 `phb110-ubuntu-userdata-20261205T050700Z`，当时运行 `+salami1`，未启动定位。设备树为 `oneplus,salami`、`qcom,sm8550`，系统为 Ubuntu 26.04.1 ARM64，内核为 `7.3.5-salami-phosh-adsp-rpmh-trial`。启动标识与[本次重启后的核验](phb110-volte-boot-2026-12-14.md)一致，`modem.mdt` 摘要匹配 [PHB110_15.0.0.831(CN01) 基线](../build/freeze-mdss-20261208/reference-radio.txt)。本次 Ubuntu 未显示槽位和解锁字段，A 槽及已解锁状态沿用[当天 Fastboot 记录](../build/mm-lab-20261214/series-P2/P/fastboot.log)。

| 层次 | 只读结果 | 含义 |
| --- | --- | --- |
| 国行规格 | GPS L1/L5，北斗 B1I/B1C/B2a，Galileo E1/E5a，GLONASS G1，QZSS L1/L5 | [一加中国参数页](https://www.oneplus.com/cn/11/specs)列出五套卫星系统。未实测 Ubuntu 使用的星座或频点。 |
| 基带 | `qrtr-lookup 16` 返回 LOC v2，实例 0、节点 0、本次端口 141。旧 PDS 服务 6 未列出 | 可以通过 `qrtr://0` 直接查询。早期[基带离线记录](../build/field-hardware-20261205T0004Z/detail.log)已不代表现状。此路径不依赖 `/dev/gnss0`，复测时按服务发现端口。 |
| ModemManager | `qcom-soc` 插件，主端口 `qrtr0`，状态 `connected`。D-Bus 的 `Capabilities` 和 `Enabled` 均为 9，即 `3gpp-lac-ci` 和 `cdma-bs` | 两项均为蜂窝来源。能力列表本身缺少 `gps-nmea` 和 `gps-raw`，单独打开桌面定位开关无法补齐。[Location 接口](https://www.freedesktop.org/software/ModemManager/api/latest/gdbus-org.freedesktop.ModemManager1.Modem.Location.html) · [来源位定义](https://github.com/linux-mobile-broadband/ModemManager/blob/main/include/ModemManager-enums.h) |
| QMI LOC | 引擎锁 `all`，模式 `standalone`。查询 NMEA 类型返回 QMI 94 `NotSupported` | [高通接口定义](https://github.com/qualcomm-linux/location-apis-qcom/blob/aa950a783a4b8fbb41807bab4d840d44643878a9/loc_api/loc_api_v02/location_service_v02.h#L5663)中 `all` 锁定所有定位会话。模式只说明当前配置。94 仅针对这条类型查询，无法推断能否接收 NMEA。 |
| 辅助数据 | 预测轨道数据从 12 月 1 日 12:00 UTC 起有效 72 小时，已于北京时间 12 月 4 日 20:00 到期 | 可能影响首次定位耗时，不能解释 D-Bus 缺少 GPS 能力。另查数据源时一次超时，未确定可用服务器。未下载或注入数据。[时间字段解析](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/qmicli/qmicli-loc.c#L1535-L1538) |
| 桌面 | GeoClue 2.7.2-2ubuntu3 的 `[modem-gps]` 配置为 `enable=true`，服务采样时未运行。`salami` 用户的 `org.gnome.system.location enabled` 为 `false` | [GeoClue 来源配置](https://manpages.ubuntu.com/manpages/resolute/man5/geoclue.5.html)和用户对应用的授权分开检查。服务空闲时的状态不能单独判定故障。 |

[真机复核日志](../build/phb110-gnss-20261214/phone.log)记录了脚本前后的蜂窝状态、引擎锁及服务进程。ModemManager 和 81voltd 的 PID 保持不变，自动重启次数均为零。该检查未测试通话或蜂窝外网。

### 旧版为何可能查得到 LOC 却看不到 GPS

核对了[原先的 ModemManager 1.25.95-1ubuntu1+salami1](phb110-cellular-reconnect-2026-12-14.md)的程序摘要，五份相关源码与 1.25.95 原始源码包逐字节相同。下面的行号对应本地 1.25.95，链接供查阅上游实现。[比对记录](../build/phb110-gnss-20261214/offline.log)

1. **先看客户端分配。** [mm-broadband-modem-qmi.c](https://github.com/linux-mobile-broadband/ModemManager/blob/main/src/mm-broadband-modem-qmi.c) 第 14719–14832 行在初始化时逐个申请 QMI 客户端。分配失败会记调试日志并继续。第 6533–6540 行的 [mm-shared-qmi.c](https://github.com/linux-mobile-broadband/ModemManager/blob/main/src/mm-shared-qmi.c) 仅在能取到 PDS 或 LOC 客户端时添加 GPS 和 A-GPS 能力。[mm-iface-modem-location.c](https://github.com/linux-mobile-broadband/ModemManager/blob/main/src/mm-iface-modem-location.c) 第 1775 行起会复用已加载的非空能力表。
2. **再看引擎锁。** 在仅有 LOC 客户端时，这版初始化逻辑会尝试设置 `MT`，允许本机发起定位。随后添加 GPS 能力的条件是客户端是否存在。当前读到的 `all` 与缺少 GPS 能力要分别排查。现有证据支持优先查初始化时是否拿到了 LOC。普通用户看不到本次服务的启动调试日志，无法确定服务发布过晚、客户端分配失败或其他原因。
3. **最后验证会话启动。** 同一文件第 5667–5756 行先发 `Start`，成功后才注册 NMEA 事件。现装 libqmi 1.38.0-1 的注册接口只提供事件掩码设置。[上游提交 532de37](https://github.com/linux-mobile-broadband/libqmi/commit/532de37e84dac82936b056e28fb71ce4c7af60d6)增加了框架客户端身份字段。[一加 10 Pro 参考试验](../references/oneplus-negroni-arch-linux/docs/gnss.md)曾跟踪到卫星，未获有效坐标。本机已独立复现错误 48，并验证附上身份后可注册事件和启动会话。

### 831 原厂配置的参考范围

重新校验了[已验签 OTA 提取的 vendor.img](../build/peripheral-goal-20261210/cos15-sms-vendor-extract.log)，SHA-256 为 `eede3145b9b93a55cb5fe529a4e907501310fe00f5c72e0a975e85eec4904595`。原厂包含高通 GNSS AIDL 服务、`libloc_api_v02.so` 和 `xtra-daemon`。按 `vendor/etc/gps.conf` 注释，`MODEM_TYPE=1` 指向内置基带，`NMEA_PROVIDER=0` 选择应用处理器生成 NMEA，`AGPS_CONFIG_INJECT=1` 允许注入辅助定位配置。Ubuntu 的 ModemManager 直接请求基带 NMEA 事件，两条路径的输出要分别验证。

`gnss_antenna_info.conf` 中启用天线校正的向量长度被注释，文件里出现的 1575.42 和 1227.6 MHz 不能当作实测接收频点。优先保留本机 COS15 基带、NV、现有内核和蜂窝重连修复。

## 构建、回归和回退

按[蜂窝重连修复的构建说明](phb110-cellular-reconnect-2026-12-14.md#重建与加入镜像)准备源包、交叉编译配置和全新 Linux 输出目录。`salami1` 为原内置版 deb 的绝对路径，`geoclue_tar` 为上文 GeoClue 源码压缩包路径。解析器测试会先核对源码包摘要。

```bash
SALAMI_MM_GNSS=1 bash scripts/build-salami-modemmanager-reconnect.sh "$src" "$stock" "$cross" "$out"
bash scripts/probes/test-mm-reconnect.sh "$out" "$stock" "$sysroot" "$work/rootfs"
python3 -B scripts/probes/test-salami-gnss.py
bash scripts/probes/test-salami-gnss-parser.sh "$geoclue_tar" "$sysroot" "$work/rootfs" "$out/parser"
sudo bash scripts/probes/qemu-mm-gnss.sh "$work" "$out" "$salami1" "$out/guest"
```

新建 Phosh 根文件系统时，在正常构建命令环境中同时指定 `SALAMI_MM_GNSS=1` 和 `SALAMI_MM_RECONNECT_DIR="$out"`。只指定后者仍选择蜂窝重连版 `+salami1`。本次验证了软件包及[离线根文件系统安装](../build/phb110-gnss-fix-20261214/geoclue/stage.log)，未制作或启动新的整机镜像。

- [10 项 ARM64 单元测试](../build/phb110-gnss-fix-20261214/geoclue/arm64-final.log)覆盖报文与卫星表解析、应答顺序、无效数据过滤、异常退出、父进程断开、时间同步、辅助数据缓存和下载地址校验。[解析器测试](../build/phb110-gnss-fix-20261214/geoclue/parser-final.log)将合成数据依次设为无定位、有效定位、失去定位，ARM64 libmm-glib 和 GeoClue 解析结果一致，失去定位后不再返回旧坐标。合成数据只进入离线测试。
- [蜂窝回归](../build/phb110-gnss-fix-20261214/geoclue/reconnect-test.log)完成 2,400 次查询。[QEMU 两次启动](../build/phb110-gnss-fix-20261214/geoclue/qemu.log)验证从 `+salami1` 升级、重启后仍生效、回退到 `+salami1`，各完成 32 轮虚拟 RMNET 接口测试。虚拟机没有实机基带。
- [构建输入](../build/phb110-gnss-fix-20261214/geoclue/BUILD-INPUTS.sha256)和[程序摘要](../build/phb110-gnss-fix-20261214/geoclue/SHA256SUMS)用于核对源码、补丁和手机程序。电脑上的[修复包](../build/phb110-gnss-fix-20261214/geoclue/modemmanager_1.25.95-1ubuntu1+salami3_arm64.deb)、[原包](../build/phb110-gnss-fix-20261214/geoclue/modemmanager_1.25.95-1ubuntu1+salami1_arm64.deb)可用[双包校验文件](../build/phb110-gnss-fix-20261214/geoclue/PAIR.sha256)独立核对。

如需回退，在获准部署、复核手机和确认空闲后，将上述两个包及校验文件放入手机同一目录，执行 `sha256sum -c PAIR.sha256`。全部通过后执行 `sudo dpkg -i ./modemmanager_1.25.95-1ubuntu1+salami1_arm64.deb`，复核版本、进程摘要、LTE 及 IMS。操作会中断蜂窝连接，移除 GNSS 助手，保留原蜂窝重连修复。真机现保留 `+salami3`。

## 复查与后续验收

以手机普通用户执行只读探针（`scripts/probes/check-salami-gnss.sh`）。也可以在电脑仓库根目录使用已核验的 [USB SSH 连接](../README.md)，通过标准输入运行，不必把文件安装到手机。当前版本针对 Salami 的单调制解调器和 QRTR 节点 0。

```powershell
$known = (Resolve-Path build/userdata-install-20261205/ready-c/usb-known-hosts).Path
Get-Content -Raw scripts/probes/check-salami-gnss.sh |
    ssh.exe -T -o BatchMode=yes -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$known" salami@192.168.77.2 "tr -d '\r' | bash"
```

上例使用建档电脑已有的 SSH 登录配置。探针返回 0 表示已发现 LOC v2 且至少一项查询成功。每项错误单独显示，不能据退出码判断定位成功。[ARM64 QEMU 用户态测试](../build/phb110-gnss-20261214/qemu.log)用模拟命令验证了正常返回及部分查询不支持、管理器未运行、服务缺失、节点不符、查找失败、全部超时和机型不符七种情况。

1. 在能看到大片天空的位置，屏幕朝上执行文首的 180 秒测试。若仍只能跟踪 0–3 颗，优先对照不同摆放、遮挡和天线状态。若能持续跟踪 4 颗以上但没有成功报告，用[诊断工具](phb110-gnss-tracking-2026-12-14.md#可复验的诊断工具)核对去重后的卫星数、测量有效位、时间与辅助数据。无需重启 ModemManager。
2. 收到有效解算后再验证应用。检查 GGA 和 RMC 的 UTC 一致且持续递增，GGA 质量有效、RMC 状态为 A，RAW 有对应坐标。经授权后确认 GeoClue 应用可读到新位置，排除 Wi-Fi 和基站定位的影响。[NMEA 字段](https://gpsd.gitlab.io/gpsd/NMEA.html) · [GPS RAW 从 GGA 解析](https://github.com/linux-mobile-broadband/ModemManager/blob/main/libmm-glib/mm-location-gps-raw.c)
3. 结束后复查定位来源、引擎策略、桌面权限和蜂窝状态。日志只记汇总指标，省略经纬度、完整 NMEA 和基站标识。下一次正常开机后再检查按需启停与 [81voltd 恢复](phb110-volte-boot-2026-12-14.md)。
