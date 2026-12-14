# 一加 11 卡死追查第二轮　为什么启动保护有效，哪里仍会失败

2026-12-13　PHB110 / COS15 .831 / Salami 7.3.5　只分析本地归档，在 WSL 的 ARM64 用户态模拟环境回放驱动函数。未连接、重启或刷写手机，未改项目源码、内核工作区或镜像。本文只讨论 Linux 开始运行后的显示与视频卡顿。写入后槽位标志变化、面板黑屏及会话退出见[前一轮对话和源码复核](phb110-boot-review-2026-12-13.md)。

**判断**　现版作为受控启动的基线有价值。它确实改变了高风险时段发给硬件的带宽命令，另有错误处理和存储隔离。证据最支持优先调查「互连撤掉启动带宽时，显示或视频还没有接手」这段交接。能复现软件如何产生这段空窗，还不能证明哪一次撤销由谁调用，也不能解释硬件为什么有时不再回应。另有可独立修复的显示恢复错误。当前不足以认定根治，直接换底包、永久保活和延长计时器均缺少对照依据。

## 1　这次能把故障定位到哪里

MM0 主要关联显示等高带宽通路，MM1 包含视频等通路。二者是不同的资源，在命令表里共用编号为 4 的提交分组（VCD）。这里的「归零」指这端撤回带宽请求，不能由此推断物理电压已经降到零。RPMh 是收发这些资源请求的机制。

