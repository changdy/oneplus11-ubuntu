# 一加 11 重启假死与五项硬件试验

> 试验源码见[试验分支](archive.md#试验分支与恢复工作树) `archive/phb110-lab-20261214`。文中试验命令按该分支的文件执行。

2026 年 12 月 12 日，北京时间，PHB110。**最早能定位到一次故障，尚不能定位到一次引入故障的修改。** 12 月 11 日 13:02 临时启动 NAT 镜像，镜像发出了亮屏命令，网络测试通过。13:05 自动重启回内置 #4，启动标识 `5bddc079`，开机第 56.800 秒视频探测超时。随后根盘日志写入也受阻。[电脑端时序](../build/coordination-20261211/nat-field-live-20261211/observer.log) · [第一条警告和调用栈](../build/coordination-20261211/nat-field-live-20261211/relay-collect.log#L376) · [未完成的 MM1 请求](../build/coordination-20261211/nat-field-live-20261211/relay-collect.log#L685)

## 反重力当时怎么定位

1. 12 月 10 日先提高早期 USB 和 SSH 的可用性，再换 IPA 模块。前两轮能登录，第三轮在 55.262 秒复现。电脑在重启前就启动内核日志接收，分别记录 USB 断开、重新枚举、新启动标识、SSH 和存储状态。即使 SSH 登录不了，也能看到内核卡在哪一步。它还间隔 0.4 秒两次检查阻塞线程，避免把短暂等一帧算作假死。[原报告](../build/antigravity-monitor-20261210/REPORT.md) · [监测脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/antigravity-monitor-20261210/monitor.py) · [第三轮时间线](../build/antigravity-monitor-20261210/round3-soak/observer.log)
2. 在临时系统对比显示时钟配置。第一版能进 SSH，仍有 DSI 发包和刷新超时。把显示和 GPU 时钟驱动保留为模块后，这组错误消失。内置 #4、NAT、两份通话镜像、D 和 Docker 对照版都仍用模块。现有证据不支持这次又把它们改成内建。[第一版日志](../build/antigravity-monitor-20261210/ram-trial-live-1/trial-dmesg.log) · [内核配置差异](../build/regression-20261212/feature-audit/kernel-delta.tsv)
3. #4 安装后的三轮重启和后续长测的四轮重启都有独立启动标识，七份启动日志均有亮屏命令，未检出 RPMh 超时和 SMMU 地址转换错误。长测后来遇到电脑意外重启，不能把整个计划的五小时计作通过。另一次刷写造成的启动槽属性变化也已在当时修复。本次六盘分区表和启动分区通过校验，未动分区。[七轮结果](../build/regression-20261212/feature-audit/antigravity.tsv) · [中断与恢复](../build/antigravity-monitor-20261210/soak-5h-20261210/state.json) · [当前摘要](../build/regression-20261212/feature-audit/identity.log)

## 对上了哪些，哪些仍有差异

用[离线重算程序](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/feature-audit/replay.py)按启动标识和内核消息序号去重。对每次启动取第一次 RPMh 警告的调用栈，并独立读取命令槽。下表的 13 次取自[逐条记录](../build/regression-20261212/feature-audit/cases.tsv)里有 MM0 或 MM1 未完成快照的启动。没有记录到内核身份的标志页停留单列为未知。样本经过筛选，不用于估算发生概率。

| 范围 | 直接观测 | 能解释的现象 |
| --- | --- | --- |
| 反重力第三轮 `1b9bcd37` | [显示恢复调用点](../build/antigravity-monitor-20261210/round3-soak/relay-collect.log#L258)是 `mdss_runtime_resume+0x50/0x2dc`，其后看到共享带宽锁、UFS 和根盘日志线程等待。旧日志缺命令槽快照。 | 能对应到显示路径。前一轮能亮屏的 `4322c82a` 和这一轮都出现 10 条 SMMU 错误，仅凭这些错误无法解释哪轮卡住。 |
| 本轮 5 次显示 MM0 | 其中 4 次与旧调用点完全一致，包括[通话和 IMS 试机返回](../build/coordination-20261211/voice-ims-field-live-20261211-201953/relay-collect.log#L365)。另一次是修过错误处理的 [C 版](../build/regression-20261212/mm-pair-c-live/critical.log)，MM0 仍缺回执，但 SSH 和读盘可用。 | 显示模块影响超时后的后果。尚不能据此认定它导致第一笔请求丢失。 |
| 本轮 8 次视频 MM1 | 全部是 `v4l_id` 经 `iris_set_icc_bw+0xc8/0xf4` 请求带宽。包括 NAT 返回和本次[按键恢复后原版](../build/regression-20261212/watch-d-2h/kernel.log#L361)。 | 开机自动识别视频编解码器就会进入此路径，无须先打开通话或视频应用。只恢复显示模块无法覆盖这条路径。 |

上述 13 份对应的转发记录里都未检出旧的 `Unhandled context fault`。另检索 12 月 5 至 10 日存档中指定类型、单文件不超过 40 MiB 的日志，在 7 日和 8 日找到了三处 MM0 同样缺回执的记录，未在此范围找到对应 MM1 记录。[检索范围](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/feature-audit/scan.py) · [三处原始行号](../build/regression-20261212/feature-audit/pre-11.tsv)

## Codex 在反重力之后实际修好了什么

12 月 10 日，反重力的启动测试通过后，机主仍看到黑屏。Codex 会话《评估手机启动与供电问题修复》在 19:30 记录了关键区别。Ubuntu 能通过 SSH 操作，也已经画出登录页，实际面板却没有画面。后续把验收分为系统能否运行、面板能否回包、实体屏能否看到登录页、熄屏后能否再次唤醒四件事。早前《查找 OnePlus 11 重启问题结论》里已经启用了等显示控制器活动后再保活的服务。

### 当晚的单项对照

四次 WQHD 试验用来回读面板状态的驱动文件完全一致。时间按主机接收 Fastboot 返回的北京时间记录。

| 12 月 10 日 | 当次改动 | 证据 |
| --- | --- | --- |
| 22:39 | 同时恢复旧显示控制器初始化和旧 SMMU 启动映射 | [熄屏前后](../build/black-screen-20261210/wqhd-stock-startup-wake-acceptance.log)都读到面板电源状态 `0x9f` 和型号 `0xa70701`。机主在该轮看到了 Ubuntu 密码页。[同轮现场确认](../build/black-screen-20261210/wqhd-stock-startup-confirmed-physical.log) |
| 22:47 | 保留 SMMU 改动，改为首次恢复成功后在内核中持有电源引用 | [日志显示控制器 On](../build/black-screen-20261210/wqhd-late-hold-wake-negative.log)，没有读到上述两项有效回包。 |
| 22:51 | 只恢复旧 SMMU 映射，保留反重力显示模块 | [唤醒复查](../build/black-screen-20261210/wqhd-smmu-startup-wake-negative.log)同样没取得有效回包。 |
| 22:56 | 保留 #4 的 SMMU 交接，换成 22:39 验证过的显示模块 | [面板状态和型号](../build/black-screen-20261210/wqhd-mdss-startup-wake-acceptance.log)在熄屏前和唤醒后两次匹配。[打包脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/black-screen-20261210/build-wqhd-mdss-startup.sh)核对了 #4 的 SMMU 补丁。 |

**最终保留的组合。** 约 23:01 只备份并替换根盘的 `msm.ko`，保留 #4 启动镜像、原面板模块、SMMU 交接和底层 RPMh 改动。显示模块在枚举子设备前不再强制唤醒 MDSS。既有 `salami-mdss-hold` 服务等 MDSS 进入活动状态才保持供电。该服务在安装后的首次启动约第 53.71 秒完成。随后通过一次熄屏唤醒。[安装凭据](../build/black-screen-20261210/mdss-installed-module.log) · [运行版本和保活检查](../build/black-screen-20261210/mdss-installed-reboot-health.log) · [服务脚本](../build/regression-20261212/display-hold-check.log)

**验证边界。** 23:37 至次日 08:00 的[夜测记录](../build/black-screen-20261210/overnight-20261210-2334/audit-0800.json)包含两次正常重启和 22 次成功唤醒。监测开始时已有的显示故障中断计数为 404，未再增加，后两次启动均为零。夜间以显示帧和中断进展验证，未逐次目视。22:47 的试验也没有在子设备枚举前强制唤醒，仍未取得有效回包。能确认的是最终组合有效，无法单独认定提前唤醒就是唯一原因。

### 用已验收的组合作为本轮对照

- [离线重算](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/feature-audit/check_codex.py)从五个内核包读取模块，对比了 12 日 19:01 的实机文件清单、实际加载标识、启动服务、D 版和两份对照版。内置系统仍使用 10 日晚装好的显示模块 `2042adce…` 和相同保活程序。D 的 `mdss_probe` 与当晚成功版的 205 条指令字及 27 个直接调用位置和目标均一致。D 另外改了失败处理和带宽投票，整套行为仍需实机验证。[核对输出](../build/regression-20261212/feature-audit/codex-display-check.log) · [实机标识](../build/regression-20261212/feature-audit/identity.log)
- 反重力原包的显示模块 `020d8a4c…` 在 `mdss_probe+0x228` 另有一次提前唤醒。直接换回它会重新引入当时绕开的路径。NAT 和通话临时版采用了 10 日晚的显示初始化逻辑。[模块对照](../build/mm-module-provenance-20261212/HANDOFF.md)
- **复用排查方法。** 先区分卡在启动标志、系统可用但面板无回包、带宽超时后根盘也不动三种现场。沿用当晚的显示顺序，一轮只改变一个条件。现在有 8 份 MM1 记录指向开机识别视频设备，优先隔离该动作。显示保活服务仅在 MDSS 已活动后介入，无法覆盖更早的探测。另有 `48def3a6` 先在 71.648 秒出现显示超时，直到 102.551 秒才记录保活成功。[服务时刻](../build/regression-20261212/display-hold-history.tsv)

## 五项功能逐个核查

12 月 12 日 19:01 通过配对 USB 只读核对 `65ef495a`。运行中内核和两驱动均为内置版本。与 12 月 11 日 11:26 的备份相比，2,830 个选定的文件和链接无差异，包括 1,454 个内核模块目录条目、550 个固件条目和 165 个 udev 条目。范围不含全部用户数据、外设内部状态或上次重启留下的电源状态。[文件范围](../scripts/probes/phb110-boot-inventory.py) · [这次比对](../build/regression-20261212/feature-audit/feature-inventory.log) · [运行状态](../build/regression-20261212/feature-audit/feature-state.log)

| 功能 | 时序与持久性 | 当前判断 |
| --- | --- | --- |
| NAT、Docker | Docker 和 containerd 在 12 月 11 日 08:23 安装，早于备份和五项对话。NAT 在临时内核及隔离网络中通过。内置 #4 没有 `nf_nat` 和 `nf_tables`。首个故障启动中 `docker.socket` 在约第 16 秒已有事件，Docker 和 containerd 在持久日志里的首个服务事件远晚于视频超时。 | 优先隔离开机时的服务依赖和探测顺序。还需区分上次试机退出时的硬件状态。备份已含 Docker，恢复该备份不能检验这一点。 |
| 通话音频和 IMS | 晚间两轮都晚于首次故障。返回内置系统后分别遇到 MM1 和 MM0。两份临时内核与 NAT 版共享相同的 25 项 Netfilter 配置变化。 | 三份试机不能互为独立对照。晚间通话补丁无法解释当天中午第一次故障。 |
| 短信 | 首次故障前用现装 ModemManager 和 mmcli 测试，临时启用的 IMS 服务和承载有清理记录。当前 `81voltd` 停用，程序和服务配置与备份相符。 | 未发现短信候选替换常驻程序的证据。固件内部状态未验证。 |
| QNN、HTP | 中午曾短时启动 CDSP，退出核对离线。晚间执行 HTP 成功发生在第一次卡死之后。当前 CDSP 离线，FastRPC 模块和固件与备份相符。 | 目前无常驻推理负载触发开机故障的证据。 |
| KVM、EL2 | 当前所有 CPU 仍从 EL1 进入，内核报告 HYP 不可用，无 `/dev/kvm`。 | 没有启用硬件虚拟化的现场依据，排查顺序靠后。 |

[原五项协调记录](../build/coordination-20261211/README.md) · [包安装时间](../build/regression-20261212/recent-pkg.log) · [各启动的 systemd 首条事件](../build/regression-20261212/feature-audit/units.tsv) · [短信记录](sms-2026-12-11.md) · [内置与三种临时内核配置](../build/regression-20261212/feature-audit/kernel-delta.tsv)

服务事件取自 PID 1 写入的单调时间，日志在根盘阻塞之后可能缺失或延迟。表中空缺只代表没有采到该事件。

## 本次准备的单项对照

两份镜像分别以已经试过的同一份 D 为基准，互不叠加。都沿用修正过初始化顺序的内核和相同的 UFS 保护，不复用已停用的早期诊断包。D 自身没有通过连续重启验收。21:10 起实测视频探测方案，未在手机上屏蔽容器服务。

| 优先顺序 | 唯一干预 | 已完成的验证 |
| --- | --- | --- |
| 1　[Iris 视频探测](../build/rpmh-boot-pack-20261212/mm-pair-d-iris-artifacts/SHA256SUMS) | 内核源码、配置、命令行、设备树和两驱动与 D 相同。仅在当次启动的内存文件系统中，为两个已确认的 Iris 节点提供 udev 所需的属性，避免为识别设备而打开编解码器。保留后续程序访问设备的路径。 | [四项模拟启动](../build/regression-20261212/mm-pair-d-iris-qemu/summary.txt) 核实内存规则、启动标识、原文件和模块不匹配时的回退。[udev 测试](../build/iris-udev-d-20261212/verification.log) 核对两节点的属性及非目标事件回退。ARM64 udev 259 的测试模式跳过外部程序，另以 ARM64 直接运行助手、原生 udev 执行规则分支。 |
| 2　[Docker 启动依赖](../build/rpmh-boot-pack-20261212/mm-pair-d-nocontainer-artifacts/SHA256SUMS) | 与 D 对比，配置仅多了当次启动屏蔽 `docker.socket`、`docker.service`、`containerd.service` 的三项参数。保留原视频探测。 | [四项模拟启动](../build/regression-20261212/mm-pair-d-nocontainer-qemu/summary.txt) 通过。[ARM64 systemd 生成器](../build/regression-20261212/feature-audit/verify-generator.log) 按 D、对照版、D 的顺序分别产生零项、三项、零项屏蔽。 |

实际验证时，先核对运行内核标识和对照条件是否生效，再从 USB 日志看首次警告、命令槽、根盘进展和实屏唤醒。若跳过识别后仍由其他进程发出 MM1 请求，需要按新调用栈追查。若只剩 MM0 超时，仍须处理显示或共享带宽路径。一次成功无法说明间歇性故障已修复。模拟机可验证启动逻辑，不能验证这台手机的硬件回执。

## 20:46 视频探测修复

内置 #4 启动 `65ef495a` 在复核时已运行 7,296 秒。两节点的 udev 初始化时间为 49.047 和 49.049 秒，Iris 的运行时活动累计 6,121 毫秒，复查时处于挂起。上次故障启动 `c089661a` 的视频请求在第 59.105 秒报超时，内核此前已等待约 10 秒。两个时间窗相近，不能将跨启动比较当作因果证据。[正常启动的节点属性](../build/regression-20261212/mm-pair-d-iris-live/prior.log) · [故障记录](../build/regression-20261212/watch-d-2h/recovery-failure.log)

内核 `drivers/media/platform/qcom/iris/` 下的 `iris_vidc.c` 在 `iris_open()` 中调用 `iris_core_init()`。未初始化时，`iris_core.c` 在加载固件前调用 `iris_vpu_power_on()`，`iris_vpu_common.c` 先执行 `iris_set_icc_bw(core, INT_MAX)`。开机时 udev 为取得设备属性而打开节点也能走到这里。

**改动。** [生成器](../scripts/prepare-salami-iris-boot.py)只为已经核对的两种根切换脚本和同版本 Iris 模块生成新脚本。[启动片段](../scripts/initramfs/salami-iris-stage.sh.in)在内存文件系统放置临时规则。[识别助手](../scripts/initramfs/salami-iris-identify.sh)验证本次启动标识、设备树、平台驱动、模块构建标识和原 udev 文件。仅对两个已知节点的新增事件返回与实机一致的三项属性。普通相机和不匹配的事件沿用原规则。没有停用视频设备，应用真正打开设备时仍会初始化硬件。若该阶段仍能触发超时，需要继续处理驱动或底层带宽应答。

两份镜像均用于临时启动，使用内置可写 Ubuntu。截至 20:46 仅完成离线验证。只读检查和模拟验证不计入实机成功次数。

| 镜像 | 改动和验证 |
| --- | --- |
| [D 加视频探测修复](../build/rpmh-boot-pack-20261212/mm-pair-d-iris-artifacts/SHA256SUMS) | SHA-256 前缀 `db571d29`。保留 D 的保护及 Codex 显示初始化顺序。准备优先验收这一版。[运行身份检查](../build/regression-20261212/mm-pair-d-iris-live/check-id.log)区分普通 D、缺失规则、过期的启动标识。 |
| [内置 #4 仅改视频探测](../build/rpmh-boot-pack-20261212/stock-iris-only-v2-artifacts/SHA256SUMS) | SHA-256 前缀 `2798fd47`。先[逐字节重建原版](../build/rpmh-boot-pack-20261212/stock-iris-only-v2.log)，再仅改变 initramfs 的根切换脚本。保留 #4 内核源码、配置、设备树和原驱动，无 D 的额外存储保护。首轮打包期间生成器有改动，被输入摘要检查拦截，仅保留全新目录的 v2 为候选。[六盘 ARM64 模拟验证](../build/regression-20261212/stock-iris-only-v2-qemu/summary.txt)通过首次和再次切根、规则生效和不匹配回退、错误根标记及错误 GPT 拒绝。 |

第一版的[两种输入回归](../build/regression-20261212/mm-pair-d-iris-live/render-test.log)检查生成内容、语法、错误模块、重复注入和原文件变化。下文记录了后续调整。

## 视频设备实测

**21:10 第一版 D-Iris**　重启前已在电脑接收内核日志。原版 `65ef495a` 运行了 8,713 秒。正常重启到 Bootloader，在解锁的 A 槽临时下发 `db571d29`。新启动 `25e70805` 的内核、命令行、两驱动、临时规则和本次启动标记全部匹配。保留 Docker、containerd 及原有显示保活服务。未刷写或切槽。[启动前后记录](../build/regression-20261212/mm-pair-d-iris-live/observer.log) · [首次读数](../build/regression-20261212/mm-pair-d-iris-live/first.log)

| 开机时间 | 实测 |
| --- | --- |
| 58.702、58.732 秒 | 两个视频节点的初始化时间。名称、能力、索引和按路径建立的链接均与原版一致。 |
| 62.460、63.539 秒 | 先向面板发出亮屏命令，再由用户空间保持 MDSS 活动。 |
| 64.187 秒左右 | 根据文件修改时间及开机时钟反推，两个视频节点的 udev 数据库文件都在这一时段更新，音频和显示设备也有相近记录。这不能单独确定事件类型或打开设备的进程。[数据库时间](../build/regression-20261212/mm-pair-d-iris-live/udev-changes.log) |
| 121.824 秒 | 临时带宽保护释放，掩码 `0x2`。屏幕帧序号前进，根盘直读 64 KiB 成功。[释放时检查](../build/regression-20261212/mm-pair-d-iris-live/release.log) |
| 595.508、598.570 秒 | 熄屏后两次亮屏，机主确认能唤醒、画面和触控正常。第 625 秒帧序号 4591 → 4592，存储读取、四个启动相关分区及六个 LUN 主备 GPT 检查通过。未出现该轮目标超时。[唤醒复核](../build/regression-20261212/mm-pair-d-iris-live/wakeup.log) |

原版和第一版的 Iris 运行时活动累计值分别为 6,121 和 3,571 毫秒。第一版第 74 秒到第 625 秒读数不再增加。[中断和电源记录](../build/regression-20261212/mm-pair-d-iris-live/access-times.log)中有四次 Iris 中断。不能凭时间缩短证明已消除探测访问。第一版的[变更事件测试](../build/iris-udev-d-20261212/verification.log)明确执行了原 `v4l_id`。即使跳过首次探测，二次探测仍有机会触发同一带宽请求。

### 第二版 D-Iris2

保留 D 的内核源码、模块、设备树和命令行，仅将上述匹配扩展至 `add`、`change`。助手校验成功才写入 `SALAMI_IRIS_IDENTIFIED` 并跳过原探测。此项只记录最后一次成功匹配的事件。应用仍可直接打开设备。设备不匹配、标记过期或文件变化均保留发行版行为。[镜像清单](../build/rpmh-boot-pack-20261212/mm-pair-d-iris2-artifacts/SHA256SUMS) · [规则执行与回退](../build/iris-udev-d2-20261212/verification.log) · [六盘模拟启动](../build/regression-20261212/mm-pair-d-iris2-qemu/summary.txt)

21:22 经机主确认，在 A 槽临时启动 `2313d6d9`，启动标识 `fa8c344b`。两个节点分别在第 54.931 和 54.931 秒初始化，都读到 `SALAMI_IRIS_IDENTIFIED=change`，确认两者在变更事件中绕开了原探测。第 55.374 秒发出亮屏命令，第 121.824 秒最低带宽保护释放，第 253.668 秒重新亮屏。机主确认画面和触控正常。第 308 秒帧序号 4513 → 4514，图形、容器、读盘和分区检查通过。视频硬件仍累计活动 3,785 毫秒，Iris 中断计数为 2。[第二次启动](../build/regression-20261212/mm-pair-d-iris2-live/observer.log) · [实际事件和中断](../build/regression-20261212/mm-pair-d-iris2-live/action.log) · [唤醒复核](../build/regression-20261212/mm-pair-d-iris2-live/wakeup.log)

### 第三版 D-Iris3

登录界面的 WirePlumber 在启动后加载了 V4L2 插件。[实机读取](../build/regression-20261212/mm-pair-d-iris2-live/second-activation.log)仅证明插件存在。用来自参考根目录的 ARM64 WirePlumber 和 PipeWire 在隔离环境中运行原版和改动版，V4L2 插件 SHA-256 与[实机](../build/regression-20261212/mm-pair-d-iris2-live/spa.log)一致。给每个模拟节点提供与真实设备相同格式的 udev 数据，在接触视频硬件之前观察打开文件的调用。两个对照设备分别与编解码器同名和同路径。[模拟设备访问记录](../build/iris-udev-d2-20261212/spa-verify.log)

| 模拟节点 | 未加规则 | 加入规则 |
| --- | --- | --- |
| 14 和 28，Iris 解码器、编码器 | 均调用 `openat` | 均跳过 |
| 29，同路径、名称不同 | 调用 `openat` | 调用 `openat` |
| 30，同名、路径不同 | 调用 `openat` | 调用 `openat` |

第三版以第二版为基准，增加[摄像头枚举过滤](../scripts/initramfs/salami-iris-wireplumber.conf)。只给 WirePlumber 用户服务增加临时配置搜索目录，保留本机原先的默认目录 `/etc/xdg`。原视频节点、访问权限和应用直接访问路径都保留。实机受控变量为这项配置。启用方式为在生成器或测试命令中另加 `--filter-cameras`。校验 udev 和五个 WirePlumber 相关文件后，在 `/run` 发布服务配置。该试验未验证真实视频编解码或相机采集。[生成器回归](../build/iris-udev-d2-20261212/filter-tests.log) · [第三版镜像](../build/rpmh-boot-pack-20261212/mm-pair-d-iris3-artifacts/SHA256SUMS) · [模拟启动](../build/regression-20261212/mm-pair-d-iris3-qemu/summary.txt)

**21:33 第三版实机结果**　应机主确认，在解锁的 A 槽用 Fastboot 临时启动 `b0fd120b`，启动标识 `0a251d60`。两个节点都保留 `change` 标记。用户服务确实取得了新配置，第 67.846 秒和 67.847 秒登录界面的 WirePlumber 各记录了一次跳过平台设备。第 121.823 秒释放临时带宽。第 159 至 162 秒间收到三次面板亮屏命令，机主确认唤醒、画面、触控正常。第 189 秒帧序号 4514 → 4515，直接读盘 64 KiB、系统服务、四个启动相关分区和六个 LUN 的主备 GPT 校验通过。[启动记录](../build/regression-20261212/mm-pair-d-iris3-live/observer.log) · [实际进程与事件](../build/regression-20261212/mm-pair-d-iris3-live/camera.log) · [实屏唤醒后复核](../build/regression-20261212/mm-pair-d-iris3-live/wakeup.log)

| 实机启动 | Iris 活动累计毫秒 | Iris 中断 | 结论 |
| --- | ---: | ---: | --- |
| 内置 #4，`65ef495a` | 6,121 | 未取数 | 正常启动样本 |
| D-Iris，`25e70805` | 3,571 | 4 | 只处理新增事件，仍会重新探测 |
| D-Iris2，`fa8c344b` | 3,785 | 2 | 确认两个节点均触发变更，且新规则生效 |
| D-Iris3，`0a251d60` | 1,910 | 2 | 确认摄像头枚举过滤生效，仍有视频硬件活动 |

各版只有一次实机样本，累计活动时间包含驱动等待自动挂起的时间。不能据此计算假死概率或耗电改善。没有在真机主动打开视频设备或强制重放 udev 事件。三次可见登录页和唤醒成功，无法排除更早的标志页停滞或独立的显示 MM0 超时。

### 首次带宽申请来自登录账户的插件扫描

21:41 临时启动诊断版 `bb9cee53`，启动标识 `43a3ae3e`。与第三版相比只增加[带宽调用记录](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/iris-vote-trace.patch)。在开机前 120 秒最多记录 12 个来自 `aa00000.video-codec` 的非零请求，只为第一次输出调用栈。未改变实际申请值。第 66.194 秒，UID 100、PID 2775 的 `gst-plugin-scan` 通过 `v4l2_open → iris_open → iris_core_init → iris_vpu_power_on → iris_set_icc_bw` 进入同一带宽路径。两次请求的平均带宽参数分别是 1,000 和 15,000,000。该次有两次中断，累计活动 1,942 毫秒。此处记录的是成功启动中的申请，不能将历史 8 次 `v4l_id` 超时归给 GStreamer。[直接调用栈](../build/regression-20261212/mm-pair-d-iris-trace-live/gst-open.log) · [进程所属服务](../build/regression-20261212/mm-pair-d-iris-trace-live/gst-scope.log) · [模拟核验](../build/regression-20261212/mm-pair-d-iris-trace-qemu-v2/summary.txt)

电脑上的参考根中两个插件与手机摘要不同。使用从手机只读取得的 ARM64 插件、核心库和扫描器，在隔离的模拟设备上重新测试。只保留 `libgstvideo4linux2.so` 时仍尝试打开两节点，只保留 `libgstv4l2codecs.so` 时没有观察到打开。两组都保留基础和音频组件。[插件对照](../build/iris-udev-d2-20261212/gst/results.log)

### 第四版与登录后检查

21:49 临时启动 `a1544edc`，启动标识 `ee260f52`。保留诊断内核源码和启动参数，仅增加[登录账户的 GStreamer 插件目录](../scripts/initramfs/salami-iris-greeter.sh.in)。登录账户仍可使用 260 个插件中的 259 个，单独的注册表放在它自己的运行目录。普通用户继续使用完整插件目录。WirePlumber 的过滤仍作用于用户会话中那两个编码和解码节点，避免将它们当作相机。未禁用摄像头子系统或移除视频驱动。[模拟启动](../build/regression-20261212/mm-pair-d-iris4-qemu/summary.txt) · [登录账户隔离](../build/regression-20261212/mm-pair-d-iris4-live/first-isolation.log)

| 时间 | 实测 |
| --- | --- |
| 第 55.597 秒 | 面板亮屏。两个 udev 节点均有 `change` 标记。 |
| 第 64 至 124 秒 | 视频运行时活动 0 毫秒，中断 0 次。前 120 秒无 Iris 非零带宽请求记录。第 121.825 秒最低带宽释放，帧序号 4145 → 4146，直接读盘成功。[释放时复核](../build/regression-20261212/mm-pair-d-iris4-live/release.log) |
| 第 155 秒 | 早期 `salami-prepare-gpu` 达到 20 秒时限。Adreno、SMMU 与渲染节点已就绪，Phoc 已打开渲染节点。检查后单独重跑准备服务，54 毫秒完成。未重新导入固件，登录服务 PID 不变，失败服务为零。未调整永久超时时间。[原始超时](../build/regression-20261212/mm-pair-d-iris4-live/gpu.log) · [复查](../build/regression-20261212/mm-pair-d-iris4-live/gpu-recheck.log) |
| 第 163 至 198 秒 | 机主确认能唤醒、画面和触控正常。第 172.235 秒普通 Wayland 会话启动。此后观察到 1,653 毫秒活动和一次 Iris 中断，芯片随后挂起。诊断窗口已结束，无法确认此时的请求者。图形、容器、根盘和分区检查通过。[会话变化](../build/regression-20261212/mm-pair-d-iris4-live/session-change.log) · [桌面复查](../build/regression-20261212/mm-pair-d-iris4-live/post-login.log) |

## 内置配置和回退

21:58 根据机主本次明确授权安装可撤销的用户空间配置。安装当时未重启、重载服务、清除用户缓存、刷写分区或切换槽位。内置仍是 #4，未安装 D 的存储保护、带宽下限、跟踪代码或试验内核。机主随后确认重启复测，见下文。

新增 `salami-iris-boot.service` 由 `sysinit.target` 弱依赖，在 udev 启动和设备枚举前执行。它校验原版内核标识、板型、原版 Iris 模块、识别工具和相关文件。通过后只在 `/run` 生成当次规则和服务环境。文件不匹配或已有同名自定义规则时跳过。静态环境文件入口分别限于 WirePlumber 和 `user@100.service`，环境文件缺失时允许原服务继续启动。该配置可能让登录界面无法使用 GStreamer 的 V4L2 摄像头插件。未实测登录前摄像或真实视频编解码。

新增文件的[初版安装清单](../build/regression-20261212/iris-installed/package-v2/SHA256SUMS)位于手机 `/usr/local/lib/salami-iris-boot/SHA256SUMS`，原摘要为 `34d73c0316260c7ca7d94b273e7351edd9fbf3947780af3aab7a0a750ce09d61`。另有启用链接 `/etc/systemd/system/sysinit.target.wants/salami-iris-boot.service`。主机端生成程序（`scripts/prepare-salami-iris-service.py`）、启动脚本模板（`scripts/salami-iris-installed.sh.in`）与检查及撤回工具（`scripts/manage-salami-iris-service.py`）相互配套。

实机二次回读通过。启动相关四个分区及六个 LUN 的主备 GPT 与安装前相同，根盘 64 KiB 直读通过，登录服务 PID 和启动标识未变。另在隔离 ARM64 根上验证了从原版镜像抽出的内核标识、同名规则、驱动变化、其他试验内核和重复执行的分支。[隔离验证](../build/regression-20261212/iris-installed/verify.log) · [实机安装](../build/regression-20261212/iris-installed/phone-install.log) · [独立回读](../build/regression-20261212/iris-installed/phone-readback.log) · [规则和服务验证](../build/regression-20261212/mm-pair-d-iris4-live/installed-equivalence.log)

**后续验收**　正常重启后先确认实际内核和启动标识。检查 `journalctl -b -u salami-iris-boot.service` 是否记录 ready，两个节点是否有 `SALAMI_IRIS_IDENTIFIED`，登录页的 `runtime_active_time` 与中断次数是否为零。使用只读查询，不主动打开视频节点。分别核对亮屏、触控、登录后视频使用、存储、MM0 和 MM1。连续启动需用相同配置独立统计。两小时监测此前已暂停。

**回退**　需要撤回且已取得内置操作授权时，将项目中对应版本的 `scripts/manage-salami-iris-service.py` 送入手机 Python 3 运行。在手机上以管理员身份先运行 `python3 manage-salami-iris-service.py check` 核验，再运行 `python3 manage-salami-iris-service.py rollback`。工具先核对机型、文件摘要、所有者、权限及链接，遇到改动会拒绝删除。只移除清单项、清单、启用链接及本次创建的空目录，不改发行版规则和原始插件。不会自动重启，当前内存配置在下次正常重启时清除。

## 22:04 首次内置重启复测

机主在场确认开始测试。从第四版临时内核 `ee260f52` 正常退出空闲锁屏会话，停止图形登录及基带管理服务，完成文件系统同步，确认重启参数为空，22:04:29 正常重启。未下发临时镜像或写入启动分区。USB 内核日志在重启前已接通。22:05:31 收到新启动标识 `270c3089`，内核告警显示 #4。[操作时序](../build/regression-20261212/iris-installed/cycle-01/observer.log) · [日志接收](../build/regression-20261212/iris-installed/cycle-01/relay-stdout.log)

**内置重启验收失败。** 第 64.224 秒的首条超时由 PID 92 经 `mdss_runtime_resume → icc_set_bw → qcom_icc_bcm_voter_commit → rpmh_write_batch` 发出。第 65.247 秒，命令槽 0 第 3 项显示带宽 MM0 地址 `0x50030` 要求回执，状态仍为 `0x101`。第 65.23 秒 UFS 时钟线程已在等待，到第 70.26 秒根盘 `jbd2/sda14-8`、系统日志和 SSH 都有阻塞。超过第 340 秒仍未恢复。未收到面板亮屏记录。两个 `v4l_id` 也在等待，不能据先前的临时启动结果推定本次视频配置已生效。此轮未通过 SSH 验证运行时配置。[关键栈和命令槽](../build/regression-20261212/iris-installed/cycle-01/failed-boot-summary.txt) · [原始接收记录](../build/regression-20261212/iris-installed/cycle-01/relay-collect.log)

停止连续重启。即便没有视频 MM1 首发超时，显示 MM0 仍能单独触发根盘阻塞。不能把临时内核中的 UFS 保护或 MM0 最低带宽效果计入内置用户空间配置。

机主看到静止的一加标志。第 366 秒仍有 UFS、根盘和 SSH 等待，无法正常发出重启命令。按键恢复到内置 #4 `7a3d8c24`，第 3.506 秒 ext4 完成日志恢复，59.872 和 156.309 秒两次亮屏。机主确认唤醒、触控正常。直接读盘、刷新帧号及启动分区和分区表校验通过。[恢复日志](../build/regression-20261212/iris-installed/cycle-01/recovery-health.log)

按启动标识分开重算，失败轮记录到 30 条 AMC 错误，恢复轮为 0。首条告警的 `mdss_runtime_resume+0x50/0x2dc` 和 12 月 10 日反重力第三轮相同。首份命令槽快照中，需要回执但未收到的只有 MM0。加到前述 13 次后，有快照的故障样本中 MM0 共 6 次，MM1 共 8 次。无法由此确定哪个功能引入了故障。[逐项复核](../build/regression-20261212/iris-installed/cycle-01/compare-boot.log)

### 内置服务超时与修订

恢复后读取持久日志，失败轮与恢复轮的 `salami-iris-boot` 都触发了 5 秒超时。两轮都不能计为视频探测修复已生效。恢复轮观测到两个节点都缺少识别标记。服务超时在两次启动中都出现，单靠这个现象解释不了为什么其中一次卡住。[两轮启动日志](../build/regression-20261212/iris-installed/cycle-01/recovery-7a3d8c24.txt)

22:18 更新[内置清单](../build/regression-20261212/iris-installed/package-v3/SHA256SUMS)，SHA-256 为 `3ce37a362c07898ec50892b4ba9714434ffd220997a10e671a09cd50da908a04`。只替换准备脚本、服务文件和清单。合并输入摘要校验，先发布 udev 规则再生成插件链接。超时上限改为 20 秒。两份清单均支持核验和撤回。先在 ARM64 参考根和手机隔离的内存目录复核，模拟服务验证失败能还原旧文件。[模拟测试](../build/regression-20261212/iris-installed/verify-v3.log) · [隔离和回退](../build/regression-20261212/iris-installed/cycle-01/corrected-test.log) · [实机更新](../build/regression-20261212/iris-installed/cycle-01/corrected-update.log)

22:19 重新读取 systemd 单元定义，只启动此前失败的准备服务。运行约 112 毫秒，失败服务降为 0，登录服务 PID 不变。两个只读助手输出、259 个插件链接、规则和服务环境文件核对通过。没有重放设备事件，没有重启登录或用户服务。此时的时间和视频活动计数不能用来验收开机效果。[运行记录](../build/regression-20261212/iris-installed/cycle-01/live-start.log) · [复查](../build/regression-20261212/iris-installed/cycle-01/corrected-verify.log)

### 22:22 修订后单次正常重启

机主确认在场后，22:22:53 从内置 #4 `7a3d8c24` 正常重启一次，回到同一内置 #4 `4f0a650e`。没有临时内核、带宽下限或驱动覆盖。USB 日志成功接续，首次 SSH 连接在登录前断开，稍后成功。按手机开机后的单调时间复核。[操作记录](../build/regression-20261212/iris-installed/revised/cycle-01/observer.log) · [启动日志](../build/regression-20261212/iris-installed/revised/cycle-01/relay-collect.log#L123)

| 时间 | 验收结果 |
| --- | --- |
| 第 6.239 至 10.545 秒 | 准备服务用时 4.306 秒。第 9.665 秒发布规则，早于设备枚举服务开始的 10.677 秒和 udev 守护进程启动的 10.821 秒。 |
| 第 48 至 68 秒 | 两节点都有 `SALAMI_IRIS_IDENTIFIED=change`，WirePlumber 跳过两个视频编解码节点。登录环境取得 259 个插件，普通账户没有继承登录专用路径。GPU 准备成功，50.953 秒首次亮屏。[开机核对](../build/regression-20261212/iris-installed/revised/cycle-01/early.log) |
| 第 75 至 90 秒 | 图形目标和 Docker 已就绪，系统状态为 running，失败服务为 0。[服务和显示保活](../build/regression-20261212/iris-installed/revised/cycle-01/post-start.log) |
| 第 124 至 135 秒 | 机主确认熄屏再唤醒后画面、滑动触控正常。第 124.427 秒再次亮屏，1440×3216、120 Hz，帧序号 4412 → 4413。视频硬件累计活动 0 毫秒，中断 0 次，直接读盘通过。[实屏复核](../build/regression-20261212/iris-installed/revised/cycle-01/checkpoint.log) |
| 第 182 秒 | SSH、ModemManager、Docker、图形目标正常，无失败服务、RPMh 超时或根盘阻塞。视频硬件仍为 0 毫秒、0 次中断。直接读盘、四个启动相关分区、原版显示及视频驱动、六个 LUN 主备 GPT 摘要全部通过。[最终采样](../build/regression-20261212/iris-installed/revised/cycle-01/post180.log) |

**结论**　修订后的内置配置通过一次正常重启及登录页唤醒。此前失败轮使用旧配置，按键恢复也不能计为正常重启通过。本次未对 MM0 的硬件回执路径做永久修改。仍需相同版本多次复测才能评估间歇性假死，尚未完成两小时连续稳定性验证。

### 22:28 五轮监控重启在第一轮停止

机主确认做五次有监控的正常重启，每次先验收再进行下一次。前一节的 `4f0a650e` 是测试起点，不计入五次。PHB110，COS15 831，内置 #4，清单 `3ce37a36`。重启前为登录界面，无通话，电量 100%，视频硬件活动为 0，四个启动相关分区、六组主备 GPT 和两个驱动摘要核对通过。22:28:51 确认 USB 日志已接通，22:28:52 完成同步并正常重启。没有临时镜像、刷写或切槽。[操作时序](../build/regression-20261212/iris-installed/five-v3/cycle-01/observer.log) · [重启前基线](../build/regression-20261212/iris-installed/five-v3/cycle-01/before.txt)

**第 1 次失败，停止余下 4 次。** 新启动标识 `19ca434b`。没有收到亮屏命令。第 65.504 秒首个 RPMh 告警仍是 `mdss_runtime_resume+0x50/0x2dc`。第 66.528 秒 MM0 的命令 `0x50030` 要求返回确认，状态停在 `0x101`。第 67.53 秒的阻塞栈显示，显示控制器在延迟探测时恢复供电，UFS 时钟线程等待 `icc_set_bw`，根盘日志线程等待 `ufshcd_hold`。第 93 秒看到 SSH 阻塞。第 97.793 秒才出现基带看门狗告警。电脑无法通过 SSH 进行正常恢复。[关键记录](../build/regression-20261212/iris-installed/five-v3/cycle-01/failed-boot-summary.txt) · [显示栈](../build/regression-20261212/iris-installed/five-v3/cycle-01/relay-collect.log#L282) · [根盘栈](../build/regression-20261212/iris-installed/five-v3/cycle-01/relay-collect.log#L306) · [UFS 时钟栈](../build/regression-20261212/iris-installed/five-v3/cycle-01/relay-collect.log#L344)

与 22:04 的失败轮对照，两次都先出现同一显示 MM0 告警。本次阻塞任务中没有看到 `v4l_id`，也没有捕获 MM1 未完成的命令。较早的 IPA GSI 通道 14 超时在成功恢复的 `7a3d8c24` 中也有，22:04 失败轮则未记录。它不能单独区分这四次开机。[按启动标识比较](../build/regression-20261212/iris-installed/five-v3/cycle-01/comparison.tsv)

**恢复后的复核。** 机主确认故障轮停在一加标志。USB 转发累计收到 19 条 AMC 错误，至第 248.63 秒，根盘日志、UFS 时钟与 SSH 仍在等待。按键恢复到内置 #4 `fe861e1d` 后，重新读取失败轮的持久日志。视频规则于第 9.514 秒发布，准备服务于 10.031 秒完成，设备枚举于 10.120 秒开始。服务按时完成，前一轮的 5 秒超时没有重现。失败轮最后一条持久内核日志只到 37.930 秒，后续显示故障依据 USB 记录。故障轮无法读取 Iris 最终活动时间，不能用另一次启动的零活动代替。[服务时间线](../build/regression-20261212/iris-installed/five-v3/cycle-01/timing.log)

恢复轮第 3.142 秒完成 ext4 日志恢复，51.686 秒亮屏，76.594 秒进入图形目标。机主确认唤醒、画面和触控正常。第 131 秒帧序号 4355 → 4356，视频活动仍为零，直接读取 64 KiB、四个启动相关分区及六组主备 GPT 校验通过。第 182 秒系统和存储复核正常，失败服务为零，恢复轮 USB 记录无 RPMh 超时及阻塞线程。已停止采集。恢复单独记录，不计入测试通过次数。[恢复检查](../build/regression-20261212/iris-installed/five-v3/cycle-01/recovered-fe861e1d.log)

**下一步。** 内置配置只覆盖开机视频探测。优先验证显示 MM0 的启动带宽保持与 UFS 保护，避免继续重复同样的内置重启。可对照 [D-Iris4 的一次释放记录](../build/regression-20261212/mm-pair-d-iris4-live/release.log#L59)。该镜像也含其他驱动变更，一次成功无法单独证明带宽保护有效。未将试验内核或驱动写入手机。

### 复现入口

在 Linux 上用 `python3 scripts/probes/test-salami-iris-boot.py <参考根目录> <qcom-iris.ko> <原根切换脚本>` 核对第二版输出。用 `python3 scripts/prepare-salami-iris-boot.py` 加相同三个参数和新的输出文件名生成脚本。另在原版 #4 的 [userdata 构建入口](../scripts/build-userdata-boot.sh)增加可选环境变量 `SALAMI_IRIS_UDEV_ROOT`，指向含已核验发行版规则和工具的 Ubuntu 参考根目录。构建脚本从已校验的内核包取模块，默认不加入规则。此入口只构建 #4 单项对照，不含 D 的额外保护。[两套输入和默认构建检查](../build/iris-udev-d2-20261212/builder-test.log)
