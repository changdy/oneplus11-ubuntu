# 一加 11 Ubuntu 黑屏与假死排查交接

以下是 12 月 8 日的现场交接。12 月 11 日的内置系统、最新复验和重刷步骤见[当前恢复基线](reflash-2026-12-11.md)。

2026-12-08，现场时间为北京时间。目标是让国行一加 11 的 Ubuntu 稳定进入桌面，熄屏后仍能通过电源键唤醒和触控操作。**目前仍会黑屏，修复尚未通过实机验收。**

**最后确认的设备状态**　22:31:40，配对的 USB SSH 读到日常内核、内置 ext4 根盘和开机 181.09 秒，倒推本次开机约为 22:28:39。手机已自行从 22:25 的临时试验回到 A 槽。此时显示控制器为 `resuming`，内屏输出 `disabled`，背光电源 `bl_power=4`。机主报告疑似再次卡住。后续实机工作从这个状态接手。[最后一次独立读数](../build/freeze-20261208/onsite-stock-after-2225.txt)

## 接手时先看这三件事

1. **日常 Ubuntu 已复现熄屏后唤醒卡住。** 机主短按电源并滑动，手机收到了按键和触控中断，显示控制器 MDSS 从挂起进入 `resuming`，至少约 80 秒后仍在这一步。Phoc 在显示带宽申请中等高通电源控制器 RPMh，显示路径占着全局互连带宽锁，UFS 和 GPU 的请求随后也被堵住，ext4 写回等块设备队列。那次还能用 USB SSH 抓到调用栈，之后正常重启也超时。[按键前后状态](../build/freeze-20261208/stock-key-after-1937.txt) · [同一次开机的线程栈](../build/freeze-20261208/stockrescue-driver-193837.log) · [正常重启超时](../build/freeze-20261208/orderly-driver-193950.log)
2. **基带关闭时同样能触发这条阻塞。** 两轮保留相同的内核、DTB 和模块，基带分别实测为运行、离线。两次都是显示先等像素内存通道 `mdp0-mem`，随后等寄存器通道 `cpu-cfg`。RPMh 命令槽中 `MM0`（地址 `0x50030`）要求应答，快照中仍未完成，同时应用处理器侧未见待处理的完成中断。MM0 未完成的底层原因、启用基带是否提高复现率仍待查。[两轮请求顺序](../build/freeze-mdss-20261208/wake-command-timeline.txt) · [开启基带的快照](../build/freeze-20261208/bounded-kmsg.txt) · [关闭基带的快照](../build/freeze-20261208/off-080607-kmsg.txt)
3. **临时镜像还出现了显示控制器在送帧、内屏却保留启动标志的现象。** 20:11 的试验中，机主一直看到一加 Fastboot 标志，随后变黑，同一轮 Linux 已运行 Phrog 并切换帧缓冲。22:07 的另一轮首次证明控制器连续报告帧传输完成，但面板状态读取返回 `ENODATA`。这两次观测来自不同的开机。内屏实际收到的画面、面板型号、日常唤醒阻塞与首次出图异常之间的因果关系均待验证。[20:11 实机观察](validation.md#12-月-8-日首次点亮时的带宽错误处理) · [22:07 中断与面板回读](../build/freeze-20261208/driver-readback-panel-220158-kmsg.txt)

## 设备与可恢复基线

| 项目 | 现场配置 |
| --- | --- |
| 手机和底包 | 国行 `PHB110`，OnePlus 11 / Salami，项目号 `22811`，ColorOS 15 `PHB110_15.0.0.831(CN01)`。本轮从手机重验 40 个基带和 IPA 固件文件。 |
| 日常系统 | A 槽，Ubuntu 26.04.1 ARM64，内核 `7.3.5-salami-phosh-adsp`，安装编号 `phb110-ubuntu-userdata-20261205T050700Z`，根为 `/dev/sda14` 上的 ext4。登录界面为 Phrog，桌面为 Phosh/Phoc。 |
| 临时镜像 | Bootloader Fastboot 回读 `product=kalama`、`unlocked=yes`、`current-slot=a`、A 槽成功且可启动。本次通过 `fastboot boot` 加载 WQHD 镜像，构建 `rpmh-ram-20261208T125011Z`，SHA-256 为 `d5c6fcc2bb1273486e313f0dab0609b3d25ae3ccedbde4106db9e2e330dac0ce`。22:07 已核对 RAM overlay、六个只读 UFS 逻辑盘。 |
| 回退 | 临时系统用 systemd 在开机约三分钟安排正常重启。该镜像还在 initramfs 装入内核复位模块，以内核开机时间计，八分钟请求紧急重启。八分钟路径已在故障注入 QEMU 验证。日常 A 槽保持原安装。内置刷写、换槽、重做 `userdata` 或更换底包需要机主另行明确授权。 |

[实机固件核对](../build/freeze-20261208/driver-readback-panel-220158-preflight.txt) · [Fastboot 核对和镜像启动](../build/freeze-20261208/driver-readback-panel-220158-fastboot.txt) · [内核复位实现](../scripts/initramfs/salami-trial-reset.c) · [回退验证](../build/panel-id-20261208/verify-all.log) · [项目实机操作约定](../AGENTS.md)

## 12 月 8 日晚的现场时间线

| 时间 | 现场、电脑和手机各自观察到的情况 |
| --- | --- |
| 21:58 至 22:02 | 日常系统黑屏，短按无反应。电脑通过 USB 链路本地 IPv6 两次收到约 1 毫秒的回应，TCP 22 握手成功，SSH 版本行等了 10 秒仍未到，另一次 SSH 等了 15 秒超时。当时到 `192.168.77.2` 的 IPv4 路由走电脑另一张网卡。机主强制重启后，22:02:22 用配对 SSH 读到日常内核、内置根盘和开机 53.92 秒。[USB 直连记录](../build/freeze-20261208/onsite-usb6-215851.txt) · [恢复后读数](../build/freeze-20261208/onsite-stock-after-2200.txt) |
| 22:07:04 临时启动 | 开机 58.51 至 82.52 秒，DPU 帧启动从 340 增至 1791，帧传输完成从 339 增至 1790，TE 也增加 1451，欠载计数始终为零。第 60.00 秒在已启用、`DPMS On` 的唯一 DSI 输出上读 `0x0a`，约 2 毫秒后得到 `ENODATA`。没有读到一个有效的状态字节，型号读取遂跳过。早期合成器截图是黑底转圈。机主错过这轮开机过程。第 112.85 秒仍为 `On`，第 120.16 秒已为 `Off`。[时间线](../build/freeze-20261208/driver-readback-panel-220158-kmsg.txt) · [显示状态](../build/freeze-20261208/trial-driver-220800.log) · [截图](../build/freeze-20261208/gui-220801-greeter.png) |
| 22:10 至 22:11 | 上一轮第 180.93 秒正常回退服务执行完毕，第 185.40 秒基带已停机。22:11:06 主机通过变化的开机标识、日常内核和 `/dev/sda14 ext4` 确认已自行回到 A 槽。[回到日常系统](../build/freeze-20261208/driver-readback-panel-220158-return.txt) |
| 22:16 至 22:23 | 日常 Ubuntu 接受了正常重启进 Bootloader 的请求，五分钟后仍未枚举 Fastboot。这段时间没有加载候选镜像。手机仍能回应 USB IPv6，SSH 端口拒绝连接，机主看到黑屏并手动强制重启。22:23:03 读到日常系统开机 54.78 秒。随后以管理员权限查看上一轮 journal，所查的关机、RPMh 及阻塞模式均未匹配，`/sys/fs/pstore` 中有 0 个常规文件。[主机记录](../build/freeze-20261208/onsite-shutdown-221610.txt) · [重启确认](../build/freeze-20261208/onsite-stock-after-2221.txt) · [journal 与 pstore](../build/freeze-20261208/prepare-driver-222344.log) |
| 22:25:28 起 | Fastboot 再次接受同一 SHA-256 的镜像。这次机主亲眼看到 Fastboot 标志后黑屏，稍后重新亮起，看到的应是一加标志。机主随后报告疑似进入系统又卡住。22:28:35 Windows 记录 Linux USB 设备从总线消失，距临时启动约 187 秒，符合三分钟回退的时序。详见下方对这轮复位的核对。[临时启动](../build/freeze-20261208/driver-readback-panel-222317-fastboot.txt) · [USB 事件](../build/freeze-20261208/onsite-wqhd-2225-pnp.txt) · [配对 SSH 观察](../build/freeze-20261208/driver-readback-panel-222317-return.txt) |

**如何判定最后一次自行重启。** 本轮在机主观察到标志重新亮起前，电脑仅运行了临时启动和只读采集。USB 移除时间 22:28:35，与日常系统运行时间倒推出的 22:28:39 相距约四秒。两项证据确认发生了新一次开机，时序与三分钟正常回退相符。该轮的临时用户空间未通过配对 SSH 返回构建标识，主机未取得回退服务日志、DSI 原始接收值或截图，无法点名实际发起复位的内核或服务。22:31 的 `resuming` 对应最新一次黑屏，当时没有取得新的阻塞栈。此前 19 时的调用栈提供可对照的故障路径。[USB 事件](../build/freeze-20261208/onsite-wqhd-2225-pnp.txt) · [回到内置根盘的读数](../build/freeze-20261208/onsite-stock-after-2225.txt) · [当轮 USB 端口取样](../build/freeze-20261208/onsite-wqhd-2225-usb.txt)

强制重启后能进入系统、稍后又黑屏，这两件事在同一台手机上都已观察到。一次新开机初期曾读到 MDSS 为 `active`、内屏输出为 `enabled`。当显示稍后熄屏又需要恢复，日常系统可以再次进入前述等待路径。因此验收要覆盖首次可操作的画面和随后的唤醒。[强制重启后的开启状态](../build/freeze-20261208/onsite-stock-after-2221.txt) · [日常唤醒复现](validation.md#12-月-8-日日常系统短按电源键后的黑屏)

## 刷机包和面板配置对照

- REA 在已验签 COS15 831 原厂 DTBO 中找到了三星 `AMB670YF07`、`AMB670YF08` 两种主面板。原厂用低功耗 DSI 读取 DCS `0x0a` 的一个字节，预期 `0x9f` 或 `0x9d`。Linux 固定绑定 YF07。QEMU 核对其 WQHD120 初始化的 78 条命令与原厂 YF07 一致，原厂 YF08 表有 95 条。早于蜂窝适配的四份内核和最新候选使用相同的面板初始化数据。参考项目有一个 YF07 真机型号样本 `a7 07 01`，本机尚未读出型号。[原厂 REA 属性](../build/panel-readback-20261208/rea-panel-properties.json) · [命令逐项比较](../build/panel-readback-20261208/command-comparison.txt) · [历史成品比对](../build/panel-id-20261208/historical-tables.txt)
- 原厂 UEFI 的开机画面为 1080×2412，当前 Linux 为 1440×3216，两者的 DSC 分片和屏幕窗口也不同。YF07 FHD 对照包 `rpmh-ram-20261208T133839Z` 已通过 QEMU，与本机面板型号的匹配仍待实测。把初始化表可比、控制器完成一帧、物理内屏显示登录页作为三个独立检查点。[启动显示参数](../build/panel-id-20261208/handover.txt) · [FHD 对照镜像](validation.md#12-月-8-日原厂-fhd-显示模式对照镜像)
- qingzhou 与内置 Ubuntu 的设备树相同。Ynkcc 参考包使用 FHD 和 Btrfs `@` 子卷，而本机使用 ext4。degdag 的 A15 固件包与本机 831 有 23/30 个同名 MPSS 文件不同。整体替换其中一个包会同时改变多个条件。另有一次关机抓到了 IPA 清表等待，需用那次关机的日志单独分析。[项目内刷机包逐项比较](validation.md#12-月-8-日项目内一加-11-刷机包对照) · [关机时的基带退出](validation.md#12-月-7-日关机期间持续读取内核日志)

## 已试改动及结果

| 改动 | 已取得的结果和待验收项 |
| --- | --- |
| RPMh 取槽限时、命令生命周期和完成中断处理 | 已有单项回归，实机仍抓到 MM0 等待。下一份同条件样本要能对上请求内容、槽状态和最终应答。[RPMh 试验记录](validation.md#12-月-7-日-rpmh-槽等待与迟到完成) |
| MM0 保留最低带宽投票 | 该候选的实机轮未完成可用桌面及唤醒验证，目前无法评价对黑屏的改善程度。[MM0 最低投票试验](validation.md#12-月-8-日-mm0-最低投票试验) |
| MDSS 熄屏时保持活动、传播带宽错误、首次上电失败时退出 | QEMU 分别验证了避免再次申请带宽、上电失败清理和重试。实机能运行登录会话、送出图帧，内屏仍有停留一加标志的样本。[带宽错误处理](validation.md#12-月-8-日首次点亮时的带宽错误处理) · [显示和存储模拟对照](../build/mdss-icc-wait-20261208/comparison.txt) |
| 面板 DCS 回读、帧完成计数、FHD 对照 | WQHD 的帧完成中断与 `ENODATA` 已有真机数据。开启短时 DSI 调试的第二轮未成功建立临时采集通道。FHD 只有模拟结果。[WQHD 日志](../build/freeze-20261208/driver-readback-panel-220158-kmsg.txt) · [FHD 模拟](../build/panel-fhd-20261208/compare-qemu.txt) |

## 建议下一位从这里接手

1. **先解决诊断依赖 SSH 太晚的问题。** 现有面板采集器等配对 SSH 进入临时用户空间后才运行。建议让只读 RAM 镜像在 USB 就绪时自行启动采集，优先保留首次 MDSS 上电、Iris7 旁路和面板复位、DCS `0x0a` 收包、DPU 四类中断以及回退服务的时间点。用同一块屏、同一码流分别采一次出图成功和失败的样本。已有 DSI 主机调试能区分接收寄存器的原始值、ACK 错误包和无效响应头。`ENODATA` 本身无法作这一区分。[现场采集器](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/panel-readback-20261208/field-read.sh) · [内核日志转发筛选](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/freeze-20261208/stream.py) · [DPU 中断采集器](../scripts/report-salami-display-irqs.py)
2. **沿已复现的日常唤醒路径比较 MM0 请求。** 采同一组成功和超时的命令数据、资源、应答位、TCS 槽状态、IRQ 和单调时钟时间戳，同时取 Phoc、UFS、GPU 的栈。MDSS 保活、互连错误传播和首次上电检查均有模拟回归，真实硬件仍需要逐项验收。比较基带影响时固定显示配置和操作顺序，两组都记录唤醒总次数及失败次数。[已试补丁及其范围](freeze-diagnosis.md) · [显示与 UFS 的互连拓扑](../build/freeze-mdss-20261208/icc-topology.txt)
3. **验收要能从机主和电脑两端复查。** 同一轮记录机主看见登录页、滑动有可见反馈、熄屏后短按能恢复画面。电脑同步记录内核、根挂载、开机标识、USB SSH、存储响应及回退结果。在确认本机型号与 YF07 样本相符后，再单独比较 FHD 与 WQHD。USB 活性检查应绑定当时的实际 NCM 接口，分别记录 ICMP、TCP、SSH 版本行及登录后的命令结果。[试机和回退约定](../AGENTS.md) · [此前的实机与 QEMU 验证](validation.md#12-月-8-日只读试机的八分钟自动复位)

原建档目录已迁移，现用路径见[项目档案](archive.md)。下列命令在仓库根目录执行，只核对本机镜像、模拟回归标记和采集脚本。真正试机另需核对手机、固件、解锁状态和 A 槽，并安排现场观察。`build/` 的链接指向建档电脑上的原始记录，本文已摘录关键数值，便于单独转交。

```powershell
.\build\freeze-20261208\field-case.ps1 -Variant driver -Reset8Min -ObservePanel -PanelReadback -CheckOnly
```