[失败 C 版 03e30120 的原始日志](../build/regression-20261212/mm-pair-c-live/relay-collect.log#L219)串接了多次启动。以下只统计该标识内的记录，以内核纳秒字段计算，避免把日志打印或采集时刻当成请求时刻。[核算输出](../build/phb110-mm-research-20261213/audit.log)

| 开机后 | 实际观测 | 能推出什么 |
| --- | --- | --- |
| 约 0.07–0.17 秒 | MMCX 档位 5，MM1 和 MM0 都有首次回执 | 故障发生前，这批资源曾正常回应。 |
| 24.8 秒 | [互连和电源域同步仍待显示、视频等设备绑定](../build/regression-20261212/mm-pair-c-live/relay-collect.log#L193) | 有待交接的依赖。日志没有记录它们完成的精确时刻。 |
| 61.848647 秒 | 最近一次 MMCX 提交仍为 5，未要求回执 | 不能把这条异步提交解释成已完成的降压。 |
| 61.853348 和 61.853369 秒 | MM0、MM1 分别确认撤销，两次确认间隔 21.198 微秒 | 两路都能完成撤销。 |
| 61.911746 秒 | 显示恢复请求 MM0，数据为 `0x600001df` | 距 MM0 撤销确认 58.397916 毫秒，距 MM1 撤销确认 58.376718 毫秒。 |
| 72.157154 秒 | 请求已发出 10.2454 秒，控制器采样仍无对应完成。要求回执的四条命令只有 MM0 未完成 | SH1 也显示 `0x101`，但它没有要求回执。不能数成两个失效资源。仅用 Linux 漏处理中断也难解释命令完成位缺失。 |
| 160 秒 | [SSH 活跃，UFS 可直读 65536 字节，DSI 探测恢复却报 -16](../build/regression-20261212/mm-pair-c-live/second-check.log) | 保住了远程排查能力，显示仍可失败。 |

只找到一条具备这组完整前后时间戳的真实失败时间线。**58.4 毫秒是观测到的间隔，不是已验证的危险阈值。** 旧版另有 [MM1 超时](validation.md#L32)，不能把这条 MM0 时间线直接套给所有旧案例。

### 为什么怀疑互连同步

Linux 的 [sync_state 由消费者驱动绑定进度触发](https://docs.kernel.org/driver-api/infrastructure.html#c.device_driver)。设备完成绑定时，未必已有画面提交或视频任务。固定源码中，`drivers/interconnect/core.c:1218–1245` 的 `icc_sync_state()` 逐个清除初始带宽，再重新聚合和提交。SM8550 的 `drivers/interconnect/qcom/sm8550.c:1137–1153,1476–1490,1596` 把 MM0 的高频路径终点和 MM1 的另一路终点排在相邻编号 10、11。无实际需求时，正好会依次独立发送两次撤销。

[ARM64 回放](../build/phb110-mm-research-20261213/replay.log)从 C 和 D 的存档补丁还原投票函数，取出实际互连核心代码、SM8550 的 13 个 MMSS 节点和[设备命令表](../build/rpmh-field-20261207/stock-rpmh-command-database.txt)。只模拟这一组互连及请求，其他提供者的同步视为已到达。没有仿真芯片、电气状态、实际耗时或并发竞争。

| 改变的条件 | 实际生成的命令和含义 |
| --- | --- |
| C 在同步时两路空闲，D 关闭保护 | 两者输出一致。初始 MM0 为 `6fffffff`、MM1 为 `60000001`，同步后依次为 `40000000`、`40000000`，随后显示请求 `600001df`，与失败记录的关键命令吻合。 |
| C 已有显示需求，或仅有视频需求 | 已有需求的那一路维持有效，另一条仍撤回。说明改变交接顺序足以在软件中消除相应空窗。 |
| D 开保护，显示在期限内接管 | 空闲时先保留 `60004001` 和 `60000001`。有正常显示请求后 MM0 回到 `600001df`。到期只撤 MM1，与实机释放掩码 `0x2` 一致。 |
| D 保护先于接管到期，或先于同步到期 | 两路仍可归零。若由计时任务一起撤回，首条是 `00000000`，末条才有提交位。不能按原始字面值误判。 |
| 保护结束后显示真正空闲再恢复 | MM0 可再次从零申请同样带宽。回放只证明能重新产生这组命令。是否失去回执仍需实机证据。 |
| D 同步阶段人为注入一次 MM0 超时 | 下层报错，通用同步函数仍将初始值清空并保持「已同步」。因此同步完成标志无法证明硬件接受了每条请求。C 当次两次撤销均收到回执，这项隐患不能解释那两次撤销。 |

[保护实现](../patches/salami-mm-boot-continuity.patch#L66)只在规定时间内改写空闲的活动态请求。到期只撤它保过且仍空闲的资源。若撤回本身失败，代码会警告，不能仅凭到期推断硬件已回到正常省电状态。

### 排除一个容易误读的线索

[本机档位数据](../build/rpmh-field-20261207/stock-rpmh-command-database.txt#L25)经内核 `rpmhpd` 函数解析为 0、64、128、192、256、384。下标 5 对应表内最高的 TURBO。[36 组档位切换回放](../build/phb110-mm-research-20261213/power.log)显示在对端关闭、完成同步的模型里，只有升档要求同步回执。维持 5 也会产生 `rr=0`，预同步或另一方持有高档均可产生这种结果。因此「最后一次软件请求把 MMCX 降低」的解释与记录不符。实际电压、期间有无其他低档请求、电源域切换和固件状态仍然未知。

## 2　启动保护的证据有多强

- [构建差异核对](../build/phb110-mm-research-20261213/audit.log)显示，C 到 D 归档的内核源码补丁只有 `bcm-voter.c` 变化，配置只多 `icc_bcm_voter.salami_mm_boot_floor=1`。设备树、模块摘要清单、符号表和 `userdata-root.sh` 相同。D 与本次内置版的内核补丁和配置一致，启动脚本有变化。未把不同轮次的根文件系统和运行负载视为完全等价。
- 在后续 Iris 规则组合前，[D 第一次](../build/regression-20261212/mm-pair-d-live/first.log)和[第二次](../build/regression-20261212/mm-pair-d-live2/first.log)均记录 DSI 启用并进入登录页。两次样本太少，无法排除随机性。[第三次](../build/regression-20261212/mm-pair-d-live3/observer.log)只有引导端记录，缺少可验证的新启动结果，既不算通过，也不归为同一故障。
- 当前 `cf08fba5…` 的[19 次存档](../build/phb110-boot-review-20261213/boot-checks.csv)中，16 次临时启动、3 次内置。复核每轮 `after.log` 和 `hardware.log`，均为掩码 2，未见四类超时或释放失败标记。它们是节选。熄屏时 MDSS 仍活跃，Iris 活动时间为零。其他 D-Iris4 试验中，[释放时](../build/regression-20261212/mm-pair-d-iris4-live/release.log)视频活动为 0，随后有[登录](../build/regression-20261212/mm-pair-d-iris4-live/session-change.log)和[1653 毫秒活动、一次中断](../build/regression-20261212/mm-pair-d-iris4-live/post-login.log)。提示保护结束后也能有视频活动，尚未证明实际硬编解码持续工作。

## 3　确认了两处独立的剩余风险

**显示恢复会漏报失败。** [当前显示补丁](../patches/salami-mdss-dsi-boot-fix.patch#L335)只在 KMS 就绪前检查带宽错误。用归档模块的实际函数分别给显示数据路径和寄存器路径注入 `-110`，并假设后续时钟开启会成功。[15 组测试](../build/phb110-mm-research-20261213/power.log)得到下表。读取寄存器使用计数桩，未访问真机。

| 经过的回调 | 两种失败各自的结果 |
| --- | --- |
| 初始恢复 | 返回 -110，不开时钟，不尝试读寄存器。第二条路径失败会尝试撤回第一条。 |
| KMS 就绪后运行时恢复，或设备仍活跃时经过整机睡眠恢复回调 | 均继续开时钟，尝试读寄存器，返回 0。 |
| 整机挂起需撤回带宽 | 即使撤回失败也返回 0。 |
| 已处在运行时挂起状态，经过整机恢复回调 | 会跳过本次操作。 |

[当前配置](../build/mm-recovery-20261213/mm1/kernel.config)启用了 PM_SLEEP 和 SUSPEND。[日常自动挂起关闭](status.md#L17)，现有熄屏测试未覆盖上述过程。这个可复现的软件错误值得单独修复，但没有证据表明 19 轮里发生了这类失败。要检查恢复调用方、回滚失败和后续重试，避免驱动持有错误状态后继续访问硬件。

**显示故障会拒绝其他设备的带宽请求。** 按启动标识和内核序号去重，C 这次采集中仅有一次明确的 MM 卡住和一次发送错误。72.160 到 231.847 秒间却有 158609 条含 `-110` 的记录，CPU 占 154636 条。其中两种报错各 77318 条。大量记录来自同一故障后的快速拒绝，不能按日志条数计算硬件超时次数。

[在途保护](../patches/salami-rpmh-mm-stall-guard.patch#L67)会在真正完成中断前保留整批资源。[提交前检查](../patches/salami-rpmh-bcm-stall-preflight.patch)会提前拒绝重叠请求。CPU 的首条带宽路径和显示共享 SH1、SH0。用实际投票代码和地址匹配函数，按设备树连接显示、CPU、内存及视频通路，计算显示请求后把它标为在途卡住。[离线对照结果](../build/phb110-mm-research-20261213/spread.log)如下。

| 设定卡住的请求 | CPU 到缓存 | 缓存到内存 | 视频到内存 |
| --- | --- | --- | --- |
| 现场五项 MC0、SH1、SH0、MM0、ACV | -110 | -110 | -110 |
| 仅显示到缓存段 SH1、SH0、MM0 | -110 | 成功 | -110 |
| 假设故障只占用 MM0 | 成功 | 成功 | 成功 |

第一行的五个地址、顺序、回执标志和 MM0 数据都由回放核对，其他资源的数据按现场值放回。后两行只比较地址重叠，未验证缩短路径后硬件能否工作。各轮模拟回收在途槽位后，三路都能再次申请。**不能据此删除冲突检查或强制回收槽位。** 还须验证跨资源顺序、同一 VCD 的提交边界、可用槽位、部分成功时回滚，以及首次等待期间仍被占用的公共带宽锁。

## 4　原厂参考提供了方向

本地[一加 Android 15 源码来自 .860](../references/oneplus11-android15/README.md#L5)，本机底包是 .831。以下为源码策略，不能当成这台机器原厂运行时的测量。

- [互连表](../references/oneplus11-android15/android_kernel_oneplus_sm8550/drivers/interconnect/qcom/kalama.c#L2138)给普通 MM0 设置早期保活，MM1 用单独的使能位。[同步代码](../references/oneplus11-android15/android_kernel_oneplus_sm8550/drivers/interconnect/qcom/icc-rpmh.c#L570)在同步时清除早期保活。仅移植这个开关，仍可能在显示接手前撤回。
- 更值得借鉴的是[显示初始化](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/opensource/display-drivers/msm/sde/sde_kms.c#L2411)和[画面提交后释放](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/opensource/display-drivers/msm/sde/sde_kms.c#L1670)。符合连续开机画面条件时，原厂保留显示资源，等有关显示已激活、启动画面退出后再[切换配额并释放电源引用](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/opensource/display-drivers/msm/sde/sde_kms.c#L1378)。[电源代码](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/opensource/display-drivers/msm/sde_power_handle.c#L877)也会检查总线请求结果，再继续上电和开时钟。
- [设备树](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi#L217)把普通显示到缓存、缓存到内存、寄存器访问分成三条，还另有[显示专用 RSC 路径](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi#L171)。上节第二行只模拟前一段，说明照搬分段无法单独解决 CPU 被拒的问题。

## 5　下一步按能否分辨原因排序

1. **先统一构建和错误返回。** [前一轮](phb110-boot-review-2026-12-13.md)发现通用构建分支漏了互连错误返回，专用重建保留了。把两条构建路径的相同错误注入列为回归项。再独立处理 KMS 就绪后的失败路径，保留诊断和 UFS 保护。此项能解决错误被吞掉，不会让芯片自动补回缺失的确认。
2. **优先测出撤回的调用方。** [归档配置](../build/mm-recovery-20261213/mm1/kernel.config#L815)没有 KPROBES，[也没有 FTRACE](../build/mm-recovery-20261213/mm1/kernel.config#L11253)。后续可在独立诊断构建加小型环形记录，记录同步入口、节点、原始和保护后的投票、撤回原因、MMCX 和 MM0/MM1 提交与回执、KMS 首次有效提交及视频首次打开。保留故障前最后一段，避免把每次重试都打印出来。先核实是同步、主动关显示还是其他消费者撤回。
3. **再比较按接管事件释放。** 先保持硬件和其余软件一致，分别比较当前组合、只保护 MM0、只保护 MM1。显示以真实带宽请求已成功、有效画面提交已完成为交接条件，提前退出、失败和没有显示任务时保留有界清理。视频可能很久都不用，需单独验证首次按需启动，不能无限期等它打开。若无归零仍失去回执，立即下调这条假设的优先级，改查电源域、控制器和匹配固件。若有归零也能稳定恢复，则继续找导致间歇失败的其他条件。
4. **验收关注实际功能。** 保护退出后测真实视频硬解、显示控制器确实挂起后的恢复、普通桌面重启、断电冷启、跨夜待机、实屏触控、存储和耗电。逐步恢复省电，每次只改一项。确认可以从空闲恢复而不依赖永久保活，或有明确平台约束及验证过的最小规避，才有依据称为工程上解决。

## 复核方法

从 WSL 发行版 `SalamiBuild-Ubuntu` 的仓库根目录运行。要求本地留有两个归档目录和第一轮统计文件，内核基线为 `/opt/salami-build/boot-repro-20261213/port1/kernel`，归档重建为同级工作区的 `rebuild1`。脚本对临时副本应用补丁，使用交叉编译器和 QEMU 用户态执行函数。断言通过表示观察结果与报告一致，包含会漏报错误的案例。

```sh
cd /mnt/c/project/oneplus11-ubuntu
b=build/phb110-mm-research-20261213
for test in audit replay power spread
do
    python3 -Bu "$b/$test.py" || exit 1
done
```

[归档审计](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-mm-research-20261213/audit.py) · [同步回放](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-mm-research-20261213/replay.py)与[测试夹具](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-mm-research-20261213/sync.c) · [档位与显示恢复](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-mm-research-20261213/power.py) · [跨路径冲突](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/phb110-mm-research-20261213/spread.py) · [前一轮逐次验证](../build/phb110-boot-review-20261213/verification.log)
