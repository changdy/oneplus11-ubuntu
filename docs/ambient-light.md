# PHB110 环境光实机验证

2026-12-14 在国行一加 11 项目 22811 上测试，底包为
`PHB110_15.0.0.831(CN01)`，Ubuntu 构建为
`phb110-ubuntu-userdata-20261205T050700Z`，内核为
`7.3.5-salami-phosh-adsp-rpmh-trial`，使用 A 槽。当前没有拿到真机 lux。

> 12 月 15 日 20:12 [确认无系统总线也能建立直接通道](#系统总线就绪时间与隔离采样)。
> 中断服务和 DAE 仍未发布标识。六路无事件，开机早期连接尚待验证。
> [17:38 启动的故障记录](#12-月-15-日第二次正常重启后连接异常)及临时服务清理已复核。

## 12 月 15 日多传感器交叉检查

设备和底包同上，使用 [完整整合版](full-2026-12-15.md) `full-phb110-20261215-01`。
摄像头试验另行返回内置系统，17:07 和 17:16 的 Bootloader 记录均为已解锁、A 槽成功。
Ubuntu 未导出槽位和解锁标志。通过 USB SSH 复核机型、项目号、系统构建、`boot_a`、
内核 notes、配套设备树、基带和 ADSP 固件摘要。光感会话没有发起重启或重载 ADSP。

17:04 的连接在另一项试验进入 Bootloader 时中断，不计完整窗口。此后两轮从
FastRPC 连接前开始观察传感器进程的诊断消息。17:10 仅在 RAM 副本中移出缺少
`owner` 的工厂结果 `spectrum_test_data`，17:18 保留原件。两轮均验证了 105 个
配置路径和时间戳，解析成功 498 个文件。保留工厂结果时多出该文件的解析错误。
两轮都有注册表初始化成功、SUID 服务读取 `default_sensors` 和五类默认项解码记录。
两轮均未出现服务 400，使用各 15 秒的直接通道发现窗口，采样器均返回 2。

| 单项 | 标识查询 | 17:18 注册表读回 | 有效事件 | 验收 |
| --- | --- | --- | ---: | --- |
| 前置光感 | `ambient_light` 空 | 默认项 61 B，`alsps_platform.config` 546 B | 0 | 未取得 lux |
| 后置光感 | `ambient_light_rear` 空 | `cct_rear_platform.config` 546 B | 0 | 未取得 lux |
| 加速度计 | `accel` 空 | 默认项 61 B | 0 | 未取得静止三轴数据 |
| 陀螺仪 | `gyro` 空 | 默认项 61 B | 0 | 未取得静止角速度 |
| 磁力计 | `mag` 空 | 默认项 61 B | 0 | 未取得磁场向量，未测航向 |
| 距离传感器 | `proximity` 空 | 默认项 61 B | 0 | 未取得远近状态 |

两次发现均有 18 个明确回复。`registry`、`timer`、`remote_proc_state`、`async_com_port`
有标识。除上表六项外，`interrupt`、`data_acquisition_engine`、`resampler`、
`fold_state`、`diag_sensor`、`threshold`、`sensor_temperature`、`pressure` 返回空列表。
第二轮只用实时发现的注册表标识另开通道，18 个组全部收到消息 514。
`dae`、`sns_cm`、`sns_dynamic_libraries` 分别返回 213、111、300 B。`sns_irq` 为
0 B，原厂 JSON 与注册表均只有 `owner`。BMI26x、ICM4x6xx、LSM6DSV 两组、
AK0991x、MMC56x3x、TMD2755 等候选平台配置可以读回。长度只计组数据载荷，
不能确认实际装配型号、总线探测成功或校准有效。

两轮诊断均先见 DAE 的 `caller=1, avail=0, sdc_state=3`，随后注册表发布可用。
固件内部只观察到 `suid` 新建了到 `registry` 的流。第二轮稍后另有采样工具发起的流。
未见中断服务和 DAE 建立到注册表的流。对照 .831 固件，DAE 处理注册表事件后有
`caller=2` 的第二处可用性检查。即便 SDC 状态值为 3，仍需满足另一个标志。
两轮没有捕获该次检查，不能单凭状态数字认定 SDC 故障。日志只覆盖采集窗口。

[平台组](../build/phb110-als-20261215/full-platforms.log) ·
[隔离工厂文件](../build/phb110-als-20261215/survey-1.log) ·
[保留原厂配置并读回](../build/phb110-als-20261215/survey-2.log) ·
[时序及清理](../build/phb110-als-20261215/survey-2-after.log) ·
[ARM64 回归](../build/phb110-als-20261215/survey15b.log)

### 一次性查询的清理时序

对照原厂 .831 的 ADSP 固件，中断服务和 DAE 初始化代码通过同一函数查询
`registry`，它的普通调用传入 `register_updates=0`。SUID 服务会给这类请求设置
计时器，延时参数是 `(6 << 32) + 4230196224 = 30000000000` 纳秒。清理分支会移除
未要求持续更新的请求，包括尚未得到标识的项。注册表发布时，SUID 服务还会遍历
现存查询并通知匹配的客户端。

17:25 用临时对照程序请求 18 项，名称带结尾空字符，设 `register_updates=0`、
`default_only=1`，保留通道 36 秒。未订阅物理数据流。标识发现与两轮持续订阅一致。
诊断接收时刻从最后一条 `Suid timer started` 到 `Suid timer fired` 为
40.354 − 10.148 = 30.206 秒，随后明确移除了全部 18 项，包含 `registry`、
`interrupt` 和 `data_acquisition_engine`。这个计时起点是最后一次设置计时器，
不能直接当作开机后的固定截止时间。观测到的是外部对照查询的清理，
仍需验证开机时的内部查询是否也在注册表就绪前被清理。

同一次开机内核记录 ADSP 在 4.510 秒进入运行态，四个原厂分区的 udev 初始化时刻在
30.466 至 30.565 秒，`systemd-udev-trigger.service` 在 31.436 秒完成，SSH 服务
在 44.305 秒启动。上一次开机 USB 载波事件和首次 SSH 分别约在 73 秒和 88 秒。
后续实验优先比较注册表提供时间，保留已验证的内核和原厂配置。

[一次性查询](../build/phb110-als-20261215/oneshot-results2.log) ·
[内核时序](../build/phb110-als-20261215/oneshot-status.log) ·
[设备就绪时序](../build/phb110-als-20261215/ssc-timing.log) ·
[清理](../build/phb110-als-20261215/oneshot-clean.log)

### 整合版开机早期采样

这次只试验 Ubuntu 用户空间的注册表提供时机，未使用 12 月 14 日的试验内核。
另行取得机主授权后，17:33 在匹配的内置 A 槽系统上核对机型、系统与固件摘要、
内核与设备树、解锁和槽位的最近记录。通过只读原厂挂载在本机暂存一份配置，
复核 105 个索引项，保留工厂文件。按内核分区标签和设备号定位的 `boot_a`
与正常设备链接一致。启动受限测试进程并运行 `--help`，未连接 ADSP。

[一次性服务](../config/salami-ssc-once.service) 和
[部署前检查](../scripts/peripherals/run-salami-ssc-once.py) 不随系统镜像安装。
工具构建会在输出目录单列服务文件。仅供明确授权的实机试验，临时目录
`/var/lib/salami-ssc-once` 要求 root 所有、权限 0700。内容为同机工具 `bin/`、
`stage-salami-ssc-live.py --direct` 得到的 `live/`、覆盖这两棵树的 `SHA256SUMS`
和最后创建的空目录 `armed`。新版需先完成[快照预检](#单次启动快照和连接时限)。
私有副本含校准信息，不得上传、提交或用于其他手机。
服务启动时先消费标记并同步目录，核对整合版内核、设备树和启动分区，
只在系统启动 26 秒内等待设备，28 秒之前才允许发起直接连接。
子进程使用独立的 RAM 副本和 10 秒分项采样。结果留在该目录的 `survey.log`。
试验结束需要移除单元及其链接、私有副本和临时目录。

17:34:34 确认位于登录页、只有本次 SSH、无通话和运行中的容器、没有关机阻塞，
通过 logind 请求一次正常重启。未进入 Bootloader、刷写、切槽或单独重载 ADSP。
服务在第 16.384 秒开始执行，至第 31.099 秒已超过等待窗口，未连接 FastRPC。
峰值内存 159.5 MiB，接近服务的 160 MiB 上限。改为对 `boot_a` 分块直接读，
避免整分区读取占用页缓存。仍核对完整 SHA-256。相同内存上限下，在已启动的
真机上复核摘要耗时 0.784 秒，峰值内存 12,521,472 字节。重新检查一次性标记后，
17:38:30 发起第二次普通重启。

[工具构建与 ARM64 回归](../build/phb110-als-20261215/survey15d.log) ·
[启动检查](../build/phb110-als-20261215/early-preflight1.log) ·
[单次标记](../build/phb110-als-20261215/early-arm.log) ·
[普通重启](../build/phb110-als-20261215/early-reboot.log) ·
[超时退出](../build/phb110-als-20261215/early-result1.log) ·
[分块校验](../build/phb110-als-20261215/early-profile2.log) ·
[修订版回归](../build/phb110-als-20261215/survey15e.log) ·
[第二次普通重启](../build/phb110-als-20261215/early2-reboot.log)

### 12 月 15 日第二次正常重启后连接异常

17:38:30 logind 确认普通重启。17:39:59 Windows 重新看到带 IPv4 地址的 USB NCM。
后续 USB IPv4 和已配对的链路本地 IPv6 上 SSH 都超时。经电脑默认路由连接原 Wi-Fi
地址时，TCP 建立后未收到 SSH 版本行，指定同网段物理网卡后连接超时。
17:44 未枚举出 Fastboot 设备。单独给 USB 网卡续租未收到 DHCP 响应。
17:45 至 17:48，电脑 USB 网卡的接收计数一直为 765 字节。稍后增加至 3631 字节，
仍未续租成功，原 IPv4 租约在 17:49:57 左右到期。17:51 复查，不依赖该租约的
USB IPv6 SSH、内核日志服务和同网段 Wi-Fi SSH 均超时，Fastboot 设备数为 0。
18:12 电脑一度重新拥有预期的 USB DHCP 地址，接收计数增加至 8912 字节。
使用该地址再次尝试 SSH 仍超时。18:14 原地址已不可用，观察至 18:16:42
未再获得预期租约。[本机观测记录](../build/phb110-als-20261215/early2-observer2.log)
不能凭重新枚举确认 Ubuntu 启动成功，也不能由此判断卡在哪个驱动。
实屏未目视确认。

19:07 再次经 USB SSH 登录时已是另一次启动。机型、整合版内核、设备树、固件、
`boot_a` 和内置根均匹配。上次启动的日志显示，服务在 18.529 秒启动，25.262 秒
开始核对设备，47.902 秒完成整分区摘要，47.985 秒因超出窗口退出。服务累计消耗
21.704 秒 CPU 时间，峰值内存 25.3 MB。没有走到 FastRPC 连接和采样，不能排除
启动时额外读盘和 CPU 负载的影响。标记已消耗，恢复这轮未重复执行。19:08 检查
挂载和占用，核对摘要后删除旧服务、链接和快照，重读 systemd 并确认单元不存在。

按内核消息的源时间，ADSP 在 5.202 秒进入运行态，FastRPC 首条初始化消息在
80.429 秒。约 81 秒出现显示超时和复位异常，92.401 秒 `sugov:3` 停在
`rpmh_write_batch`，93.419 秒 TCS 等待超过 1000 ms。地址 `0x50000` 和
`0x50068` 的状态均为 `0x10101`，IRQ 14 状态为 1，GIC 显示中断待处理。
155.548 秒起可见 CPU 0 软锁死，涉及块设备工作线程，547.369 秒又涉及 USB
`irq/164-dwc3`。这能解释通信异常，仍无法确定最初的触发原因。

[修订版启用](../build/phb110-als-20261215/early-new.log) ·
[USB SSH](../build/phb110-als-20261215/early2-result3.log) ·
[远程连接复核](../build/phb110-als-20261215/early2-observer.log) ·
[恢复后复查](../build/phb110-als-20261215/recovery-1907.log) ·
[服务日志](../build/phb110-als-20261215/recovered-boot-events.log) ·
[内核时序](../build/phb110-als-20261215/previous-kernel-stack-1908.log) ·
[旧服务清理](../build/phb110-als-20261215/once-cleanup-1908.log)

### 12 月 15 日提前加载 FastRPC

19:14 在同一整合版做晚连接对照。工作进程启动于开机后 118.361 秒。15 秒内
收到 18 项标识查询的答复，仍只有之前四项非空。18 个注册表组均有应答。
前后光感、加速度、角速度、磁场和距离均无标识或有效事件。

`survey15h` 将 `boot_a` 全量摘要和快照校验移至部署时的 `--prepare`。
这个步骤不会创建 `armed`。执行时先消耗标记，核对设备、内核、设备树、固件和
模块摘要，再用分区大小和首尾各 64 KiB 检查变化。这项快速检查无法发现中段
单独变化，返回系统后还需复核整个分区。限开机前 26 秒、ADSP 正在运行且无试验锁
时尝试加载内置系统原有的独立 `fastrpc.ko`。已加载时跳过，绝不卸载。
早期采样使用本机配置快照，所有传感器写入均在 RAM 副本。

[晚连接对照](../build/phb110-als-20261215/survey-late-1914.log) ·
[模块检查](../build/phb110-als-20261215/early3-system-check.log) ·
[工具及 ARM64 回归](../build/phb110-als-20261215/survey15h.log)

19:20:12 摄像头试验返回前的 Bootloader 记录为已解锁、A 槽成功。返回后核对
整合版、原厂固件、启动分区和 105 个配置索引，确认系统空闲。经机主授权、现场
可恢复的条件下，19:22:52 由 logind 确认一次正常重启。未刷写、切槽、修改内核
或单独重载 ADSP。工具包 SHA-256 为
`f551a33a1529787ad78a2b7b9673b88e097b8e4d3cb6db0e6c3b4221ab43df79`。

| 本轮开机后 | 观测 |
| ---: | --- |
| 2.608 秒 | ADSP 运行 |
| 16.000 秒 | systemd 启动试验程序 |
| 23.437 秒 | 开始检查设备 |
| 24.336 / 24.669 秒 | FastRPC 初始化，随后设备节点可用。前一轮自然加载在 69.048 秒 |
| 30.719 秒 | 复制目录后进入采样脚本，此时已超出 28 秒门限 |
| 44.440 秒 | 脚本完成校验等准备，触发超时保护，未连接 SSC |
| 114.913 秒 | 清理后另开 RAM 对照，首次实际连接。发现窗口 15 秒 |

19:24 经 USB SSH 复核内核、设备树和完整 `boot_a`。保存数据并核对后移除服务、
链接、私有配置和 RAM 试验目录，确认单元不存在。19:25 对照结束后复核无残留，
系统为 `running`，ADSP 运行，USB 和 Wi-Fi 均已连接，未见新软锁死。未目视确认实屏。

两次晚连接的 18 项发现和 18 组读回长度一致。提前加载驱动后，`interrupt` 和
`data_acquisition_engine` 仍为空。前光感、后光感、加速度计、陀螺仪、磁力计、
距离传感器的有效事件分别为 0、0、0、0、0、0。没有取得照度差或静止向量。
本轮只证明可以提前加载驱动。尚未验证提前提供注册表能否改变这些结果。

[上轮内核时间](../build/phb110-als-20261215/early3-boot-check.log) ·
[实机预检](../build/phb110-als-20261215/early3-preflight2.log) ·
[一次部署和重启](../build/phb110-als-20261215/early3-reboot.log) ·
[启动与退出](../build/phb110-als-20261215/early3-result.log) ·
[清理](../build/phb110-als-20261215/early3-clean.log) ·
[六路对照](../build/phb110-als-20261215/early3-control.log)

### 单次启动快照和连接时限

`survey15j` 把逐文件校验和打包移到开机前。在匹配的整合版 Ubuntu 上、已取得
当次部署授权后，先核对工具包和服务文件的 SHA-256。准备上述 root 私有目录，
复查 105 项配置路径和时间戳。运行 `python3 -IB /var/lib/salami-ssc-once/bin/run-salami-ssc-once.py --prepare`，
它只校验并产生 `boot-a.check`、`snapshot.tar`、`early.sha256`，不会创建标记、
启动服务或重启。快照只打包已校验的现场文件、直接通道程序、解析器和校验清单。
提交单次标记前复核 `SHA256SUMS` 和 `early.sha256`。不复用上轮数据。

[开机程序](../scripts/peripherals/run-salami-ssc-once.sh) 先删除单次标记并同步目录，
检查匹配的内核、设备树、原厂固件、模块、启动分区首尾和快照摘要。RAM 解包保留
原文件秒级时间戳。检查 ADSP、FastRPC 竞争以及是否已有 SSC 服务 400。设备准备
限 26 秒，连接限 28 秒。由受限临时单元同时启动原生监听和解析进程。
在打开 FastRPC 设备前、发出连接请求前各用 `CLOCK_BOOTTIME` 再核对一次时限。
没赶上窗口则退出。以上是试验门限，不能推定固件每次都在这个时刻清理查询。

离线构建和 ARM64 回归通过 18 项解析测试、14 项启动测试及 C 通道和注册表隔离
测试。启动测试使用假设备和替代的服务管理器、模块加载器，实际执行脚本与解析管道。
ARM64 监听程序在超过时限时拒绝打开设备。将 Windows 日志行尾还原为 LF 后，
回放 19:25 记录，18 个标识回复、18 组配置和六路空结果一致。手机上另做只读检查，
核实内核上报的分区设备号和大小，首尾校验与 Python 结果一致。

[构建与测试](../build/phb110-als-20261215/survey15j.log) ·
[服务、时限和回放](../build/phb110-als-20261215/survey15j-verify.log) ·
[实机复核](../build/phb110-als-20261215/early3-health-again.log) ·
[分区检查](../build/phb110-als-20261215/early3-edge-verify.log)

`survey15k` 让直接通道解析器同时接受 LF 和 Windows 日志的 CRLF 行尾。
不完整的末行仍不能作证。ARM64 通过 19 项解析测试和 14 项启动测试，直接回放
17:10、17:18、19:14、19:25 的四份实机日志。18 个标识回复逐项一致，
其中 4 项非空、14 项为空。后三轮的 18 个注册表组名和载荷长度也逐项一致。
前两轮从收到 `SSCRPCD UP` 到报告初始化完成的诊断接收时间差分别为 0.770 秒、
1.499 秒，这些是晚连接时的数据，不能据此保证冷启动能赶上窗口。

[四轮结果](../build/phb110-als-20261215/survey-four-controls.log) ·
[新版构建](../build/phb110-als-20261215/survey15k.log) ·
[ARM64 原始日志回放](../build/phb110-als-20261215/survey15k-verify.log)

### 实机文件读取和固件解析时序

12 月 15 日 19:45:48 摄像头试验回程确认 Bootloader 解锁、A 槽成功。回到
`full-phb110-20261215-01` 后核对 PHB110、项目号 22811、.831 固件、
内核、设备树和完整 `boot_a`。ADSP 在开机后 5.125 秒运行，FastRPC 在
68.504 秒开始初始化。此轮未发起重启、单独重载 ADSP、安装服务或修改原厂分区。

19:47:51 至 19:48:32，使用 `survey15l` 在私有 RAM 目录测试原厂配置。
快照解包后逐项对比 615 个文件，105 个配置索引及时间戳均匹配。
快照为 1,884,160 字节，已运行系统内的热缓存验证和解包用时 0.0384 秒。
开机冷缓存、早期调度和服务启动耗时不在这项测量中。

[直接通道的文件读取记录](../scripts/peripherals/salami-ssc-reads.h) 按实际打开的虚拟
文件匹配。只记录每个指定文件首次返回正字节数的时间，不输出文件内容。
先开启传感器域诊断，再运行 15 秒发现、每项 10 秒的直接通道调查。
下表均为开机后的秒数。左列在 Linux 读取完成时取样，右列在 Linux 收到 ADSP
诊断时取样，两者都使用 `CLOCK_BOOTTIME`。诊断可成批到达，差值不能视为固件执行耗时。

| 文件 | 首次读到数据 | 收到解析成功记录 |
| --- | ---: | ---: |
| Vendor 注册表入口 | 121.189628 | 单独读取版本和路径 |
| `sns_irq` | 121.234817 | 121.297155 |
| `alsps_platform.config` | 121.297552 | 121.365345 |
| `dae` | 121.411440 | 121.433956 |
| `cct_rear_platform.config` | 121.440327 | 121.495084 |
| `default_sensors` | 121.527543 | 后续收到五种默认来源的解码记录 |
| `sns_cm` | 121.616578 | 121.656513 |
| 持久化注册表索引 | 121.650752 | 未单列解析结果 |

工作线程在 121.187715 秒启动。121.227835 秒收到 DAE 的
`caller=1, avail=0, sdc_state=3`。121.997449 秒看到 `suid` 建立到注册表的流，
121.997813 秒收到初始化成功记录。首次外部查询在 127.268310 秒，采样工具
直到 142.733839 秒才另建注册表流。498 个文件解析成功，保留的工厂测试文件
`spectrum_test_data` 仍返回 5。没有看到 DAE 的第二次可用性检查，也没有看到
中断服务或 DAE 向注册表建流。能确认加载配置的路径正常，不能确认订阅者收到了更新。

18 个标识查询中仍只有 `registry`、`timer`、`async_com_port` 和
`remote_proc_state` 非空。18 组注册表均应答。前光感、后光感、加速度计、
陀螺仪、磁力计和距离传感器各为 0 样本。退出时关闭诊断，移除 RAM 副本和锁，
确认无遗留映射或挂载。系统和 ADSP 运行正常，USB 与 Wi-Fi 在线。

工具包 SHA-256 为 `eeb2a88f373faa406e53a99f2521cbbddb9afd2f5597d5a19b2e6981fb633a62`。
ARM64 回归通过 20 项采样和 14 项启动测试，另验证两种虚拟路径、重复读取、
零长度、失败和复用文件号的情况。下一轮要比较的是同一文件首次读取时刻和随后
的中断服务、DAE 及各硬件标识。只有获得相应的有效事件才能判定硬件验收。

[离线构建](../build/phb110-als-20261215/survey15l.log) ·
[时限及读取校验](../build/phb110-als-20261215/survey15l-verify.log) ·
[实机时序](../build/phb110-als-20261215/survey-read-start.log) ·
[采集与清理](../build/phb110-als-20261215/survey-read-live.log) ·
[时间轴](../build/phb110-als-20261215/survey-read-summary.log)

### 系统总线就绪时间与隔离采样

12 月 15 日 20:03 恢复任务。Bootloader 最近一次记录为 19:45:48，已解锁，
A 槽成功。核对设备、.831 底包、当前整合版内核和设备树、完整启动分区、原有模块
及系统空闲状态。经本次单独授权，使用 `survey15l` 在内置 Ubuntu 预检并试解包，
20:04:34 通过 logind 正常重启一次。未刷机、切槽、修改内核或单独重载 ADSP。

| 开机后 | 实际事件 |
| ---: | --- |
| 4.183 秒 | 内核报告 ADSP 运行 |
| 17.912 秒 | systemd 启动一次性准备程序 |
| 20.12 / 23.45 秒 | 标记已消耗，随后身份与快照核对完成 |
| 24.58 / 25.27 秒 | FastRPC 节点可用，随后完成解包 |
| 26.90 / 27.20 秒 | 请求启动临时采样单元，`systemd-run` 因找不到系统总线而退出 |
| 31.353 / 34.931 秒 | `dbus.socket` 开始监听，随后 `dbus.service` 运行 |

本轮没有启动实际的监听器。20:06 经 USB SSH 取回日志，核对后移除单元、链接、
私有目录、快照和锁。20:07 系统恢复到 `running`，内核及 `boot_a` 未变，
ADSP、USB、Wi-Fi 正常。未目视确认实屏。

新版 `survey15m` 从一次性服务直接调用内置 `bubblewrap` 和 `setpriv`，不在
开机时再申请临时单元。采样进程只能写入 RAM 中的注册表副本，指定的 FastRPC
节点可用，系统总线不可见。启动前检查五组进程能力均清空且禁止获取新权限。
外层服务内存限制为 96 MiB，单个文件上限为 12 MiB，监听和解析合计限时 130 秒。
26 秒准备和 28 秒连接门限不变，仍需核对原生监听器的实际启动时间。

20:11 在已启动的系统上用临时单元模拟外层限制，在隔离环境内按普通晚连接模式
实测。该对照不启用早期模式，不安装开机服务。在 409.751 秒看到监听器，
409.755 秒读取 Vendor 入口，八个指定文件均读到数据。411.359 秒收到注册表
初始化成功记录。18 项标识和 18 组注册表结果与上一轮一致，前后光感、加速度计、
陀螺仪、磁力计和距离传感器均为 0 样本。20:12 清理 RAM 目录与锁后系统正常。
这验证了隔离环境中的直接通道，仍需在开机时测试启动时序。

[预检](../build/phb110-als-20261215/early4-preflight.log) ·
[部署和重启](../build/phb110-als-20261215/early4-reboot.log) ·
[开机日志](../build/phb110-als-20261215/early4-result.log) ·
[总线时序与清理](../build/phb110-als-20261215/early4-system-clean.log) ·
[系统复核](../build/phb110-als-20261215/early4-health.log) ·
[隔离验证](../build/phb110-als-20261215/busless-iso2.log) ·
[ARM64 构建](../build/phb110-als-20261215/survey15m.log) ·
[离线校验](../build/phb110-als-20261215/survey15m-verify.log) ·
[隔离采样](../build/phb110-als-20261215/early4-busless-live.log) ·
[隔离采样时序](../build/phb110-als-20261215/early4-busless-summary.log)

20:15 在相同内置系统上复查 `survey15m` 的启动耗时和保护条件。上次开机中，
解包后到请求启动采样用了 1.63 秒，离连接截止仅剩约 1.10 秒。这次从已校验的
脚本中取出隔离启动命令，将 FastRPC 节点替换为 `/dev/null`，日志发至私有
套接字，保留原生时限判断。运行三次，从发起命令到隔离环境准备好约 20 至
30 毫秒（读数分辨率 10 毫秒）。均在打开节点前拒绝迟到的请求，六路摘要均为
无样本，未启动真实监听线程，测试后清理。以上仅是热缓存启动开销，不计入
光感或其他传感器的硬件验收，不能预判冷启动耗时。

[运行中检查耗时](../build/phb110-als-20261215/early4-check-times.log) ·
[隔离启动与超时验证](../build/phb110-als-20261215/early4-deadline-smoke.log)

## 12 月 15 日整合版复测

16:37 在[完整模块整合版](full-2026-12-15.md)普通重启后，按新内核和 DT 成对检查，使用已核验的 `als15c` 二进制与更新后的入口复测 `direct 30`。注册表、定时器、远程处理器状态有标识，前后光感与中断服务的标识列表仍为空，未取得照度，退出码 2。测试后 ADSP 与基带运行正常，临时目录和锁已清理。[工具回归](../build/full-phb110-20261215-01/als1.log) · [实机结果](../build/full-phb110-20261215-01/installed-light.txt)

同一台 PHB110、同一底包和 Ubuntu 构建。对照[内置 USB 和通话整合版](usb-voice-2026-12-15.md)，
13:51 的 Bootloader 记录显示已解锁、A 槽成功。Ubuntu 没有导出解锁和槽位参数。
经 USB SSH 核对型号、项目号、`boot_a`、内核 notes、配套设备树、基带和 ADSP 固件摘要。
内核版本字符串与旧版相同，原来的工具会因 notes 摘要不同而在连接前退出。
新工具对整合版同时检查 notes 和设备树的 `oneplus,salami-voice-pair`。

- 14:21 至 14:23，在私有内存目录中测试 120 秒发现窗口。105 个原厂路径和时间戳匹配，
  监听器打开了前后光感配置。比较试验前后的两份副本，500 个注册表组文件的内容全部相同。
  本次额外向文件服务提供了原厂注册表列出的 `sns_tppe.so` 和 `chre_qsh_shim.so`。
  文件监视只观察到打开直接通道库。常规工具未加入这两个库。
- 固件返回了非空的 `registry` 标识列表。前后光感、加速度计和采集引擎列表均为空。
  结束时未发现 QRTR 服务 400，采样器退出码 2，没有照度事件。
- 对照校验过的 .831 ADSP 固件，前后光感的初始化代码均查询 `interrupt`、`timer` 和
  `registry`。前置还查询 `resampler`、`accel`、`fold_state` 和 `remote_proc_state`。
  固件的中断服务读取 `sns_irq`。静态代码只能确认发起这些查询，不能证明任何单项是故障原因。
- 通话测试另行执行了三轮正常重启。第三轮通过后，14:36 使用新包运行 `direct 30`。
  `registry`、`timer` 和 `remote_proc_state` 有标识，前后光感、`interrupt`、`resampler`、
  `accel`、`fold_state` 和 `data_acquisition_engine` 均返回空列表。14:38 用临时构建对照，
  在查询名称末尾包含空字符，结果相同。两次均返回 2。常规工具保留原名称编码。
- 14:36:55 单独运行临时只读诊断。固件返回 9 个注册表读回事件，前后光感的
  `config` 和各自的启动配置均有数据。`sns_irq` 返回的组数据为 0 字节，
  原厂 `kailua_irq.json` 与注册表文件均只含 `owner`，不能据此判为缺项。
  按 .831 固件中的前后光感类型标识分别请求标准属性，两次配置调用均返回 -1。
  该诊断的退出码 0 仅表明注册表查询有回复。未将固定标识写入采样器。
- 14:39 清除本轮临时目录和锁。核对 ADSP 运行、FastRPC 空闲、USB 与 Wi-Fi 在线，
  无传感器挂载和映射残留。充电阈值在测试前后均为 0/0，未调整充电设置。
  本轮光感复测没有发起重启、重载 ADSP、刷写分区或改动光源。

下一步需要观察传感器进程在注册表就绪时是否收到依赖更新、中断服务是否发出并收到
`sns_irq` 读请求。外部客户端能读回同名组，无法证明固件内的中断服务已处理该事件。

[内核校验用例](../build/phb110-als-20261215/kernel-gate.log) ·
[ARM64 构建与 QEMU](../build/phb110-als-20261215/als15c.log) ·
[首次实测](../build/phb110-als-20261215/first.log) ·
[注册表比对](../build/phb110-als-20261215/registry-check.log) ·
[依赖查询](../build/phb110-als-20261215/newdirect.log) ·
[固件读回](../build/phb110-als-20261215/attrs.log) ·
[名称编码对照](../build/phb110-als-20261215/namecheck.log) ·
[清理复核](../build/phb110-als-20261215/cleanup.log)

## 验收方式

在手机上保持同一条 `ssccli --sensor=light` 订阅，或锁定直接通道找到的单个光感。
每条有效读数记录带时区的接收时间、相对第一条读数的间隔和 lux。
直接通道保留事件头的 `event_ns` 并据此计算间隔，丢弃重复和倒序事件。
通过 libssc 订阅时只得到文本，使用接收端单调时钟计算间隔。
同一光感任意两条有效读数相隔至少一秒且数值不同时通过。
如果照度短暂变化后回到初值，也会检查首次变化与回到初值之间的间隔。
零照度有效。跳过负数、未完成的行和其他设备输出。脚本不设置背光，也不打开手电。
接收时间与事件时间分开记录。直接通道的时间单位已通过真机注册表事件核对，尚待光感实测。

| 退出码 | 采样结果 |
| --- | --- |
| 0 | 输出两次不同照度和 `PASS` |
| 1 | 收到样本，未确认照度变化 |
| 2 | 未得到有效样本、服务缺失或客户端失败 |

构建、校验、挂载或启动失败时还要查看对应错误，只有采样器的 `PASS` 能作为通过依据。
先前的 [QEMU 桌面接口验证](validation.md#12-月-6-日-ssc-光感与旋转的桌面接口) 使用模拟数据。

### 多传感器采样入口

在下文的临时目录中执行 `bash bin/run-salami-light.sh survey 10`。可指定每个来源
2 至 60 秒，省略时为 10 秒。有 SSC 服务 400 时逐项调用 libssc，当前 ssccli 没有
独立的后置光感选项，陀螺仪文本单位也不可靠，按原始数值记录。直接通道先持续发现
至少 15 秒，逐项使用本轮返回的标识，按来源新建和释放通道，只取每种类型的首个标识。
三轴请求为 10 Hz，光感和距离请求变化通知。检查事件类型、时间戳和状态，
丢弃状态不可靠、缺轴和非有限的读数。最后另开注册表通道只读上述 18 组，
只记录组名和数据长度。未发布标识时不发起对应的采样。

各项分开统计。光感沿用同一来源相隔至少一秒的不同 lux。三轴静态检查分别要求至少
一秒跨度的有效读数，距离只确认是否收到有效远近状态，方向、运动响应、标定和远近切换
另验。`survey` 返回 0 表示上述静态条件及光感变化均满足，1 表示取得部分数据，
2 表示没有可用事件或客户端出错，已有单项证据仍保留。普通 `direct` 光感退出码不变。

实机使用的 `survey15d` 记录了逐项发现结果、事件数、时间跨度和光感变化。
后续 [survey15f 离线回归](../build/phb110-als-20261215/survey15f.log) 增加了逐项
`result`，明确区分无样本、短流、有效向量流、远近状态和照度变化。
16 项采样测试、4 项单次启动检查、C 通道测试及注册表隔离测试通过。测试数据为模拟输入。

为减少中途失联带来的证据丢失，`survey15g` 只在早期试验路径启用
`--boot-evidence`。采样器会向本机 systemd 日志发送关键服务的发现结果、
每个来源的首个有效读数、跨一秒的三轴读数及同一光感首次达标的一对时间和照度。
记录照度变化时保存实际匹配的两条时间，覆盖光照短暂变化后回到初值的情况。
不转发原始诊断行、传感器标识或校准数据。用
`journalctl -b -t salami-ssc-once` 查看本次启动的摘要，历史记录取决于日志持久化情况。
非阻塞发送失败不影响内存采样，摘要可能缺失。此改动未部署到 17:38 的启动中。

[离线回归](../build/phb110-als-20261215/survey15g.log) 通过 18 项采样和 4 项启动
测试，包含模拟日志套接字拥塞与中途停止采样。
[回放先前的三份真机日志](../build/phb110-als-20261215/boot-journal-replay.log)
均识别出 4 个非空列表与 14 个空列表，有效物理样本为 0。

## 本次观测

- 原厂传感器清单含 `ambient_light` 和 `ambient_light_rear`。当前 libssc 的
  `light` 请求使用前者。ADSP 诊断握手确认有 `msm/adsp/sensor_pd`。
- 12:10 左右尝试独立重载 ADSP 后，USB 和 Wi-Fi 断开，手机意外整机重启。没有获得可确认重启原因的日志。
  重新连接后核对 A 槽 `boot_a` 摘要未变，重新运行 GPU 准备服务及 UPower，确认充电阈值为
  75% 和 80%，图形登录进程在运行。实屏未目视验证。此次代码不操作 remoteproc。
- 重启后首次连接前曾在内存中单独试验 SMEM 130（5236 字节）和 SMP2P 的
  `sleepstate` 位 12。临时模块已卸载，共享内存项可能保留至下次启动。未将这些试验集成进工具。
- 12:12 的首次 FastRPC 连接使用原合并目录。ADSP 请求了 `sns_reg_config`、
  `sns_cm`、`alsps_platform.config` 及 TCS3701 配置。配置访问不证明芯片成功上电或开始采样。
  500 个注册表组中，仅 `sns_reg_config` 的 JSON 内容发生变化。其索引含所有原厂路径及新增的合并路径。
- 原厂索引分别列出 88 个 Vendor 和 17 个 ODM 路径。两边都有 `qsh_ble.json`。
  新版文件服务分别映射 `/vendor/etc/sensors/config` 和 `/odm/etc/sensor/config`，
  保存原始 `sns_reg_config` 和 JSON 修改时间。真机确认 105 个路径及时间戳与索引全部匹配。
  原有 initramfs 构建继续使用默认的合并模式。
- 12:34 在同次开机内关闭临时监听器、换用新版本，完整等待 120 秒，没有观察到新的文件请求。
  QRTR 节点 5 未发布 SSC 服务 400。
- 12:39 经机主授权正常重启当前 Ubuntu 一次。在本次开机的首次 FastRPC 连接前开启 ADSP 诊断。
  分目录版本记录到 498 个注册表文件解析返回 0。前后光感平台、TCS3701 和 `sns_cm` 均成功。
  工厂色温测试文件 `spectrum_test_data` 缺少组所有者，返回 5，未修改该文件。
  随后固件报告 `Successfully initialized registry`，默认配置含 `ambient_light`。
  索引重写消失，120 秒内仍未发布服务 400。原厂 Context Hub 使用的时差同步也已独立调用，
  传感器进程收到偏移值，服务未出现。
- 直接通道使用 `dsp_a` 上经过校验的原厂库。用静态 FastRPC 映射和私有 64 KiB DMA 缓冲区，
  为该缓冲区实现共享和释放回调。固件创建通道并返回了真实的 SUID 查询事件。
  查询全部公开条目后逐项读取属性，16 项中含注册表、设备模式、直接通道和数据记录服务，未看到光感。
  固件的采集引擎报告 `avail=0`、`sdc_state=3`，并记录 SDC 活跃比例 100%。
  这些现象仍不足以确定故障原因。
- 约 13:00 电话测试会话完成另一次正常重启。该次首次连接仅在临时 RAM 副本中把
  `dae.use_sdc` 从 1 改成 0，固件读到该组且解析成功。默认工具保持原厂设置。
  随后同一直接通道返回 `registry` 标识列表非空，`ambient_light` 和
  `ambient_light_rear` 列表均为空。尚未验证实际照度事件的编码、校准或变化。
  两次正常重启后均重新核对并恢复 UPower 的 75% 和 80% 充电阈值。
- 13:11 收尾时释放了临时监听器、挂载、映射、锁和四个 RAM 工作目录。
  固件已加载的临时设置和 SMEM 项可能保留至下次启动。系统未报告失败单元，
  Wi-Fi、USB 和 ADSP 在线，`boot_a` 摘要未变。
- 13:16 重新按名称查询，`registry`、`timer`、`device_mode`、`async_com_port` 均有标识。
  前后光感、`cct_rear`、`alsps`、`proximity`、`accel`、`gyro`、`mag`、
  `sensor_temperature` 和 `data_acquisition_engine` 的返回列表为空。
  这次查询覆盖了多类硬件，无法把问题定位到某一枚光感芯片。
- 13:17 直接读取固件内的注册表，收到五个消息号 514 的读回事件，含前后光感平台组、
  `default_sensors.ambient_light`、`sns_cm` 和 `dae`。固件内 `use_sdc=0`，
  原厂只读副本仍为 1。读回只证明注册表的值，无法证明采集引擎实际切换了模式。
  13:20 已清理此次 RAM 目录，USB 和 Wi-Fi 在线，阈值 75% 和 80%。此轮未重启。
- 13:26:59 至 13:27:24 在原内核同一次启动中使用新版采样器执行 `direct 120`。
  105 个路径与时间戳核验成功，注册表标识非空。前后光感在 15 秒发现窗口内均未发布标识，
  返回 2，未进入 120 秒采样阶段。没有照度样本。13:27:38 清理了临时目录和锁，
  核对 ADSP 正在运行、FastRPC 空闲、USB 和 Wi-Fi 在线、充电阈值 75% 和 80%。
- 13:27:54 只读检查当前内核的设备清单。三个 IIO 设备均未导出照度通道。
  现有 I²C 适配器的设备树地址是 `a90000`、`a98000` 和 `884000`，
  注册的客户端为触控、功放和霍尔器件。`geniqup@9c0000` 及其 I²C 子节点均为
  `disabled`。不能以固件中的 `bus_instance` 直接匹配 Linux 的 `/dev/i2c-N` 编号。
  未对总线发起扫描、读写寄存器或更改控制器归属。

## ADSP 启动前初始化试验

[独立内核试验补丁](../patches/salami-ssc-early-trial.patch) 在启动 ADSP 前准备全局
SMEM 项 130，保留已存在的项。Salami 设备树在 ADSP 边增加 `sleepstate`，
内核在发布时设置位 12，休眠时清零，恢复时置位。原先的临时模块是在 ADSP 启动后才补充这些信息。

在单独的 Linux 7.3.5 构建树用 `git apply --check` 核对补丁，再应用并编译
`drivers/soc/qcom/smp2p.o`、`drivers/remoteproc/qcom_q6v5_pas.o` 和
`qcom/sm8550-oneplus-salami.dtb`。反编译 DTB 确认 ADSP 节点与新增项。
ARM64 QEMU 使用模拟内存调用补丁里的函数，验证机型、目标处理器、已有数据和休眠位处理。

完整镜像已离线构建。补丁只在 `--ssc-trial` 时应用，默认构建不变。
使用 [基线脚本](../scripts/rebuild-phb110-base.sh) 的输出和原 AOSP 工具仓库，
在 Linux 文件系统上运行以下命令。此次 GCC 13 使用原构建的 Ubuntu
`13.3.0-6ubuntu2~24.04.1`，通过隔离挂载使用旧工具，不改系统编译器。

```sh
bash scripts/rebuild-phb110-boot.sh "$base" "$aosp_tools" "$new_ssc_output" --ssc-trial
bash scripts/probes/qemu-salami-ssc-boot.sh "$new_ssc_output"
```

构建先复现内置镜像，再编译内建的 SMP2P 和 ADSP 驱动。核对内核配置、内建符号、
initramfs 和配套模块。反编译设备树后仅允许 ADSP 的 `sleepstate` 子节点不同。
试验镜像通过 AVB 哈希核验。QEMU 使用该次构建的驱动函数检查 SMEM 边界和休眠位，
并启动实际 ARM64 Image，在虚拟机上如期拒绝六个几何参数不匹配的虚拟磁盘并关机。
此测试不包含真机 ADSP、光感和 Ubuntu 桌面启动。
另外单独重建既有 `--usb-trial`，镜像与内核 notes 均匹配
[第二版 USB 记录](phb110-usb-2026-12-14.md)。同时指定两种试验会在构建前被拒绝。

| 2026-12-14 产物 | SHA-256 |
| --- | --- |
| 重建的内置镜像 | `cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071` |
| `ssc-trial/boot.img` | `b0560a026117c4fa21e50346398b9f4f014675667468a648be3c9e2588b46441` |
| 试验内核 notes | `ec2df0bb5eb94f2c22ba97e3507a28ccc9df3f3a4155fbcced757c8f11e5e4b0` |
| 更新事件时间的采样工具 | `92401cc84a9860f4c72eea6e1014acbe884082002470a2fbeb1ee487cfda1248` |

### 12 月 14 日临时启动结果

机主最初要求暂不试启动，随后明确同意在无人现场的情况下直接重启。13:35 确认手机
在登录页、无通话及运行中的容器，正常同步并进入 Bootloader。核对设备、已解锁、
当前 A 槽可启动且已成功启动后，用 `fastboot boot` 加载上表试验镜像一次。
未刷写分区或切槽。新启动标识前缀 `9a214168`，内核 notes、设备树节点、
MSM 和 Iris 模块匹配。USB 和 Wi-Fi 自动恢复，未用现场按键，实屏未目视确认。

| 内核启动后的时间 | 本机日志 |
| --- | --- |
| 0.179931 秒 | ADSP 的 `sleepstate` 就绪 |
| 0.208162 秒 | 开始给 ADSP 上电 |
| 0.253117 秒 | 已准备 SMEM 130，长度 5236 字节 |
| 1.360942 秒 | ADSP 报告运行中 |

首次连接使用原厂配置和 `direct 240`。105 条路径及时间戳核对通过，498 个注册表组
成功解析，`spectrum_test_data` 仍报告缺少组所有者。固件报告注册表初始化完成。
注册表标识非空，前后光感均返回空列表，发现阶段退出码 2，未进入 240 秒采样阶段。
采集引擎仍报告 `avail=0` 和 `sdc_state=3`。

13:38 的扩展查询与原内核的返回逐项相同，公开标识仍为 16 项，未发现光感、
加速度计、陀螺仪及磁力计。13:39 通过固件实际读回 `dae.use_sdc=1` 和两组光感
平台配置，确认此次没有沿用早前的临时改值。

13:40:09 至 13:42:14 用 `attach 120` 等待标准接口，未观察到 SSC 服务 400。
13:42:20 至 13:42:42 再开直接通道，注册表有标识，两个光感列表仍为空。
13:42:46 清理了两个 RAM 目录和锁，核对监听器、挂载与映射已释放。
此次结果表明这两项启动时序改动在本机上仍不足以让硬件传感器可用，
不能推断芯片损坏。补丁继续仅供显式试验。

[进入 Bootloader](../build/phb110-als-20261214/sscboot2/entry.log) ·
[临时启动](../build/phb110-als-20261214/sscboot2/fastboot.log) ·
[启动时序](../build/phb110-als-20261214/sscboot2/running2.log) ·
[首次光感发现](../build/phb110-als-20261214/sscboot2/diag-early.log) ·
[退出状态](../build/phb110-als-20261214/sscboot2/direct-end.log) ·
[标识对照](../build/phb110-als-20261214/sscboot2/dc12-result.log) ·
[原厂设置读回](../build/phb110-als-20261214/sscboot2/dc13-result.log) ·
[试验系统状态](../build/phb110-als-20261214/sscboot2/service-observe.log) ·
[服务等待](../build/phb110-als-20261214/sscboot2/attach.log) ·
[开机约七分钟后复测](../build/phb110-als-20261214/sscboot2/final-direct.log) ·
[清理](../build/phb110-als-20261214/sscboot2/clean.log)

### 回到内置系统时连接异常

13:42:51 在试验内核上再次核对 `boot_a` 仍为原摘要、手机处在登录页、没有通话、
运行中的容器和关机阻止项。文件系统同步完成后，于 13:42:52 请求一次普通重启，
没有再次进入临时启动流程。Windows 重新枚举出 USB NCM，USB IPv4 和已配对
Wi-Fi 上的 SSH 都出现过 TCP 连接建立后等不到服务器版本行的情况。经 USB
链路本地 IPv6 也未能登录。13:49:31 电脑仍看到 USB 网卡在线、Fastboot 设备数为 0。
13:49:19 开始的 Wi-Fi 连接约 81 秒后被对端关闭。13:50:59 再查 USB 和 Wi-Fi，
两个入口仍未能登录。没有收到可验证此次启动身份的内核日志。网络连接建立不能证明用户空间恢复。

暂未确认此轮内核标识、桌面、通话、充电阈值和存储状态。现有证据不能确定故障原因，
也无法将其归因于光感改动。不要把 13:35 开始的试验内核本身启动成功计作完整往返成功。
恢复可用后先核对启动标识、内核 notes、`boot_a`，保留 pstore 与上一轮启动日志。

[普通重启前检查](../build/phb110-als-20261214/sscboot2/return.log) ·
[USB 等待](../build/phb110-als-20261214/sscboot2/usb-slow.log) ·
[Wi-Fi 等待](../build/phb110-als-20261214/sscboot2/wifi-slow.log) ·
[Wi-Fi 长连接](../build/phb110-als-20261214/sscboot2/wifi-final.log) ·
[电脑端状态](../build/phb110-als-20261214/sscboot2/return-observation.log)

### 13:53 至 14:01 远程恢复复查

USB IPv4 和配对的链路本地 IPv6 均收到 `OpenSSH_10.2p1 Ubuntu-2ubuntu3.8`
版本行。客户端发出 `SSH2_MSG_KEXINIT` 后未收到对端的同类消息，未完成身份验证，
没有执行手机端命令。USB IPv6 对端的 MAC 与本机 USB 配置一致。第一次等待了
196 秒，缩小协商报文后再次等待 110 秒，均只结束了电脑端的检查进程。
Wi-Fi 两次长连接均在约 81 秒时被对端关闭。

复查途中电脑 USB 网卡原有 IPv4 租约失效，仅对此接口请求续租，未收到 DHCP 响应。
USB IPv6 独立于该租约，仍停在相同的 SSH 阶段。两条 USB 路径均未取得认证内核日志。
14:01:37 仍无 Fastboot 设备。此次未重启，未变更手机或电脑的持久网络配置。

[连接摘要](../build/phb110-als-20261214/recovery-1353/ssh-summary.txt) ·
[USB 网卡续租](../build/phb110-als-20261214/recovery-1353/ncm-renew.txt)

20:08 从新的 Wi-Fi 地址核对原主机公钥后恢复登录。实读内核与 12 月 13 日内置版一致，随后恢复 USB 枚举和传输。前两次启动留下的短日志不足以确定最初失联原因。[晚间复查与 USB 对照](phb110-usb-2026-12-14.md#内置版恢复和对照)

## 复验流程

遵循 [实机操作与回退](../AGENTS.md) 的设备、底包、解锁状态、槽位和恢复条件核对要求。
单独运行采样工具无需更换内核、安装常驻服务或写入原厂分区。请勿通过停止 ADSP 来重试。
构建使用 Linux 文件系统、新输出目录、已初始化的主线参考子模块和配套 Ubuntu ARM64 根。
先从 [HexagonRPC](https://github.com/linux-msm/hexagonrpc/pull/27) 获取包含
`40e50412812adce9dddc2be9a4510ebce05eef89` 的仓库。从
[Debian libssc 软件包目录](https://deb.debian.org/debian/pool/main/libs/libssc/)
准备 `libssc-bin` 和 `libssc2` 的 `0.4.4-2.1_arm64.deb`。
构建脚本核对摘要，运行 ARM64 QEMU 测试，再生成 `ssc-tools.tar.gz`。

```sh
bash scripts/peripherals/build-salami-ssc.sh "$hexagonrpc" "$deb_dir" "$arm64_root" "$new_out"
```

把归档传入手机上 root 独占的新目录 `mktemp -d /run/salami-als.XXXXXXXX`，核对归档
SHA-256 后在该目录解包。按需要选择一种模式，使用新目录重复每次准备操作。

| 手机命令 | 用途 |
| --- | --- |
| `bash bin/run-salami-light.sh sample 120` | 仅使用已经可用的 SSC 服务采样，默认模式 |
| `bash bin/run-salami-light.sh stage` | 只检查配置提取和工厂索引，不连接 FastRPC |
| `bash bin/run-salami-light.sh attach 120` | 在空闲的 ADSP 上准备 RAM 副本，启动临时文件服务，最多等 120 秒发现 SSC，再订阅光感 |
| `bash bin/run-salami-light.sh direct 120` | 服务 400 缺失时，经 FastRPC 发现前后光感。最多等 120 秒，找到光感后再单独采样 120 秒 |

`direct` 的发现时间取采样秒数，最短 15 秒，最长 120 秒。发现阶段还查询注册表、
中断、定时器、重采样、加速度计、折叠状态、远端处理器状态和采集引擎。只对前后光感中
首个返回有效标识的设备订阅读数。诊断行的 `empty` 表示固件明确回复空列表。
没有回复和请求失败均不能当作空列表。

`attach` 和 `direct` 遇到已发布的 SSC 直接使用 libssc，已有其他进程持有 FastRPC 时退出。
准备文件树前核对内核、ADSP 和原厂分区，使用只读 dm 映射与禁止日志重放的 persist 挂载。
监听器仅能写入 RAM 中的注册表副本，退出时停止，并设置独立运行时限。试验目录含本机校准数据，
只应保留在私有 tmpfs。结束后核对挂载和监听器均已释放，再清理本轮临时目录。

## 本机记录

[构建与 QEMU](../build/phb110-als-20261214/test6.log) ·
[首次连接](../build/phb110-als-20261214/second-start.log) ·
[目录与时间戳](../build/phb110-als-20261214/mtime.log) ·
[新工具真机提取](../build/phb110-als-20261214/test3-live.log) ·
[再次连接](../build/phb110-als-20261214/reattach.log) ·
[配置请求和启动摘要](../build/phb110-als-20261214/final-status.log) ·
[试验后状态](../build/phb110-als-20261214/final-status2.log) ·
[分目录首次连接](../build/phb110-als-20261214/normal-registration.log) ·
[时差同步](../build/phb110-als-20261214/time-trial.log) ·
[直接通道属性](../build/phb110-als-20261214/dc9-result.log) ·
[SDC 对照](../build/phb110-als-20261214/sdc-loaded.log) ·
[直接光感查询](../build/phb110-als-20261214/test6-direct.log) ·
[内核编译产物](../build/phb110-als-20261214/early-objects.sha) ·
[模拟 SMEM 验证](../build/phb110-als-20261214/early-logic.log) ·
[收尾状态](../build/phb110-als-20261214/clean-status.log) ·
[扩展标识查询](../build/phb110-als-20261214/dc12-result.log) ·
[注册表读回](../build/phb110-als-20261214/dc13-result.log) ·
[再次清理](../build/phb110-als-20261214/review-clean.log) ·
[整机编译](../build/phb110-als-20261214/sscboot2.log) ·
[镜像清单](../build/phb110-als-20261214/sscboot2/SHA256SUMS) ·
[USB 回归](../build/phb110-als-20261214/usb-control.sha256) ·
[试验内核 QEMU](../build/phb110-als-20261214/qemu-ssc-final.log) ·
[新版采样器测试](../build/phb110-als-20261214/test7.log) ·
[新版真机复测](../build/phb110-als-20261214/test7-final-direct.log) ·
[临时资源清理](../build/phb110-als-20261214/final-direct-clean.log) ·
[当前内核控制器](../build/phb110-als-20261214/final-controllers.log)。
本机日志、私有校准数据、二进制和固件不随代码分发。
