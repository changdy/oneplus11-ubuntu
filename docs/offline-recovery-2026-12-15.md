# PHB110 失联和音频故障的离线复核

2026-12-15，目标为国行 PHB110（22811），COS15 `PHB110_15.0.0.831(CN01)`、Ubuntu 26.04.1 ARM64 和 Linux 7.3.5。延续[上轮启动与备份保护](boot-guards-2026-12-15.md)和[二次审查编号](../build/review-20261215-phb110/recheck/README.md)。本轮只用电脑上的源码、归档、模拟设备和合成根文件系统。没有连接、查询、拨打、唤醒或重启手机，没有改变内置系统、槽位、回退组或默认启动镜像。

**仍不建议无人值守上机。** 最直接的失联风险是 USB 角色初始化中断后无法重新建立连接。NCM 两项影响发送时机，只存在于带忙重试补丁的试验版本。音频错误可导致通话无声或后续会话不可用。现有证据不足以把任何一项认定为 [12 月 14 日返回内置系统时连接异常](ambient-light.md#回到内置系统时连接异常)的原因。不能用 QEMU 通过来保证真机不会死机，也不能依赖 initramfs 的计时器救回早期内核卡死。

## 九项复核与修复

| 编号 | 复现和影响 | 候选行为与离线验证 |
| --- | --- | --- |
| 14 | eUSB2 某次写时钟位失败仍可能返回成功。调参失败时，时钟和角色缓存可能不一致。 | [角色切换补丁](../patches/salami-usb-role-rollback.patch)核对两个时钟位和五项调参，失败后回滚并读回。回滚不完整时报错并将角色标为未知。Salami 动态角色路径遇到 PHY、复位或控制器初始化失败，避免将未启动的角色当成已就绪。覆盖 42 组读写错误、回滚失败、运行时电源管理错误及再次请求同一角色。 |
| 7 | NCM 旧回调可能在发送路径换包后覆盖新定时器。 | [NCM 补丁](../patches/salami-usb-ncm-retry-order.patch)在更换或断开时使旧回调失效。调用网络发送函数前释放定时器锁，返回后复核。旧回调返回忙和旧回调拿到请求两种交错都不会提前发送或延后新包。 |
| 13 | 旧包重试 8 次后，新包首次遇忙也等待 76.8 毫秒。 | 新包独立计数，首次忙重排回到 0.3 毫秒。验证队列深度 1 到 64、退避上限、断开、分配失败及发送内容。两个时间均为程序设定值，实测 USB 时延和吞吐待验。 |
| 3 | DSP 对 GRAPH_OPEN 无应答，调用方仍会拿到可复用的图。 | [音频图保护](../patches/salami-voice-graph-guard.patch)向上传递错误，清除合并打开的前后端两个 ID。8 个并发打开者只发出一次 OPEN，失败时均拿不到有效句柄。 |
| 4 | STOP 超时后提前清零引用，重新准备仍继续配置和 START。 | 最后一次停止确认后才清零。通话、普通 PCM 和 LPASS 后端均在停止失败时返回。模拟了 PREPARE、START 和 STOP 超时，共享引用正常增减也通过。 |
| 10 | 关闭失败仍报告成功，下一次可直接重开。 | [普通和配对会话](../patches/salami-voice-graph-close.patch)与[数字音源试验](../patches/salami-voice-graph-close-tx.patch)在回收前等待 GPR 回调结束。前端或后端 CLOSE 失败均阻止同一 APM 实例重开。 |
| 11 | 第二张校准表被拒绝，撤销第一张超时，下一通仍提交两次注册。 | [校准保护](../patches/salami-voice-cal-guard.patch)在撤销或解除映射失败后保留 DSP 可能仍持有的内存，拒绝后续注册。覆盖 8 组正常和错误路径，包括明确拒绝且完整回滚后允许再试。 |
| 12 | 首次格式配置失败后关闭时遗漏描述符。第一版修补还会在变更缓冲区参数后复用旧描述符。 | 播放、录音均验证直接关闭和重新准备。由 4 段、每段 1920 字节改为 6 段、每段 960 字节时会重新分配，最后关闭不遗留数组。 |
| 5 | 同一通话重扫后，已退出的音频助手仍被保留。 | [路由监控](../scripts/observe-salami-outgoing-call.py)在全通话模式每 500 毫秒检查子进程。仅[助手](../scripts/salami-voice-audio.py)在修改混音器前遇锁冲突的退出码 75 可重试，间隔为 1 秒和 2 秒。每次先核对服务所有者、唯一活动通话、启用标志和播放录音端点。退出码 1、信号终止、状态不明均不自动重启。使用真实本地子进程、文件锁、模拟总线和 13 组取消条件。 |

## 系统级 QEMU

共 19 个不同用例，重跑不重复计数。完整输出见[本机验证索引](../build/phb110-offline-reliability-20261215/README.md)。WSL 输出根为 `/opt/salami-build/phb110-offline-reliability-20261215`，仅本机留存。所有磁盘均为 QEMU 试验盘。

| 组合 | 用例 | 结果 |
| --- | --- | --- |
| `usb-boot1` | 6 | 六盘合成根连续启动两次。错误 GPT、根标记不符、init 为目录和空文件四组拒绝。核对写入范围、内核身份、显示和视频模块及诊断 USB 助手。 |
| `standard-v2`、`session-v2`、`txdrift-v2` | 6 | 对应标准、配对会话及 txsrc3 加 drift1。每套在 12 月 13 日基线内核上加载，再模拟上次未确认的下次启动，恢复原驱动。 |
| `router2` | 3 | 将上行包 `1.0+phb110.20261215+retry1` 与留档的基础包和来电交接包组合，验证单次试用、普通加载和回退。模拟机正确拒绝只支持真机的格式模块。 |
| USB 内核配错通话包 | 4 | 旧基础包及三套带 `+recovery1` 的音频包均因内核身份不符，在挂载和建立待确认标记前拒绝。其余底层文件校验通过。 |

USB 候选使用上一轮 `trial2` 的启动保护，包含第 15 项中继器初始化清理，未合并 F1.1 显示试验。配置、DTB、initramfs、显示与视频模块均与 `trial2` 一致，内核导出符号核对通过。新 `usb-boot1/guard-trial/boot.img` 的 SHA-256 为 `28e7a5d98997655989e4c2ae5d7116c4318343cea75a0c21af11d67b49ccbcb9`。该镜像只供离线验证。旧内置回退组、此前的 `guard-trial` 和 F1.1 + NCM 的摘要均未变化。

## 复验入口与限制

后续[整合试验](usb-voice-2026-12-15.md)已分别生成两个 USB 内核的配套包，保留旧包拒绝非配套内核的行为。下列分项验证仍对应本轮原始产物。

- USB 先用[对象编译](../scripts/probes/build-phb110-usb-recovery.sh)和[独立链接](../scripts/probes/link-phb110-usb-recovery.sh)，通过[固定编译器](../scripts/probes/with-phb110-gcc.sh)运行。用链接目录的 `kernel-upper` 跑 [NCM](../scripts/probes/test-phb110-ncm-retry.py) 和[角色故障注入](../scripts/probes/test-phb110-usb-roles.py)，再用[系统启动脚本](../scripts/probes/test-phb110-lab-boot.py)的 `GUARD` 和 `--extra` 验证。真实寄存器、线缆、控制器和并发时序仍待实机验证。角色回滚失败时不能保证硬件恢复，重试仍需新的角色请求。
- [音频模块构建](../scripts/peripherals/build-phb110-voice-modules.sh)仅在 `SALAMI_VOICE_RECOVERY_TRIAL=1` 时加入内核修补。用[实际构建源码提取的函数](../scripts/probes/test-phb110-voice-recovery.py)跑本机和 ARM64 模拟，再由[通话启动脚本](../scripts/probes/test-phb110-voice-boot.py)验证加载、回退和 `--reject-unpaired`。状态不明时，当前 APM 实例会拒绝新的音频图，普通音频也可能中断，未确认释放的校准内存会保留。未实现自动复位或重新上电。
- [助手测试](../scripts/probes/test-salami-voice-retry.py)可直接读取解包后的 `usr/lib/salami/voice-uplink`。就绪标记和 PCM 端点只能验证软件前提，不能证明 DSP 已响应。异常退出后可能需要等到下一通。一次性外呼试验不启用自动重试。
- 未验证实屏、真实 USB 断连恢复、休眠唤醒、通话听感或真实 DSP。现场具备按键恢复条件后，先确认原系统的启动身份和上轮日志。两套内核和通话包的校验必须保留，避免混用。
