# 一加 11 刷写后卡住与 Ubuntu 假死复核

2026-12-13 · 国行 PHB110 / 22811 · ColorOS 15.0.0.831 · A 槽 Ubuntu 26.04.1 · Salami Linux 7.3.5

**建议保留 12 月 13 日的内置版作为恢复和对照基线。受控启动已有实效，日常全功能稳定性还没有过关。** 当前版本既修掉了可以复现的软件错误，也改变了会触发硬件等待的条件。它无法解释第一次请求为什么有时收不到确认。已有证据也不足以断言必须换底包。

本次只读历史对话、工作区及本地构建物，在 WSL 临时目录跑 ARM64 函数测试。没有连接、操作或刷写手机，没有重新编译整套内核，没有修改 Git 工作树。以下“实机”均指已有的历史记录。项目 HEAD 为 `7783f3c`，另有未提交改动。本文相对链接指向这台电脑的本地资料，其中部分未进 Git。

## 先分清哪个阶段卡住

| 看到的现象 | 证据 | 判断 |
| --- | --- | --- |
| 写完后回到 Fastboot，根盘没有挂载 | 12 月 10 日和 13 日，Fastboot 写入清掉 A 槽成功标志。13 日[写入记录](../build/mm-recovery-20261213/installed-1153/run1/events.log)里有一次读取 super 不支持，发送和写入 boot_a 均 OK。随后[槽位查询](../build/mm-recovery-20261213/installed-1153/run1/fastboot.log)为 no，[诊断](../build/mm-recovery-20261213/installed-1153/maintenance/diagnostics.txt)明确拒绝 LUN 4 GPT。 | 历史上已[恢复成功位和 CRC](../build/mm-recovery-20261213/installed-1153/maintenance/restore.log)并回读。严格校验仍在。重复原来的写法仍有风险，更新流程要处理此问题。 |
| 一加标志不动，SSH 和磁盘也逐渐失去响应 | 旧版在显示或视频设备申请互连带宽时，RPMh 命令已发出，要求回执的命令无完成位。其他线程等待共享的带宽锁，UFS 时钟切换、日志写入和 SSH 一起受阻。[显示失败样本](../build/regression-20261212/iris-installed/five-v3/cycle-01/failed-boot-summary.txt)和[多轮对照](../build/regression-20261212/rounds.tsv) | 普通重启和临时镜像回退都能触发。已定位到传播链，未证实闪存损坏、基带、Docker、某次新增功能或单纯漏中断是首因。 |
| 远程桌面在运行，手机仍是黑屏或旧画面 | 反重力最后一轮读到背光和帧数，机主仍报告全黑。后续[面板回包和实屏对照](freeze-feature-audit-2026-12-12.md#L23)区分了控制器工作与物理出图。 | 旧显示初始化组合有真实问题，换回经过实屏确认的时序有效。仅看 SSH、亮屏命令和刷新计数都不够。 |
| 发出重启后多等约 90 秒 | 早期 Codex 重启试验出现 GNOME 退出超时，反重力做了[会话订阅修复](../patches/gnome-session-subscribe-shutdown.patch)。 | 是关机阶段的独立问题。最新三次重启预先停掉登录管理器，不能拿来验收普通桌面的退出行为。 |

13 日维护时还发生过旧维护内核的 `video-mem -110`。[同一份串接日志](../build/mm-recovery-20261213/installed-1153/run1/relay.log#L128)中内核已切换，故障发生在旧维护环境。安装过程有波折，下面只统计身份核实过的目标镜像启动，不把维护或恢复当成目标版通过。

## 最能改变判断的对话

| 来源与对话 | 能保留的结论与局限 |
| --- | --- |
| 反重力 OnePlus 11 Random Reboot Issue · `d1696ae4` · 步骤 79、176 | 拆出会话退出与熄屏唤醒。等待显示控制器进入活动状态后保持供电。最后一条明确当时还要重启验证。 |
| 反重力 Debugging Boot and Power Issues · `9e1da6cc` · 步骤 341、500、844、895、1111–1162 | 第三轮抓到显示请求超时和线程连锁阻塞。旧 #4 写入时首现 GPT 问题。几轮启动成功之后仍有实屏黑屏反馈，五小时监控不能视作所有功能已验收。 |
| Codex《排查 Codex 经 fastboot 启动卡死》与《重启并监控开关机问题》 | 普通重启也会出现停顿，另有显示时钟依赖未及时就绪。不同启动阶段应分开统计。 |
| Codex《评估手机启动与供电问题修复》· `01a25fb6` | 12 月 10 日晚换了根盘显示模块。23:37 至次日 08:00 有[旧组合夜测](../build/black-screen-20261210/overnight-20261210-2334/audit-0800.json)，两次重启、22 次唤醒。说明当时可用，不能转给 13 日新镜像。 |
| Codex《协调并行排查 OnePlus 11 问题》《排查手机是否死机》《一加 11｜诊断关机后原系统的 RPMh 和 UFS 卡死》 | 旧 #4 的五轮可追踪定时回退有四轮失败，既有 MM1，也有 MM0。首次失败恰在 NAT 试机之后，缺少证明新功能覆盖了启动镜像或导致首个失败的证据。见[回退对照](freeze-regression-2026-12-12.md)。 |
| Codex《修复 OnePlus 11 假死问题》· `01a2698b` | 12 日 22:22 通过一次，22:28 又失败。视频规则在 9.514 秒就发布了，服务在 10.031 秒完成，早于 10.120 秒设备枚举。65.504 秒显示 MM0 仍超时。单修视频不够。[服务时间线](../build/regression-20261212/iris-installed/five-v3/cycle-01/timing.log) |
| Codex《恢复启动与供电修复版本》· `01a26aba` 与已归档《监控手机并再次重启》· `01a26e02` | 合并内核、驱动和视频规则，16 次临时启动后写入。部署文档记两次内置重启，14:09 又有[第三次](../build/mm-recovery-20261213/normal-20261213-1408/events.log)。 |

## 19 次记录实际证明了什么

- [逐轮表](../build/phb110-boot-review-20261213/boot-checks.csv)从每次的 `after.log`、`hardware.log` 和 `wake.log` 重新提取。共 19 个不同启动标识。16 次为临时加载，3 次由内置启动，第一轮内置由维护环境重启进入。后两轮才是修复版重启到自身。每次均核对内核 notes 和加载中的两个模块。归档回读、试机和重建镜像的 SHA-256 都为 `cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071`，见[校验输出](../build/phb110-boot-review-20261213/verification.log)。两版内核版本字符串相同。
- 19 次都有图形登录页、64 KiB 存储直读、刷新帧前进和六组主备 GPT 通过记录。第一轮 [GPU 准备超时](../build/mm-recovery-20261213/attended-1010/run1/gpu.log)，第三轮[首次读取刷新帧失败](../build/mm-recovery-20261213/attended-1010/run3/wake-first-error.txt)，都在同次启动中复查通过。
- 两路首次回执在开机后约 0.14–0.17 秒。首次亮屏命令在 51.79–63.79 秒，保护在 121.76–121.83 秒释放。**首次回执比真正显示接管早了约一分钟。** 19 次掩码均为 `0x2`，表示只撤回空闲 MM1 的最低带宽，MM0 当时有正常请求。不能据此认定两路都经历过归零再唤起。
- 每轮熄屏时 MDSS 仍为 active，Iris 活动时间和中断均为零。这个结果说明启动探测规避生效，未覆盖实际硬件编解码或显示控制器断电后恢复。此前另一版 D-Iris4 登录后有短暂视频活动，也不能代替本版实测。三轮内置均预先退出图形登录并停 ModemManager。没有本版断电冷启、深睡、跨夜、日常负载、续航或逐轮实屏触控的数据，不能用 19 次推算普遍故障率。

## 软件修复、故障隔离和剩余风险

**这次最值得追的线索**来自 C 版 `03e30120` 的[原始日志](../build/regression-20261212/mm-pair-c-live/relay-collect.log#L219)。MM0、MM1 最初均成功，61.853 秒两者撤销请求也成功。约 58.4 毫秒后再申请 MM0，命令 `0x600001df` 到 72.16 秒仍无完成位。同批其他要求回执的命令已完成。SSH 和直读仍可用，显示未恢复。可见隔离存储有效，显示仍能单独失败。它支持优先查从零重新启动的时序，单次时序不能证明归零就是原因，也没有证据说这 58.4 毫秒是通用阈值。MMCX 最后一笔是异步请求，不能据提交值推断电源域实际状态。

| 层次 | 已做的改动 | 尚缺的证据 |
| --- | --- | --- |
| 真实纠错 | [SMMU 交接](../patches/sm8550-mdss-smmu-handoff.patch)减少启动画面映射错误，[上游一加 11 对照](https://lkml.iu.edu/hypermail/linux/kernel/2611.2/18843.html)也支持这项特定作用。[显示模块](../patches/salami-mdss-dsi-boot-fix.patch#L333)在 KMS 就绪前检查带宽失败，[Iris](../patches/salami-iris-icc-confirmed-vote.patch)避免失败后缓存成功。 | 尚未覆盖 KMS 就绪后的所有显示恢复路径。SMMU 问题与 MM0/MM1 回执缺失没有被证实是同一故障。 |
| 限制连带损害 | RPMh 请求超时后保留在途引用，[拒绝重叠批次](../patches/salami-rpmh-mm-stall-guard.patch)，[迟到回执重试](../patches/salami-rpmh-mm-boot-retry.patch#L472)最多触发两次延迟探测。 | 真正回执一直不来时，不能靠该机制恢复硬件。首次等待仍可能占住共享锁。 |
| 避开触发条件 | [120 秒最低带宽](../patches/salami-mm-boot-continuity.patch#L61)只处理活动零请求。显示保持活动，Iris 避免无用枚举。[UFS 时钟缩放和门控](../patches/salami-ufs-boot-guard.patch)与[运行时挂起](../patches/salami-ufs-runtime-guard.patch)整次运行都受限。 | 启动保护结束并不会恢复其余省电策略。功耗影响没实测。若到期撤票失败，只告警一次，可能要等下一笔正常请求才能修正。 |
| 更新兼容性 | [切根前](../scripts/initramfs/salami-mm-handoff.sh.in#L13)检查根盘驱动和 Iris v3 文件，再挂入内存模块。 | 原件错配会停在诊断阶段。另一层[视频服务](../config/phb110-iris-v3/usr/local/lib/salami-iris-boot/stage#L12)在发行版依赖哈希不符时可输出 skipped 并返回 0。服务成功不保证探测规避仍生效。 |

## 本次新增的离线对照

用[复现脚本](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-boot-review-20261213/compare-icc.py)从同一棵 7.3.5 源码提取 Iris、ICC 核心和高通提供者的实际函数，交叉编译后用 QEMU ARM64 测试。模拟一条 video-mem 路径，第一次让带宽提交返回超时 `-110`，第二次相同请求允许成功。没有模拟硬件供电、真实中断、并发或多路径聚合。详见[原始输出](../build/phb110-boot-review-20261213/verification.log)。

| 源码组合 | 第一次返回 | 失败后的 Iris 缓存 | 第二次是否重新请求 |
| --- | --- | --- | --- |
| 旧 #4 内核加原 Iris | -110 | 错留 400000 | 否 |
| 现机对应的专用重建 | -110 | 0 | 是，重新调用一次带宽提供者 |
| 当前工作树通用 mm-boot 分支 | 0 | 错留 400000 | 否 |

[专用重建](../scripts/rebuild-phb110-boot.sh#L74)保留了[高通互连层错误返回](../patches/salami-mdss-icc-errors.patch#L10)。[通用分支](../scripts/build.sh#L32)使用相同的新 Iris，却漏掉这部分，导致上层看到成功。另有[版本后缀](../scripts/build.sh#L247)与[内置打包器](../scripts/build-userdata-boot.sh#L27)不匹配。通用入口为未提交的工作树内容，构建目标和精确重建不同，不能反推现机也有这个错误。先把错误传播拆成独立补丁并加入同一条回归，再解决模块目录、版本名和交接脚本的成套匹配。不能单纯删掉校验。

仓库自带的启动带宽测试、交接顺序和篡改拒绝测试也已离线通过。复现依赖本机 SalamiBuild-Ubuntu 保留的 `/opt/salami-build/boot-repro-20261213`。复现脚本绑定了本次工作树的构建选择，配方变化需重新审查。

## 参考仓库与最佳路线

- [一加官方公开树](../references/oneplus11-android15/README.md)是 COS15 .860 的 5.15.167，设备底包是 .831。其 [Kalama 定义](../references/oneplus11-android15/android_kernel_oneplus_sm8550/drivers/interconnect/qcom/kalama.c#L2138)给 HLOS MM0 配置早期保活，MM1 用使能位，还有单独的显示投票通道。[同步回调](../references/oneplus11-android15/android_kernel_oneplus_sm8550/drivers/interconnect/qcom/icc-rpmh.c#L570)在互连提供者同步后撤早期保活。它不等于首帧确认。主线也有同步机制，单纯照搬标志或提高初值缺少依据。原厂 [UFS 驱动](../references/oneplus11-android15/android_kernel_oneplus_sm8550/drivers/scsi/ufs/ufs-qcom.c#L2590)主动清掉时钟缩放能力，其他省电按条件处理。最佳状态要看功耗和稳定性，无需机械打开每个选项。
- [qingzhou](../references/oneplus11-mainline-linux/INSTALL.md#L5)同机型，COS16 和独立 linux_root。两代的电源固件[确有差异](validation.md#L1593)，目前没有保持相同 Linux 栈只换底包的实测。[Ynkcc](../references/salami-mainline/patches/0004-defconfig.patch#L66)用 Btrfs 子卷和[另一组面板参数](../references/salami-mainline/patches/0002-panel-amb670yf0x.patch#L87)。[degdag](../references/ubuntu-oneplus-salami/README.md#L29)要求 win 分区，固件包也不同。[Negroni](../references/oneplus-negroni-arch-linux/docs/boot-success.md#L7)提供槽位管理思路，机型和固件限制不同。都没有给出适用于本机的已验证替代处方。

**按投入和可判别性排序的后续建议，尚未实施**

1. 固定现镜像和配套根盘配置，先让未来构建在同一超时下行为一致。升级流程保留分区完整性检查，区分合法槽位状态变化和结构变化。已有成功位被清除的写入路径不宜重复。
2. 在现版上先补日常登录后的正常重启、断电冷启、跨夜待机、实屏触控和保护解除后首次硬件编解码。记录实际活动、持续出帧和直读，确认视频没有回退到软件。先保留 UFS 保护。
3. 用同一内核、驱动和根盘，对齐互连同步、MMCX 请求及可读回状态、MM0/MM1 撤票和重新申请、完成位与中断、首帧和视频首次打开。分别考察两路，检验能否按设备接管事件释放，保留有界兜底。若仅保持其中一路也能避免同一路失败，就有依据缩小改动。若两路没有归零也会超时，应转查供电域、固件和控制器状态。
4. 在存储和诊断仍可用的条件下，单独验证 MDSS 真正挂起再恢复，再逐项评估 UFS 门控和运行时电源管理。比较整夜电量或外部功耗、温度、唤醒延迟和存储错误。即使缺回执仍应保住根盘响应和诊断能力。
5. 只有在相同触发条件下出现可重复的差异，才把某项改动列为首因修复。可以并行评估同分支内核补丁。若证据指向电源固件，优先用另一台同型机或独立测试环境比较整套匹配底包。直接更换底包、厂商内核和桌面会同时引入多个变量。

**验收口径**　能用看真实出图、触控和应用。工程稳定看不同启动方式、长待机、真正低功耗恢复、硬编解码、存储与升级回退。根因闭环要有同条件下修复前后可区分的失败与成功证据，或明确平台约束及最小必要规避。现版处在受控启动通过、全面稳定性和根因仍待验证的阶段。
