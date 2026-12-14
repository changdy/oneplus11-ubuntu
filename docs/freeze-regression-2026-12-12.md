# 一加 11 开机卡死与近期改动

21:10 之后的[视频探测修复和实屏验收](freeze-feature-audit-2026-12-12.md#视频设备实测)单列。21:58 安装可撤销的用户空间配置，22:04 正常重启回内置 #4 时显示 MM0 超时，机主按键恢复。修正视频准备服务的开机超时后，22:22 单次正常重启进入登录页。两种配置分别统计，仍不能确定重启故障已经消失。[实机复测与日志](freeze-feature-audit-2026-12-12.md#内置服务超时与修订) 随后[五轮重启测试](freeze-feature-audit-2026-12-12.md#2228-五轮监控重启在第一轮停止)首轮复现相同的显示 MM0 超时及根盘阻塞，已停止后续四轮。

2026 年 12 月 12 日，北京时间。国行 PHB110，COS15 831，A 槽内置 Ubuntu。16:31、17:07、17:27 经机主分别确认后通过 Fastboot 临时下发 A、C、D。监控期间按机主要求追加两次同一份 D 的重启测试。未刷写或切槽。C、D 挂载正常可写的内置根，两个驱动文件仅在当次启动由内存里的只读副本覆盖。

**结论**　本轮最早有证据的 MM1 卡死出现在 12 月 11 日 NAT 临时试机返回原版之后。回退时的启动状态值得重点检查。当前没有证据证明五项任务覆盖了稳定版的启动镜像、显示模块或开机配置。更早换过的显示模块存在放大超时的错误路径。首次 MM0 或 MM1 硬件请求为何没有完成，仍未查明。

**19:01 只读复核**　手机在内置 #4 的同一次启动 `65ef495a`，图形目标和登录服务活动，SSH 能登录。两小时目标已暂停。17:33:42 至 18:55:54 的[采样记录](../build/regression-20261212/watch-d-2h/audit.json)跨度约 82 分钟，116 次健康采样成功，15 次直接读盘成功。期间经历重启、失联和按键恢复，不能算作连续稳定运行。已将 [Antigravity 原始日志和本轮五项改动逐项对照](freeze-feature-audit-2026-12-12.md)。

## 复测与恢复

**D 未通过连续重启验收，保留内置原版。** 三次临时下发 D，前两次核实运行了 D 并显示登录界面，第三次停在一加标识。第三次没有取得内核标识，尚不清楚启动停在哪一阶段。下一次按键恢复后，原版有独立的 MM1 故障记录。

| 电脑时间 | 观测 |
| --- | --- |
| 17:33:42 | 开始监控临时 D，启动标识 `a747a1dc`。两次追加重启前都在空闲登录界面核对无通话、启动分区和驱动摘要，完成文件同步。进入 Bootloader 后复核设备、解锁状态、A 槽可启动且已标记成功。 |
| 17:54:51 | [第一次重启](../build/regression-20261212/mm-pair-d-live2/observer.log)，17:55:04 完成 Fastboot 下发。新启动 `bcf8c956` 确认为 D。第 57.697 秒点亮屏幕，帧序号 644、645。第 121.827 秒正常释放最低带宽，掩码仍为 `0x2`，直接读盘和分区核对通过。[早期状态](../build/regression-20261212/mm-pair-d-live2/first.log) · [释放后复查](../build/regression-20261212/mm-pair-d-live2/release.log) |
| 18:21:21 | [第二次重启](../build/regression-20261212/mm-pair-d-live3/observer.log)，18:21:35 Fastboot 报告发送和引导成功。[Windows USB 记录](../build/regression-20261212/watch-d-2h/usb-reboot-2.json)显示 18:21:36 退出 Bootloader。此后没有 USB 网卡，机主看到一加标志。这次未取得新内核日志。在此停止试机。 |
| 18:42:08 | 按键后 USB 日志重新认证，启动标识 `c089661a`。持久日志的命令行为原版。第 59.105 秒 `v4l_id` 的请求超时，第 60.128 秒 MM1 为 `0x101`，第 61.13 到 220.76 秒多次采到 `jbd2` 与 UFS 时钟门控阻塞，至第 222.94 秒仍报超时。[故障摘录](../build/regression-20261212/watch-d-2h/recovery-failure.log) · [完整 USB 日志](../build/regression-20261212/watch-d-2h/kernel.log) |
| 18:46:02 | 再次按键后 USB 认证到原版 `65ef495a`。ext4 完成日志恢复，第 53.208 秒发出亮屏命令。运行内核与原驱动核验、根盘直接读取、四个分区及六对主备 GPT 校验通过。[运行身份与存储](../build/regression-20261212/watch-d-2h/resumed-65ef495a/checks.log) · [恢复后摘要](../build/regression-20261212/watch-d-2h/resumed-65ef495a/hashes.log) · [180 秒后复查](../build/regression-20261212/watch-d-2h/resumed-65ef495a/stock-180.log) |

恢复后手机尚未校时，曾比电脑慢约 24 分钟。本次按电脑端接收时间、启动标识和内核单调时间排序。手机持久日志中 `bcf8c956` 之后直接是 `c089661a`，后者的持久日志在第 36 秒中断，后半段靠 USB 取得。pstore 及归档目录均为空。不能将 `c089661a` 的 MM1 错误提前算作第三次下发 D 的故障。[日志核对](../build/regression-20261212/watch-d-2h/resumed-65ef495a/journal-id.log) · [时钟核对](../build/regression-20261212/watch-d-2h/resumed-65ef495a/clock-storage.log)

## 17:27 启动带宽保护 D

**实机结果**　同一份内置 Ubuntu 在 D 版完成一次启动、自动熄屏和现场唤醒，机主确认画面和触控正常。D 只在当次启动生效。原版也有顺利启动的记录，一次成功不能确定哪项改动消除了故障，也不能推算重启成功率。

| 启动 | 记录 |
| --- | --- |
| C `03e30120` | MM0、MM1 最初都收到回执，第 61.853 秒两者先后撤到零。约 58.4 毫秒后，显示请求 MM0，命令字 `0x600001df`，第 72.16 秒仍未完成。没有捕获迟到回执。显示未恢复，SSH 和直接读盘仍可用，能正常发起重启。[命令和时间戳](../build/regression-20261212/mm-pair-c-live/critical.log) · [重启前状态](../build/regression-20261212/mm-pair-c-live/reboot-orderly.log) |
| 原版 `5097ac19`、`795136ef` | 两次分别在第 60.384、58.080 秒由 `v4l_id` 报超时。Iris 的 MM1 停在 `0x101`，随后都能看到根盘日志线程和 SSH 堵塞。[同一条 USB 日志](../build/regression-20261212/mm-pair-c-live/relay-collect.log) |
| 原版 `3b435443` | 第 54.930 秒发出亮屏指令，恢复后再次核对原版内核、两个驱动、四个启动分区和六盘主备 GPT。图形登录、SSH、Docker、ModemManager 及根盘直接读取通过。[复查](../build/regression-20261212/stock-recovery-current.log) |
| D `a747a1dc` | 第 0.128 秒启用最低带宽，第 61.349 秒点亮内屏，第 121.827 秒完成释放，`zero mask=0x2` 表示只撤销空闲的 MM1，MM0 仍有真实需求。第 237.011 秒再次亮屏，1440×3216、120 Hz，垂直消隐序号从 4128 增至 4129，随后直接读盘成功。[启动](../build/regression-20261212/mm-pair-d-live/first.log) · [释放](../build/regression-20261212/mm-pair-d-live/release.log) · [唤醒](../build/regression-20261212/mm-pair-d-live/vblank.log) · [分区复核](../build/regression-20261212/mm-pair-d-live/post-check.log) |

**实现和边界**　D 沿用 C 的三个 UFS 保护、RPMh 冲突检查、迟到回执重试和显示、视频模块。新增的[启动带宽补丁](../patches/salami-mm-boot-continuity.patch)只作用于已核对的 Salami APPS RSC 的活动请求。在 120 秒内，把本来要发出的零请求改成 MM0 最低值或 MM1 使能值，保留实际的非零需求和休眠、唤醒配置。到期后停止添加最低值，延迟工作在取得锁后按最新需求释放。释放失败会报错，不清空仍在用的槽。尚未测量 UFS 保护对长期功耗的影响。C 出错后还出现过带宽错误日志密集重复，D 成功启动这一轮没有覆盖该故障路径。

**复现方法**　[临时打包脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/rpmh-boot-pack-20261212/mm-pair-d.sh)先逐字节重建 #4，再构建 D。D 的 GNU Build ID 为 `ecdd41870ba03368ead185e792968e727e9e3c14`，启动镜像 SHA-256 为 `f93df5308f666bf1a15cb68cb4473e2ac9aea2e6bbba0fe05d31a6d156bcccec`。[运行版本核验](../build/regression-20261212/timing/check-id-d.log) · [两次正常切根、错误根及错误 GPT](../build/regression-20261212/mm-pair-d-qemu/summary.txt)

常规入口 [scripts/build.sh](../scripts/build.sh) 新增可选配置 `SALAMI_RPMH_TRIAL=mm-boot`。选用它时，显示和视频驱动从源码构建，使用包含设备指针初始化修正的[诊断和重试补丁](../patches/salami-rpmh-mm-boot-retry.patch)。已对照临时版核验 probe 和 phosh 的内核参数、涉及文件和补丁反向应用，并检查原有选项保持不变。该检查没有重新制作完整发行根文件系统。用 `python3 scripts/probes/test-salami-mm-boot.py <内核源码目录>` 在 Linux 上做 ARM64 投票回归。模拟测试覆盖自动释放、真实带宽保留、超时和迟到回执。[入口检查](../build/regression-20261212/mm-pair-d-integration.log) · [回归结果](../build/regression-20261212/mm-boot-repo-test.log)

## 16:31 的临时启动与恢复

1. [Fastboot 已接收组合镜像 A](../build/regression-20261212/mm-pair-a-live/observer.log)。其后经 USB 确认的故障启动为 `6f10e7ba`。[上一次的内核命令行](../build/regression-20261212/mm-pair-a-live/previous.log) 没有组合镜像强制启用的三项 UFS 保护和两个 RPMh 参数。[堆栈与二进制对照](../build/mm-display-boot-fix-20261212/live-id/HANDOFF.md) 中视频函数长 0xf4，候选长 0x194。内核函数 `rpmh_write_batch` 长 0x3a8，候选长 0x424。两份镜像共用 #4 版本字符串，须用上述证据区分。
2. 本次实际卡住的是原版。第 [61.152 秒](../build/regression-20261212/mm-pair-a-live/relay-collect.log#L194) 视频探测程序 `v4l_id` 在 Iris 带宽申请中超时，第 [62.176 秒](../build/regression-20261212/mm-pair-a-live/relay-collect.log#L218) MM1 缺回执。随后 [UFS 时钟门控](../build/regression-20261212/mm-pair-a-live/relay-collect.log#L385) 卡在带宽锁上，[根盘日志线程](../build/regression-20261212/mm-pair-a-live/relay-collect.log#L301) 至 [176.80 秒](../build/regression-20261212/mm-pair-a-live/relay-collect.log#L7746) 仍在等待，SSH 无法登录。这次下发后没有采到临时系统的启动标识，单独记录，不计入下方五次定时退出。
3. 按键恢复后启动标识为 `2140c14d`。机主看到正常桌面或登录界面。第 186 秒 [SSH、Docker、图形及基带服务正常](../build/regression-20261212/mm-pair-a-live/stable-identity.log)，[直接读取 64 KiB 通过](../build/regression-20261212/mm-pair-a-live/stable-storage.log)。[试机前](../build/regression-20261212/mm-pair-a-live/pre-hashes.log) 和 [恢复后](../build/regression-20261212/mm-pair-a-live/post-hashes.log) 的启动分区校验、显示模块及六盘主备 GPT 一致，Iris 另行比对通过。

## 本轮新增的诊断错误

组合镜像 A 在给 `drv->dev` 赋值前调用了 `mm_boot_probe()`。在这台手机的 `apps_rsc` 路径上，诊断内存分配会收到空设备指针。[实机设备树与指令顺序](../build/iris-udev-20261212/boot-audit/probe-evidence.log) 和 [ARM64 复现](../build/regression-20261212/probe-fix/verify.log) 均可核查。普通 QEMU 虚拟机没有这个硬件节点，先前四项切根验证没有覆盖这条路径。这个缺陷足以使候选早期启动失败。未采到候选自身的崩溃日志，无法断言具体回退过程。更早的 MM0、MM1 卡死发生时尚无这段诊断代码。

**停用含有此缺陷的旧试验包**　`mm-pair-a`、`guard-bcm-a`、`guard-observe-a`、`mm-diag`、`iris-run-a`、`guard-bcm-nocontainer` 仅保留用于回溯。下文原有测试结果只说明各自的测试范围。

**修正版 `mm-pair-b`**　[增量补丁](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/probe-fix/fix.patch) 只提前了设备指针赋值。[最终内核反汇编](../build/regression-20261212/mm-pair-b-probe.asm) 中写入发生在 `0x808f95ec`，诊断分配前读取在 `0x808f98c4`，均列低 32 位。[打包结果](../build/rpmh-boot-pack-20261212/mm-pair-b-artifacts/SHA256SUMS) 的启动镜像 SHA-256 为 `43e052099c3ebdc22240583b9ff1c13939e345996fbbe0ed29b89ca5f5ae92b1`。已通过专门的初始化路径测试、[冲突故障注入](../build/regression-20261212/mm-pair-b-rpmh.log) 及[四项切根检查](../build/regression-20261212/mm-pair-b-qemu/summary.txt)。没有把离线通过计作真机修复。

## 现场卡死经过与回放

按 USB 认证后的启动标识去重，[共 23 次启动](../build/regression-20261212/timing/timeline.tsv)。14 次记录到发出亮屏命令，9 次没有该记录且出现多媒体带宽超时。这 9 次包括 16:31 试机后实际运行原版的那次。每次先等待约 10 秒才出现内核警告，约 1 秒后才打印命令槽。警告的时间不代表请求开始的时间。

- [九份槽记录](../build/regression-20261212/timing/slots.tsv) 共 45 条命令。活动槽 0 中 MC0、SH0、ACV 完成，SH1 未要求回执。唯一要求回执但未完成的命令位于第 4 项，4 次为 MM0、5 次为 MM1。另有 7 次中断控制器没有待处理中断，2 次有。因此单看中断状态并不能识别这九次共同的故障。
- [阻塞线程](../build/regression-20261212/timing/waits.tsv) 中有 8 次能看到基带交接中断处理线程在 `icc_set_bw` 等待。该回调是在撤掉启动时的带宽请求。以 [6f10e7ba](../build/regression-20261212/mm-pair-a-live/relay-collect.log#L220) 为例，视频带宽请求先报超时，随后采样看到基带和存储线程一起等待。没有证据据此认定基带发起了第一个错误请求。空白项只表示未采到对应堆栈。
- 用 [ARM64 用户态测试](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/replay/replay.py) 核对每一行原始记录，再把相同的地址、请求属性和完成状态交给 B 版实际的带宽锁和超时处理函数。现场没有记录请求数据字，测试用占位值区分提交和回滚。未复现硬件为何缺回执。

| 在同一份代码上回放九组样本 | 关闭冲突保护 | 开启冲突保护 |
| --- | --- | --- |
| 初次超时和软件回滚累计等待 | 20 秒 | 10 秒 |
| 再串行请求同一槽内的五个地址后，累计等待 | 70 秒 | 10 秒 |

表中均为模拟等待计数。九组均验证冲突返回真实错误、无关请求可通过。再单独模拟迟到的完成中断，原槽可以释放，之后手动重试的带宽申请成功。未声称真机有迟到回执，也未证明屏幕能自主恢复。[对照结果](../build/regression-20261212/replay/verify.log) · [测试条件](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/replay/samples-test.h)

## 硬件迟到回执与重新探测

B 版能在中断到来后释放原命令槽。不过，如果一次性扫描已经结束，显示驱动先前因带宽不足而推迟探测，之后又没有其他设备完成绑定，那么释放命令槽本身不会重新启动探测。ARM64 测试复现了设备一直处于等待队列的情况。没有从这九次卡死中确认真实的迟到回执。[适用条件和现场调用路径](../build/mm-display-boot-fix-20261212/retry/HANDOFF.md)

**候选 C** 仅在原槽已标记为 MM0 或 MM1 超时，随后中断到来，且原批所有需要回执的项都已确认完成时，才异步通知驱动核心再检查待探测的设备。每个控制器最多安排两次，已绑定的设备不重新绑定。不会伪造硬件成功，也不处理 DRM 已注册后首次模式设置失败的情形。没有中断时仍无法靠这项改动恢复出图。

在 MM0、MM1 回执分别迟到 2 秒和 20 秒的模拟中，B 仍等待外部触发，C 会重新探测并重新申请带宽。未完成的回执不会启动额外探测。测试还覆盖入队竞争、重复中断与触发上限。[ARM64 结果](../build/mm-display-boot-fix-20261212/retry/verify.log) · [独立头文件版增量](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/mm-display-boot-fix-20261212/retry/private/fix.patch) · [重试逻辑一致性](../build/mm-display-boot-fix-20261212/retry/private/verify.log)

[C 版启动镜像](../build/rpmh-boot-pack-20261212/mm-pair-c-artifacts/SHA256SUMS) SHA-256 为 `b4222d1d8a68b1d66b6b143ee8f91522be0a83b76d348c256dbf6543a7c26ae6`。保留 B 的模块、内存文件系统、原设备树和模块导出符号。新增内核参数 `qcom_rpmh.salami_mm_late_probe_retry=1`。正常切根和冷启动两次均在模拟机中检查运行内核、保护开关和重试开关。错误根标识和错误备 GPT 均在写入前被拒绝。[源码比对与模拟启动](../build/regression-20261212/mm-pair-c-qemu/summary.txt) · [完整镜像脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/rpmh-boot-pack-20261212/mm-pair-c.sh)

## 运行版本的核对方法

C 的 GNU Build ID 为 `42529c3bb0271f7af48d88ea4e8f84eb1837a4f2`。核对程序会拒绝把 B 当作 C，也会拒绝重试开关关闭的 C。桌面、SSH、根盘进展、内屏和故障恢复需另外核对。

使用同一条已配对连接读取运行中内核的 `/sys/kernel/notes`，对照打包镜像中的 GNU Build ID。原版为 `65d65875e032ab5a8c6211adb4a69883e70e1d97`，旧版 A 为 `4beb87d47fde57669526876f63a3db5bb6a2e36a`，B 为 `7e56a1e22c9da1a399cc9a80d2abbe32720142a7`。[只读核对程序](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/timing/live-id.py) 还核对本次与上次启动标识不同、有效命令行、模块构建标识、临时挂载和保护开关。程序在 [原版实机](../build/regression-20261212/timing/live-as-stock.log) 读回符合预期，把同一系统当作 B 时[明确拒绝](../build/regression-20261212/timing/live-as-mm-pair-b.log)。[镜像与模拟输入](../build/regression-20261212/timing/check-id.log) · [B 版两次模拟启动的运行内核记录](../build/regression-20261212/mm-pair-b-identity/summary.txt)

既有 USB 内核日志转发程序不依赖 SSH，可保存首次回执和超时记录。回放只保留最近 2,400 条匹配记录，连接过晚或断线重连可能丢失早期事件。现场需保留从重启前就开始的连续采集，缺记录时按未知处理。[转发验证](../build/regression-20261212/relay-audit/HANDOFF.md)

## 分清两份基线

1. **夜测基线**　12 月 10 日 23:01 左右，保留 #4 的启动镜像，单独更换了根文件系统中的显示模块 `msm.ko`。此后到 12 月 11 日 08:06 启动的五次 #4，持久日志都有发出亮屏命令的记录，未查到带宽超时。夜测包含两次重启和 22 次唤醒。内核发命令本身不能证明肉眼看到了图像。[模块安装记录](../build/black-screen-20261210/mdss-installed-module.log) · [按启动标识提取的内核事件](../build/regression-20261212/historical-journal.tsv) · [夜测记录](reflash-2026-12-11.md)
2. **五项任务开始前的备份**　12 月 11 日 08:23 至 09:42，在仍运行的 `2c0eb663` 上安装了 Docker、containerd、网络库和工具等 37 个包。11:26 备份已包含这些包。备份和手机一致只能说明备份之后的变化，不能据此排除夜测后新增的启动服务。[包管理记录](../build/regression-20261212/recent-pkg.log) · [新增服务与配置的变动时间](../build/regression-20261212/since-2304.log) · [服务时序](../build/regression-20261212/services.log)

## 恢复后在手机上核实

| 范围 | 核对结果 |
| --- | --- |
| 启动与分区 | `boot_a` 的 SHA-256 为 `258aa4ad2c94a1ada036c9422b91acc6243639c0ccc3e90c02246b15ef62a18b`，与夜测及备份一致。三份底包有效范围、六盘主备 GPT、显示模块均通过原校验。[设备读回](../build/regression-20261212/boot-hashes.log) · [备份摘要](../backups/phb110-ubuntu-20261211/SHA256SUMS) |
| 已安装的软件 | 1,001 个软件包的包名、版本和架构全部相同，18 个关键文件逐个通过 SHA-256 核对。[软件包对照](../build/regression-20261212/matching.log) · [文件核对](../build/regression-20261212/installed-check.log) |
| 开机相关文件 | 先校验加密备份，再流式比对 2,830 个文件和链接，包括当前内核模块、SM8550 固件、systemd、udev、模块加载规则、设备助手等。路径、内容或链接目标、权限及属主清单完全一致。未比较全部用户数据、运行状态或固件内部状态。[范围和方法](../scripts/probes/phb110-boot-inventory.py) · [备份清单](../build/regression-20261212/baseline.tsv) · [设备清单](../build/regression-20261212/now.tsv) |
| 已加载驱动 | 本次 `0f697ecb` 内存中 `msm` 的构建标识为 `d2d0eec4289212eeb42776763c2501ab6138fee0`，匹配 12 月 10 日晚更换版。NAT、通话和只读保护镜像中的模块文件摘要不同，四个关键 MDSS 函数的指令及重定位一致。[内存读回](../build/regression-20261212/loaded-modules.tsv) · [模块和反汇编对照](../build/mm-module-provenance-20261212/HANDOFF.md) |

## 还原每次故障

[按启动标识对齐的记录](../build/regression-20261212/rounds.tsv) 只把同一份经认证的 USB 日志里，能连续看到临时版和随后 #4 两个启动标识的定时退出列入下表。时间取自回到内置系统后的内核计时。未假定两次启动之间确实切断了全部供电。

| 临时试机 | 回到 #4 | 首个结果 |
| --- | --- | --- |
| NAT，定时重启 | [5bddc079](../build/coordination-20261211/nat-field-live-20261211/relay-collect.log#L296) | 56.800 秒 Iris 视频请求 MM1 超时 |
| 通话，定时关机 | [811bd40d](../build/coordination-20261211/voice-field-poweroff-live-20261211-194542/relay-collect.log#L286) | 57.311 秒 Iris 视频请求 MM1 超时 |
| 通话和 IMS，定时关机 | [f3b60b0d](../build/coordination-20261211/voice-ims-field-live-20261211-201953/relay-collect.log#L274) | 57.056 秒 MDSS 显示请求 MM0 超时 |
| 三项 UFS 保护，定时关机 | [d44e66c6](../build/coordination-20261211/ufs-runtime-guard-live-20261211-215128/relay-collect.log#L272) | 53.668 秒发出亮屏命令，后续持续运行超过 17 小时 |
| MM 保护加三项 UFS 保护，定时关机 | [c96c317f](../build/rpmh-boot-pack-20261212/live-mm-ram-b-20261212-1524/relay-collect.log#L269) | 57.569 秒 MDSS 显示请求 MM0 超时 |

五次有四次紧接着卡住。两次按键恢复 `6512b0c5`、`623c5e52` 以及两次临时版自身 `85d9dee9`、`48def3a6` 也遇到缺回执。样本少，选择和时序均不随机，不能将比例解释成故障概率，或断言临时镜像改变了硬件。更早的 `fad8baec` 有相似的外观，其 QUP2 完成位已置，与本轮 MM 未完成的快照不同。[原先的 QUP2](../build/black-screen-20261210/live-fhd-manual/return-installed-kernel.log#L577) · [重算脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/compare.py)

## 哪些改动可能影响启动

- **显示模块**　12 月 10 日晚的替换恢复了原来的显示初始化顺序，同时失去了最初软件包中的部分失败检查。实装模块在首个带宽请求失败后仍会发下一笔请求并开时钟。单独让父设备报告失败，还会留下 DSI 未检查父设备恢复结果便读取寄存器的路径。[故障注入](../build/mm-recovery-20261212/mdss-audit.log) 原来的防熄屏卡死服务仍能在显示激活后设置保活，启动早期无法靠它拦截首次带宽错误。比如 `48def3a6` 第 71.648 秒已超时，第 102.551 秒服务才报告保活成功。[保活历史](../build/regression-20261212/display-hold-history.tsv) · [当前电源状态](../build/regression-20261212/display-hold-check.log)
- **视频驱动**　实装 Iris 在申请失败后缓存了未生效的带宽，重试时可能跳过申请。已在离线环境逐字节复现当前两个模块，单独改为成功后才缓存。ARM64 故障注入验证两条路径都要真正重试成功才启动固件。这只修复失败后的行为。[驱动补丁](../patches/salami-iris-icc-confirmed-vote.patch) · [故障注入](../build/mm-recovery-20261212/fault-injection.log) · [模块复编](../build/regression-20261212/pair-iris-a.log)
- **启动服务**　`48def3a6` 中 `docker.socket` 在第 16.469 秒监听，containerd 和 Docker 服务的启动记录在第 95.794、114.154 秒，晚于首次超时。部分失败启动无法将日志完整写盘。现有证据不支持把所有故障归因于容器服务实际运行。早期套接字和服务依赖改变时序的可能性仍在。

仅在本机准备了两份带同样保护和首次超时记录的对照镜像。两份内核源码、设备树、模块导出、内嵌启动脚本和其余配置一致。第二份仅通过单次启动参数屏蔽 `docker.socket`、`docker.service`、`containerd.service`。与实机摘要一致的 systemd 生成器已在 ARM64 模拟下核验只产生这三项屏蔽。两份均通过两次正常切根和两项拒绝错误输入的测试。两份均未在手机运行，都仍使用内置模块，未包含后续的独立模块修复。[对照验证](../build/regression-20261212/verify-control.log) · [验证脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/verify-control.py)

## 修复候选与对照的差别

**驱动修复**　[显示启动补丁](../patches/salami-mdss-dsi-boot-fix.patch) 以夜测时的替换模块为起点。仅在 Salami 首次发布 DRM 前，带宽失败就停止启用显示时钟，回收此前投票。DSI、PHY 和 KMS 的探测路径同时检查电源状态，避免读未供电寄存器，允许后续重试。保留原成功路径、面板和 WQHD 配置。原子提交和发布后唤醒不在本次修改范围内。[显示故障注入](../build/mm-display-boot-fix-20261212/fault-injection.log) · [实施边界](../build/mm-display-boot-fix-20261212/HANDOFF.md)

[独立 Iris 补丁](../patches/salami-iris-icc-confirmed-vote.patch) 只在设备接受带宽申请后才缓存，未改变默认构建。复编时先比对真机和重建的两个模块的字节摘要，再检查新模块与 #4 的依赖、内核符号和版本。[编译脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/regression-20261212/verify-modules.sh) · [仅 Iris 复编](../build/regression-20261212/pair-iris-a/SHA256SUMS) · [同时复编显示与视频](../build/regression-20261212/pair-mdss-1.log)

**组合镜像 `mm-pair-a`**　启动镜像 SHA-256 为 `2d8785753fe7a449db7fe9205b524f250b2478f42a306c2c6acaf7b6f340b7ed`。沿用 `guard-bcm-a` 的 UFS 保护、RPMh 和 BCM 冲突检查、首次超时记录。正常挂载内置可写 Ubuntu，核对实装的两个模块摘要后，将修复版从内存只读挂载到对应路径。任一文件不匹配便跳过两份替换。未屏蔽容器服务，也未改变视频设备探测。没有自动关机或回退定时器，切根前仍沿用原内置引导故障兜底。临时内核加载需要现场配合，不可凭离线结果安装。

模拟器验证了两个临时挂载的只读状态，卸载后两个原文件逐字节一致。随后在模拟盘上故意使其中一个模块缺失，第二次冷启动跳过了两份替换。两次均验证 142 个受保护节点拒写。错误根标记及错误备 GPT 都在切根前拒绝，六盘无客体写入。模拟器未驱动实机内屏或视频硬件。真机需在启动后查验加载中的 `msm` 构建标识为 `bbda602bf2c83ac7fa671e0fb73bb048d856bb47`，`qcom_iris` 为 `f0c1abadf105880c86b6f8813c4bc38fd5aefa31`，并检查首次超时时屏幕、USB 和文件系统能否继续工作。[镜像清单](../build/rpmh-boot-pack-20261212/mm-pair-a-artifacts/SHA256SUMS) · [切根检查](../build/regression-20261212/mm-pair-a-qemu/summary.txt) · [冲突故障注入](../build/regression-20261212/mm-pair-a-rpmh.log)

**视频探测对照**　[四次 MM1 超时的任务名](../build/regression-20261212/transitions.log) 全部是 `v4l_id`。它为了获取设备名称和能力打开视频节点，提前触发了 Iris 的固件加载和带宽申请。单独的 `iris-run-a` 沿用已安装的驱动，只有在系统规则、识别工具、驱动摘要、机型、当前启动标识和节点匹配时，才对两个固定编解码节点提供已核实的静态属性。其他节点沿用发行版处理。它不改变应用以后打开编解码器的行为，也不能防止显示 MM0 独立超时。

这份对照镜像的规则和助手放在内存中的 `/run`。已在 QEMU 验证切根后文件和本次启动标识完整，模拟更新识别工具后自动使用原始规则。手机只读核对时，使用本次启动标识代替临时文件中的标识，直接测试只查系统属性的助手，两节点输出与原 udev 数据库相同。尚未在真机执行开机事件。[设备原值](../build/regression-20261212/iris-udev.log) · [只读助手输出](../build/regression-20261212/iris-identify-live-check.log) · [镜像校验](../build/rpmh-boot-pack-20261212/iris-run-a-artifacts/SHA256SUMS) · [QEMU 验证](../build/regression-20261212/iris-run-a-qemu/summary.txt)

后续若再次出现超时，优先在同次启动里核对首个成功回执、首次超时命令和电源状态，以及发生超时后的实际屏幕、USB 登录和直接读盘。避免自动循环回退。
