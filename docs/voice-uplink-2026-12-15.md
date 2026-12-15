# 一加 11 通话上行排查（2026 年 12 月 15 日）

## 当前结论

**09:46 已将[按通话采样率设置发送格式](#集成到内置通话服务)装入 Ubuntu。** 09:47 由常规服务处理电信客服外呼，主麦与回声参考均匹配基带要求的 8 kHz 单声道。挂断后所有声道关闭。未启用自动接听、录音或测试音。仍需用普通号码确认双方能听清对方讲话。

09:27 [指定普通号码回拨](#按通话采样率设置发送格式)，机主确认听到三声升调音，疑似还听到环境声。那通电话用了独立的数字音源，09:27:42 已退出一次性接听并恢复原服务。两轮实测均在 08:33 启动的 txsrc3 上进行。服务修补会保留，txsrc3 会在下次重启时退出。重启后与 12 月 14 日驱动组合的通话效果待验。

PHB110，COS15 `PHB110_15.0.0.831(CN01)`，Ubuntu 26.04.1，内核 `7.3.5-salami-phosh-adsp-rpmh-trial`。此前普通录音的两路麦克风均能收到测试信号，来电已经能听见对端。对端听不见一加的讲话。[昨晚最后一通](voice-installed-2026-12-14.md#试用包首次来电)使用 vcpm1 和机身外放，仍无声。播放进程成功退出只能证明播放器完成提交。无法确认外放音量、麦克风拾音或蜂窝编码器输入。

北京时间 07:52 通过 USB SSH 只读复核同一轮开机。设备树、内置系统标记、userdata ext4、基带固件、内核 notes、boot_a、通话绑定文件及助手摘要匹配。系统未提供解锁和槽位实时字段，最近的 Fastboot 记录为已解锁、A 槽。vcpm1 仍在运行，无待启动试用，未加载诊断模块，无通话，五路 PCM 全关闭。IMSA 报注册成功、语音和短信可用、IMS 数据会话活动。未观察实屏。

## 08 时通话实测

仍用昨晚的 vcpm1，未启用本页两个候选。通过 USB SSH 复核启动身份，按机主授权在 /run 暂存[只读诊断模块](voice-installed-2026-12-14.md#核对实际生效的参数)，摘要为 `e5f90852d77a79ad6924cdc3e5bcf4fd54f51196ee2a67ccbd09069e13fdb428`。

- 08:06:31 来电振铃，08:06:49 直接结束。未接通，未读参数，模块已卸载。系统仍在 Phrog 登录会话，未目视确认来电画面。
- 经机主改为自动接听，08:08:42 仅接听指定号码一次。08:08:43 双向声道运行，08:08:45 读取一次。08:09:00 自动挂断，随即撤销自动接听、卸载模块、清除临时文件。08:09:10 所有 PCM 关闭，混音器恢复，无通话，IMS 语音和短信可用。[回包](../build/phb110-voice-drift-20261215-0800/live/readout.txt) · [通话状态与清理](../build/phb110-voice-drift-20261215-0800/live/cleanup.txt) · [接听模拟](../build/phb110-voice-drift-20261215-0800/live/qemu.log)
- 机主反馈对端听不到声音，并确认不在一加旁边。这次没播放测试音，也无已知的近端讲话，未录音。单凭这次听感无法评价麦克风。

| 通话中查询对象 | 实机返回 | 能确认的范围 |
| --- | --- | --- |
| 麦克风处理出口 41a7、主路混音前 455e、混音后 41aa | 三处均为 `mute=0`、`gain_q13=8192` | 采样时三处主静音均关闭，主增益为 1。无法据此确认有非零样本通过。 |
| 发送子图 400c、400d | 两次均为 `status=0 error=2` | [AudioReach 错误码](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/ar_osal/api/ar_osal_error.h#L17-L55)中为参数无效。两张表注册有回执，查询未取得生效键。 |
| 接收子图 400b | `status=0 error=19` | 同一错误表中为未找到对象。本次未读到接收采样率。 |

后续[只读模块](../scripts/probes/salami-voice-status.h)另查四处 MFC 的输出格式。按[公开实现](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/modules/cmn/pcm_mf_cnv/capi/pcm_cnv/src/capi_pcm_mf_cnv.cpp#L1518-L1563)处理十字节单声道格式和填充。4197 为主路，4198 为参考，458b 为辅助播放，4288 在音调支路。输出格式与实际编码器输入仍需分别判断。第二版 SHA-256 为 `8f7db28fc9fbbb9df05f6499efce5c1392813c77ebdcb7b4dcc03306058b05c5`，仅[模拟回包](../build/phb110-voice-drift-20261215-0800/mfc1/mfc1-wire.log)和 [QEMU](../build/phb110-voice-drift-20261215-0800/mfc1/qmfc1.log)通过，未加载到手机。

## 如何区分拾音和发送问题

1. 有人在一加旁边时，复测独立人声，有条件再检查 MFC 输出格式。查询出错不能当作增益为零。此项无需重启。
2. 无人在一加旁边时，txsrc3 可把固定测试音交给发送图的辅助输入，保留正常麦克风输入。没有通过机身扬声器播放测试音的步骤。原 txsrc2 的采样率掩码缺失，无法打开测试声道。
3. 若对端听到三个升调音而听不到同时段附近的独立人声，说明共用的混音后路径至少能传输这段信号。优先排查从麦克风到主输入之间的路由和处理。若两者均无声，先查辅助支路是否建立、DSP 是否回报写入完成。即使全部完成，也仍需区分混音、编码、邮箱和蜂窝侧。不要据此直接判断为运营商问题。

## 发送时钟对照包

**仅离线构建和模拟验证，尚未证明与无声有因果关系。** [对照脚本](../scripts/probes/test-phb110-voice-drift.py)按 COS15 831 的 usecaseKvManager.xml 选择 VOICEMMODE1、普通 TX 语音、听筒麦克风、不带自定义选项的处理图。GKVT 和 GKVL 指向子图 b0000039、b000003e、b000003f。用 SCLU、SCDE、SCDO 逐对解析跨子图的连接及端口。七份 ACDB 在此选择下的结果一致。该选择便于与 Linux 中的 4199 对照，原厂运行时可能另选双麦或免提配置。

| 控制链 | 原厂端口 | 当前 vcpm1 |
| --- | --- | --- |
| 设备实例信息 | 43af.80000009 ↔ 41b0.80000005 | 已有，Linux 设备实例为 6090 |
| 采集端时钟偏差 | 4199.c0000001 ↔ 43af.80000004 | 缺失 |
| 基带邮箱时钟偏差 | 4199.c0000003 ↔ 41b0.80000004 | 缺失 |

根据 [AudioReach 控制接口](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/api/modules/imcl_fwk_intent_api.h#L41-L49)，后两项用 `0x080010c2` 传递相对本地计时器的累积时钟偏差，供速率匹配使用。音频数据连接与这两项控制连接分开。原厂部分参考路径对接 CODEC_DMA_SINK，Linux 对接 I2S，未移植该部分控制端口。

[单独的时钟补丁](../patches/salami-voice-drift.patch)仅对已解析出相同端点且包含唯一 4199 的 TX 图增加两条控制连接。没有引入数字测试音或移除编码器日志模块。模块版本 `1.0+phb110.20261214+vcpm1+drift1`。在下文新输出目录的构建命令中保留 `SALAMI_VOICE_SESSION_TRIAL=1`，将 `SALAMI_VOICE_UPLINK_TEST=1` 换成 `SALAMI_VOICE_TX_DRIFT=1`。用以下命令替代数字音源测试，其他打包和引导步骤相同。

```bash
python3 -B scripts/probes/test-phb110-voice-drift.py "$vendor/etc" "$qdsp" \
    "$t/once/session-once/voice/salamisnd-tplg.bin"
```

完成设备实例号替换和单条参数合并后，原生、ARM64 对实际驱动打包函数生成的 168 字节逐字节比对通过。新计数为 3，参数体 148 字节，不计末尾对齐填充。对照 vcpm1，仅 snd-q6apm.ko 变化。试用归档 SHA-256 为 `5a404a031a0d9cf654e7a6eb3dbd76df6d5249cd9ea35e286e32e10d5b8eb8f0`。若获准上机，核对 `PHB110 TX graph requests capture and mailbox drift links` 和 `PHB110 TX GRAPH_OPEN rc 0 status 0`，再用独立人声实测。该回执本身无法证明语音已经送达。

[构建记录](../build/phb110-voice-drift-20261215-0800/SOURCES.txt) · [源码及产物](../build/phb110-voice-drift-20261215-0800/SHA256SUMS) · [ACDB 和驱动测试](../build/phb110-voice-drift-20261215-0800/check.log) · [三次模拟引导](../build/phb110-voice-drift-20261215-0800/q1.log) · [其他版本回归](../build/phb110-voice-drift-20261215-0800/compare.log)

## 单独的数字测试音试用包

第一版 `1.0+phb110.20261214+vcpm1+txsrc1` 仅离线构建和模拟验证。[第二版 txsrc2](#数字测试音第二版实机启动)已在实机单次加载。对应内核、启动镜像、基础包与工具版本见[构建记录](../build/phb110-voice-feed-20261215-0002/SOURCES.txt)。[首版源码摘要](../build/phb110-voice-feed-20261215-0002/inputs.sha256) · [输出摘要](../build/phb110-voice-feed-20261215-0002/SHA256SUMS) · [试用包清单](../build/phb110-voice-feed-20261215-0002/contents.sha256)

- [COS15 策略和七份 ACDB 对照](voice-installed-2026-12-14.md#外放与直接送入上行)给出共享内存入口和汇合点。[拓扑转换](../scripts/peripherals/phb110-voice-test-source.py)从校验过的 Ubuntu 拓扑复制播放前端的三种模块，新建 PCM 3 和子图 4004。路径为 `458e → 4590 → 4591 → 458b:2 → 458c:4`。原麦克风支路经 `455e → 458c:2`。两路输出进入 458d。该试验只复用原厂入口和汇合点，省略原厂中间音量、日志等模块。未动原有编码器出口，禁止同时启用直连编码器试验。
- [驱动补丁](../patches/salami-voice-uplink-test.patch)只在试验构建中添加软件播放设备。该设备使用独立的普通 ALSA 前端，避开 DPCM 对硬件后端的要求。只有同一个有权限的线程打开并启动 Voice1 双向 PCM、VCPM 已配置时才允许打开测试设备。每对通话 PCM 限一次，最多 200 个 10 毫秒周期。声道停用或重开后旧描述符失效。关闭时分别报告排队、完成周期数和错误标志。
- [测试程序](../scripts/probes/phb110-uplink-tones.py)独立于常驻服务，不随包部署。只在另行同意的单次指定来电接通后，代替该次普通助手执行，不能与普通助手争用声卡。要求 `--active-call` 和 `--until-hangup`，核对唯一来电、活动状态、试用标记、拓扑摘要与专用 PCM。程序不会拨号、接听或录音。PCM 为 48 kHz、16 位双声道，左右相同。500、750、1000 Hz 各 400 毫秒，含间隔共 1.92 秒，峰值约 −22 dBFS。预期 92,160 帧和 192 个周期。出现设备错误、通话切换或超时即停止测试，保留正常通话的清理流程。

### 离线验证

| 检查 | 结果及范围 |
| --- | --- |
| [模块构建](../build/phb110-voice-feed-20261215-0002/m2.log)及[原版对照](../build/phb110-voice-feed-20261215-0002/control-test.log) | 关闭数字测试后重建，六个 vcpm1 模块逐字节一致。用旧 deb 重打普通、编码器直连两种试用目录，内容各自与原件一致。 |
| [驱动和拓扑](../build/phb110-voice-feed-20261215-0002/fixture2.log) | alsatplg 解码核对原有流、端口与新增路由。原生和 ARM64 模拟驱动测试覆盖线程、重复打开、暂停、上限、错误回执及旧描述符。 |
| [用户态](../build/phb110-voice-feed-20261215-0002/arm.log) | ARM64 Python、libasound 空设备和模拟 D-Bus 验证音调、部分写入、超时、挂断、来电替换、通话双向启动及铃声释放。空设备立即消费数据，不能验证硬件播放时间。 |
| [连续三次引导](../build/phb110-voice-feed-20261215-0002/q1.log) | QEMU 合成根依次加载试用、已安装、遗留 pending 时的原始声卡模块，核对写入范围和非 Salami 拒载诊断模块。没有真实 ADSP、基带或物理声卡，未验证 PCM 实际枚举、跨图连接和对端听音。 |

### 重建

从仓库根运行，沿用[内置通话包构建环境](voice-installed-2026-12-14.md#重建和验证)，包括原内核使用的交叉编译器和原已装的两个 deb。每次使用新目录。

```bash
set -euo pipefail
t=$(mktemp -d /opt/salami-build/voice-feed.XXXXXXXX)
SALAMI_VOICE_SESSION_TRIAL=1 SALAMI_VOICE_UPLINK_TEST=1 \
    bash scripts/peripherals/build-phb110-voice-modules.sh "$base" "$result" "$t/modules"
bash scripts/peripherals/package-phb110-voice.sh "$t/modules" "$alsa_root" "$t/kit"
deb=$t/kit/salami-voice_arm64.deb
bash scripts/peripherals/package-voice-handoff.sh "$t/handoff" "$deb"
bash scripts/peripherals/package-voice-session-once.sh "$deb" \
    "$t/handoff/salami-voice-handoff_arm64.deb" "$t/once"
qdsp=$t/modules/kernel-upper/sound/soc/qcom/qdsp6
printf '%s\n' 'pcm.null { type null }' > "$t/null.conf"
ALSA_CONFIG_PATH="$t/null.conf" python3 -B scripts/probes/test-phb110-voice-feed.py \
    "$t/kit/firmware/salamisnd-tplg.bin" "$t/once/session-once/voice/salamisnd-tplg.bin" "$qdsp"
python3 -B scripts/probes/test-phb110-voice-session.py "$qdsp"
python3 -B scripts/probes/test-salami-voice-duplex.py
python3 -B scripts/probes/test-salami-voice-handoff.py
bash scripts/peripherals/build-phb110-voice-status.sh "$base" "$t/status"
python3 -B scripts/probes/test-phb110-voice-status.py
SALAMI_QEMU_VOICE_STATUS="$t/status/salami-voice-status.ko" \
    python3 -B scripts/probes/test-phb110-voice-boot.py "$base" "$result" "$installed" \
    "$stock_root" "$t/qemu" "$installed_handoff" "$t/once/session-once.tar.gz"
```

本次拓扑 43,584 字节，SHA-256 为 `27240a538f10964e08ad876964185ceb5436f90d34a764d3b0e0520e94e08dc7`。首版本地试用归档 SHA-256 为 `e51843f474d1665e41952584aa0d6bba3dde9a5ec662e9d4021f3fd6b53fa2ca`。重建后核对当次清单。

### 上机和回退边界

旧试用目录仍被本轮开机只读绑定，不能直接覆盖。为避免多重启一次，打包时可给 package-voice-session-once.sh 设置 `SALAMI_VOICE_NEXT=1`，将新试用独立放入空闲的 session-next。旧 session-once 须确认未激活。新包仅变更试用目录和前置服务路径，数字测试版独立归档 SHA-256 为 `6f788d564867fab544510a3bec3f1e565fc07378feea5f2a1b27ce8720fbe0fb`。[保留旧目录的三次模拟引导](../build/phb110-voice-feed-20261215-0002/next/qnext.log)

新试用需另行授权并安排现场配合。按[单次试用流程](voice-installed-2026-12-14.md#vcpm-会话初始化试用包)检查声卡、校准表、来电释放铃声、IMS 注册和通话服务，数字测试版另查 PCM 3。移除一次性启动配置并确认已消费标志。正常重启回到已装通话包，未确认的启动按 pending 保护回退。全程无需刷写启动分区或切槽。

## 数字测试音第二版实机启动

根据 Linux 的 `snd_pcm_update_state`，排空结束时可用帧数应达到整个缓冲区。原播放指针按已完成周期的末帧编号报告位置，最后一帧可能仍被视作待播放。txsrc2 仅在测试 PCM 上按已成功返回的完整周期计算位置，并在成功提交后计入排队数。原通话仍无应用层样本。

本次构建为 `1.0+phb110.20261214+vcpm1+txsrc2`，输出在 WSL `/opt/salami-build/voice-drift-20261215-r1/feed2`。未合入 drift1。重建时按上文数字测试音步骤，给单次试用打包命令加 `SALAMI_VOICE_NEXT=1`，取拓扑的目录相应改为 `session-next`。[输入](../build/phb110-voice-feed-20261215-0002/txsrc2/inputs.sha256) · [输出](../build/phb110-voice-feed-20261215-0002/txsrc2/SHA256SUMS) · [模拟写回](../build/phb110-voice-feed-20261215-0002/txsrc2/fixture.log) · [三次引导](../build/phb110-voice-feed-20261215-0002/txsrc2/q2.log)

- 机主明确授权无人现场正常重启一次。08:16:37 [部署前](../build/phb110-voice-feed-20261215-0002/txsrc2/live/staged.txt)核对固件、内核、启动根、旧绑定、登录会话和无通话状态。Ubuntu 无实时槽位和解锁字段。使用相同的 boot_a 和 userdata，未切槽或刷分区。将 SHA-256 为 `61786eece0b859f2b5153d6e1016ef22c5495b1aeb9471c34ba5cbde92f1cd2f` 的试用归档放入独立目录，保留 session-once 和已装两个包。08:16:51 [正常重启](../build/phb110-voice-feed-20261215-0002/txsrc2/live/goOut.txt)。
- 第 71 秒 USB SSH 恢复，第 77 秒[核查](../build/phb110-voice-feed-20261215-0002/txsrc2/live/back.txt)四个驱动的实际 Build ID、固件拓扑和助手摘要均匹配，PCM 3、4、5 枚举成功。当时尚未枚举调制解调器，未取得通话状态。第 90 秒已出现一个调制解调器，IMS 尚未注册。确认 armed 已消费，pending 已清除，[撤下启动前置配置](../build/phb110-voice-feed-20261215-0002/txsrc2/live/undrop.txt)并重载 systemd。试用绑定仅保留本次开机。未目视确认登录画面。
- 拨杆服务启动前置步骤超时，单独重试恢复。第 101 秒[确认](../build/phb110-voice-feed-20261215-0002/txsrc2/live/recovery.txt) IMS 自动注册、语音和短信可用。未重启 81voltd 或 ModemManager。
- [ARM64 模拟接听与音频测试](../build/phb110-voice-feed-20261215-0002/txsrc2/live/arm.log)通过后，08:20:20 至 08:23:20 仅等待指定来电。[本轮超时](../build/phb110-voice-feed-20261215-0002/txsrc2/live/feedResult.txt)，未收到来电，未发送音调，不能算作无声复现。08:23:28 [确认恢复](../build/phb110-voice-feed-20261215-0002/txsrc2/live/feedFinish.txt)原通话服务，所有 PCM 关闭，无临时接听程序，IMS 仍注册。尚需确认测试 PCM 能在真实通话中打开、写入完成并由对端听见。
- 08:25:19 [再次核对](../build/phb110-voice-feed-20261215-0002/txsrc2/live/idle-end.txt)从开始等待到此时，ModemManager 的通话状态变化为零。NetworkManager-wait-online.service 失败，IMS 数据、语音、短信仍可用。[一次性入口模拟](../build/phb110-voice-feed-20261215-0002/txsrc2/live/gate-fixture.log)另测了无标记、来电更换、重复启动、早退和写入故障时的清理。保留[实机版本构建信息](../build/phb110-voice-feed-20261215-0002/txsrc2/SOURCES.txt)。
- 08:26:14 自动接听指定来电，08:26:15 通话 PCM 4、5 运行，08:26:16 测试 PCM 3 打开失败。ASoC 返回 `No matching rates`（-22），`TX test queued 0 completed 0 failed 0`。测试音零帧，无法判断蜂窝上行。机主反馈接通无声。08:26:24 自动挂断，撤销自动接听，常规服务恢复，无录音。[接听时序](../build/phb110-voice-feed-20261215-0002/txsrc2/live/secondResult.txt) · [服务与内核日志](../build/phb110-voice-feed-20261215-0002/txsrc2/live/secondEnd.txt)

## 数字测试音第三版

测试 PCM 3 复制了动态播放前端的能力表。其采样率上下限均为 48000，`rates` 却为 0。独立链路经过 Linux 7.3.5 的 `sound/soc/soc-topology.c:set_stream_info`、`sound/soc/soc-pcm.c:snd_soc_runtime_calc_hw`，与 dummy DAI 求交后掩码为零，`soc_hw_sanity_check` 拒绝打开。此前 ALSA null 测试绕过了这一检查。

[拓扑生成器](../scripts/peripherals/phb110-voice-test-source.py)仅将新 PCM 播放能力的 `rates` 改为 `SNDRV_PCM_RATE_48000`。43,584 字节的拓扑只改动偏移 29284 的一个字节，从 0 到 0x80。所有既有 PCM 和图连接不变。复用 feed2 的模块，未合入 drift1。原 txsrc2 重建须用其已归档的源码，当前脚本生成 `1.0+phb110.20261214+vcpm1+txsrc3`，打包用 `SALAMI_VOICE_NEXT=2`，独立目录为 session-rates。[构建信息](../build/phb110-voice-feed-20261215-0002/txsrc3/SOURCES.txt) · [产物校验](../build/phb110-voice-feed-20261215-0002/txsrc3/SHA256SUMS)

在 WSL 的 `/opt/salami-build/voice-drift-20261215-r1/feed3` 验证。[离线测试](../build/phb110-voice-feed-20261215-0002/txsrc3/fixture.log)核对旧版摘要、解码能力、192 个模拟周期、挂断及出错路径。[QEMU 专用模块](../scripts/probes/build-phb110-voice-rates.sh)取试用拓扑的 PCM 3，经 `SALAMI_QEMU_VOICE_RATES` 传给引导测试。使用一加同版内核的真实 ASoC 求交函数和模拟的两个 DAI，复现旧掩码为零，修正后为 0x80、48 kHz 双声道。[试用、已装包、回退三次模拟启动](../build/phb110-voice-feed-20261215-0002/txsrc3/q2.log)通过。该模块仅用于模拟机，未发到一加。

机主授权再正常重启一次。08:33:19 [重启](../build/phb110-voice-feed-20261215-0002/txsrc3/live/goOut3.txt)，73 秒后 USB SSH 恢复。第 77 秒[核对](../build/phb110-voice-feed-20261215-0002/txsrc3/live/back3.txt)固件、内核、boot_a、拓扑、四个模块 Build ID 和声卡，调制解调器尚未枚举。第 81 秒[撤下前置配置](../build/phb110-voice-feed-20261215-0002/txsrc3/live/outdrop3.txt)，已消费 armed，pending 清除，保留两份旧试用和已装包。拨杆服务超时后重试恢复。登录画面没有目视确认，Ubuntu 未提供实时槽位或解锁字段。

### 第三版来电与客服外呼

本轮开机自动注册没有通过。第 81.69 秒 LTE 已连，83.92 秒启动 81voltd，85.20 秒出现 `call-already-present`。第 165 秒 IMS 数据会话仍未激活，基带通话列表为空。只重启 81voltd，保留 ModemManager 进程，第 176 秒 IMS、语音、短信均恢复。NetworkManager-wait-online 仍失败。[两次开机时序](../build/phb110-voice-feed-20261215-0002/txsrc3/live/seq3b.txt) · [重试](../build/phb110-voice-feed-20261215-0002/txsrc3/live/retry3out.txt) · [恢复](../build/phb110-voice-feed-20261215-0002/txsrc3/live/restored3.txt)

| 北京时间 | 实测结果 |
| --- | --- |
| 08:36:32 至 08:40:43 | 经授权等待指定来电，08:40:03 无呼叫，沿用同一次等待。08:40:28 自动接听一次，29 秒双向 PCM 运行。31 秒的单次快照没有读到 PCM 3 运行状态，34 秒内核关闭时记录 `TX test queued 192 completed 192 failed 0`。机主确认对端无声。39 秒自动挂断，43 秒核对无通话，所有 PCM 关闭，撤销临时入口，原服务恢复。[时序](../build/phb110-voice-feed-20261215-0002/txsrc3/live/thirdResult.txt) · [内核回执](../build/phb110-voice-feed-20261215-0002/txsrc3/live/meta3.txt) · [通话与清理](../build/phb110-voice-feed-20261215-0002/txsrc3/live/thirdEnd.txt) |
| 08:43:04 至 08:43:16 | 核对主网 46011（CHN-CT）、IMS 和空闲状态后，通过 ModemManager Voice.CreateCall 仅呼出电信 10000 一次。独立 QMI VOICE 观察器基于 archive/phb110-lab-20261214 的 scripts/probes/watch-salami-call.py。+2.402 秒基带报 conversation，+2.424 秒用户态读到 active，+3.276 秒播放和采集均 RUNNING，测试 PCM 3 保持关闭。接通 5.032 秒后主动挂断，通话数回零。无录音、无按键、无重拨。未听取实际播报，无法确认客服收到一加声音。[拨号和基带状态](../build/phb110-voice-feed-20261215-0002/txsrc3/live/ctout.txt) · [设备恢复](../build/phb110-voice-feed-20261215-0002/txsrc3/live/ctpost.txt) |

08:40 的旧测试程序在通话状态查询返回后发现总耗时超过 3 秒，打印 `Call check timed out`。这个分支不能证明查询本身超时，也无法区分最后一次写入和排空等候。驱动回调只在共享内存写入响应成功时累加完成周期数。192 个回执对应 92,160 帧缓冲区返还，不能证明内容进入编码器或到达对端。

辅助音源进入 458c 的端口 4，主路进入端口 2。[Priority Sync 说明](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/spf/modules/priority_sync/api/priority_sync_api.h#L65-L85)和[缓冲处理](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/spf/modules/priority_sync/capi/src/capi_priority_sync_data_utils.c#L512-L558)显示，默认模式下等待主路数据期间，辅助路缓冲溢出可丢弃旧帧。本机是否发生过丢帧未知。不能从本轮无声排除主麦支路、同步或混音问题。

### 限速和时钟同步对照

08:40 的实测使用[此前的音源](../build/phb110-voice-feed-20261215-0002/txsrc3/phb110-uplink-tones.py)。新版[发送程序](../scripts/probes/phb110-uplink-tones.py)限制提交进度最多超前一个 80 毫秒缓冲区。分别报告写入和排空耗时、状态检查累计和最长时间、PCM 状态及已写帧数。保留三秒总时限、每通一次、切换或结束立即退出。09:12 起实测使用限速程序。

在原数字测试音构建命令中额外设置 `SALAMI_VOICE_TX_DRIFT=with-txsrc3`，保留 `SALAMI_VOICE_SESSION_TRIAL=1 SALAMI_VOICE_UPLINK_TEST=1`。候选为 `1.0+phb110.20261214+vcpm1+txsrc3+drift1`。与当前 txsrc3 相比，拓扑、助手和六个模块中的五个逐字节一致，仅 snd-q6apm.ko 变化。对照七份 COS15 ACDB，原生与 ARM64 生成的控制连接参数均通过[逐字节核对](../build/phb110-voice-feed-20261215-0002/txsrc3-drift1/drift.log)。[源码清单](../build/phb110-voice-feed-20261215-0002/txsrc3-drift1/inputs.sha256) · [构建信息](../build/phb110-voice-feed-20261215-0002/txsrc3-drift1/SOURCES.txt) · [归档](../build/phb110-voice-feed-20261215-0002/txsrc3-drift1/SHA256SUMS)

在引导测试中同时设置 `SALAMI_QEMU_VOICE_RATES` 和 `SALAMI_QEMU_VOICE_LOOP=1`。[模拟机回环](../scripts/probes/test-phb110-voice-loop.py)只用 snd-aloop 软件卡。用 ARM64 Python 3.14、libasound 和配套内核写入 92,160 帧，去掉首尾静音后连续 69,120 帧含两处间隔逐字节吻合。两组均通过试用、回已装包和 pending 回退。[对照组](../build/phb110-voice-feed-20261215-0002/txsrc3-drift1/control-boot.log) · [候选组](../build/phb110-voice-feed-20261215-0002/txsrc3-drift1/q1.log) · [回环耗时](../build/phb110-voice-feed-20261215-0002/txsrc3-drift1/loop.log)

模拟机不含手机 ADSP 和基带。候选包未部署。两份模拟归档均使用 session-rates，禁止覆盖实机正在绑定的同名目录。下述实机通话保留原有时钟连接。

### 发送子图模式的离线对照

按 [COS15 831 参数对照](../scripts/probes/test-phb110-voice-tx-mode.py)，七份 ACDB 中每份匹配 11 个听筒或免提麦克风选择，均缺少 HANDSET quad-mic。共 77 组匹配记录中的发送设备处理和语音流使用模式 1，硬件端点使用模式 2。Ubuntu 原拓扑的三处均为 2。[AudioReach 对模式的定义](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/api/apm/apm_sub_graph_api.h#L106-L136)和[分离容器处理逻辑](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/spf/containers/spl_cntr/core/src/spl_cntr_cmd_handler.c#L32-L124)显示，在未指定帧长时，发送设备处理的默认帧长可能从 1 毫秒变为 5 毫秒。语音流处理可走 20 毫秒分支。未测得手机实际帧长。

用原 txsrc3 两个 deb 和 `SALAMI_VOICE_NEXT=3 SALAMI_VOICE_TX_MODE=1` 离线生成 session-mode。仅修改 400c 和 400d 的 40 处模式声明。QEMU 将按拓扑重建的图、模拟已打开的麦克风后端和回声参考交给同版 snd-q6apm 的打包函数。[实际生成的两个 GRAPH_OPEN 载荷](../build/phb110-voice-feed-20261215-0002/tx-mode/graph-test.log)各 2,552 字节，仅偏移 36 和 92 的模式由 2 变为 1。39 个模块、44 条数据连接不变。未给真实 DSP 发包。此包与后续实机修补相互独立。

[原厂参数](../build/phb110-voice-feed-20261215-0002/tx-mode/profile-test.log) · [封装与负例](../build/phb110-voice-feed-20261215-0002/tx-mode/pack-regression.log) · [对照组](../build/phb110-voice-feed-20261215-0002/tx-mode/q-control-1.log) · [模式组](../build/phb110-voice-feed-20261215-0002/tx-mode/q-mode-1.log) · [离线归档](../build/phb110-voice-feed-20261215-0002/tx-mode/SHA256SUMS)

## 按通话采样率设置发送格式

实机为同一台 PHB110 22811，COS15 831，Ubuntu 26.04.1，12 月 13 日内核、12 月 14 日已装包和 08:33 启动的单次 txsrc3。每次先核对设备树、根系统、基带、内核、boot_a、模块、通话助手、空闲状态和电信 IMS。实时解锁与槽位字段仍未暴露，沿用最近 Fastboot 已解锁、A 槽记录。未重启、未观察屏幕、未部署到内置系统。四通客服测试均为呼出 10000，接通约五秒后主动挂断，无菜单输入。

| 北京时间 | 条件和实测 |
| --- | --- |
| [09:12:31](../build/phb110-voice-feed-20261215-0002/ct-service-1/call.log) | 限速三声测试音，192 周期全部完成。4197 主麦、4198 回声参考、458b 辅助输入均为 48 kHz 双声道，4288 音调支路为 8 kHz 单声道。三处主静音为 0、增益为 8192。尚无基带编码采样率读数。 |
| [09:17:58](../build/phb110-voice-feed-20261215-0002/ct-service-2/call.log) | 保持普通通话流程，PCM 3 始终关闭。QMI VOICE 报 codec 6、8 kHz，主麦和参考仍为 48 kHz 双声道。458b 未接音源时返回无数据，旧版查询在此停止。 |
| [09:22:24](../build/phb110-voice-feed-20261215-0002/mfc-trial-1/call.log) | 通话采集准备前提交四个转换器的 8 kHz 单声道设置。主麦、参考、音调按 8 kHz 单声道工作。辅助音源运行后 458b 仍为 48 kHz 双声道。不能单凭设置成功推断生效。 |
| [09:24:22](../build/phb110-voice-feed-20261215-0002/mfc-trial-2/call.log) | 测试 PCM 完成准备后单独再设一次 458b。四处均回读为 8 kHz、16 位、单声道。92,160 帧耗时 1.874 秒，192 个回执，0 次失败。客服没有提供远端听感。 |
| [09:26:30 至 09:27:19](../build/phb110-voice-feed-20261215-0002/return-1/call.log) | 向指定号码呼出提醒一次，进入振铃。仅自动接听该号码回拨一次。基带报 codec 7、16 kHz。4197、4198、458b 均为 16 kHz、16 位、单声道，4288 仍为 8 kHz 单声道。三处主静音为 0、增益为 8192。测试音 1.871 秒，192 个回执，0 次失败。通话约 10 秒。机主确认听到三个由低到高的短音，另疑似听到环境音。 |

### 证据与实现

- [两份手机校准表的摘要](../build/phb110-voice-feed-20261215-0002/ct-service-1/firmware.log)与构建输入一致。四个 MFC 的采样率键在 8、16、32、48 kHz 各档均指定 16 位单声道。400d 还含无采样率键的默认值。通话中直接查询 VCPM 活动键仍返回错误 2 和 19，不能证明到底选用了哪一行。单独读取 MFC 时，[公开实现](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/modules/cmn/pcm_mf_cnv/capi/pcm_cnv/src/capi_pcm_mf_cnv.cpp#L1518-L1553)返回转换器的输出格式。
- [编码观察器](../scripts/probes/phb110-voice-codec.py)使用独立 QRTR 客户端，按[订阅定义](https://github.com/linux-mobile-broadband/libqmi/blob/main/data/qmi-service-voice.json#L22-L63)及[语音编码事件布局](https://github.com/bcyj/android_tools_leeco_msm8996/blob/master/qmi/services/voice_service_v02.c#L3718-L3737)只取与同一通电话关联的 0x53 指示。0x12 为基带报告的编码采样率。没有关联的事件不能用作配置输入。两次实测分别遇到[窄带和宽带 AMR](https://github.com/bcyj/android_tools_leeco_msm8996/blob/master/qmi/services/voice_service_v02.h#L7425-L7438)，不能固定使用客服的 8 kHz。
- [单次设置模块](../scripts/probes/salami-voice-format.c)由 `SALAMI_VOICE_FORMAT_TRIAL=1` 单独构建，与[只读模块](../scripts/probes/salami-voice-status.c)分开。受控助手在 RX 已准备、TX 尚未准备时用基带报告的采样率设置四处 MFC，参数为 16 位、前中置单声道。物理 PCM 仍保持原双声道。专用音源启用时，在 PCM 3 准备后、首个样本写入前仅设置 458b。普通通话无需此辅助步骤。格式写入只作用于当次已打开的图。限速、格式设置和测试音启动顺序均有变化，尚不能把成功单独归因于其中一项。
- [QEMU 同版内核](../build/phb110-voice-feed-20261215-0002/mfc-trial-2/q-format.log)覆盖拒绝在非目标板加载两个模块、PCM 回环及回退。[原生和 ARM64 回包测试](../build/phb110-voice-feed-20261215-0002/mfc-trial-2/wire.log)覆盖四档采样率、独立辅助输入、拒绝异常采样率、超时、错误回包和释放。[实际回拨格式](../build/phb110-voice-feed-20261215-0002/return-1/compare.log)保留 4288 的差异。它处在独立音调分支，不能用它代表整通电话的采样率。
- [收尾复查](../build/phb110-voice-feed-20261215-0002/return-1/after.log)确认无活动呼叫，所有 PCM 已关闭，原服务恢复，VoLTE 和短信均可用，临时目录和两个模块均已撤销。[源码快照](../build/phb110-voice-feed-20261215-0002/return-1/inputs.sha256) · [构建标识](../build/phb110-voice-feed-20261215-0002/return-1/SOURCES.txt) · [运行程序清单](../build/phb110-voice-feed-20261215-0002/return-1/runtime.sha256) · [验证归档](../build/phb110-voice-feed-20261215-0002/return-1/SHA256SUMS)

## 集成到内置通话服务

PHB110 22811，COS15 831，内置 Ubuntu 26.04.1 `phb110-ubuntu-userdata-20261205T050700Z`，12 月 13 日的内核及启动镜像不变。实机操作前经 USB SSH 复核设备树、内置根、固件、内核 notes、`boot_a`、txsrc3 模块和拓扑。系统没有提供实时解锁、槽位字段，最近一次 Fastboot 为已解锁、A 槽。未重启手机，未观察实屏。

### 服务行为

[独立包](../build/phb110-voice-service-20261215-0934/v1/salami-voice-uplink_arm64.deb) `salami-voice-uplink 1.0+phb110.20261215` 依赖 12 月 14 日的基础包与来电修复。SHA-256 为 `21b0a3d2f5b288c7fd1b535a99666fd70351910c3c1ed1793685424644fd36b5`。[30-uplink.conf](../config/salami-voice-uplink.conf) 替换服务启动命令，保留 `20-handoff.conf` 的铃声释放逻辑。原包文件、驱动、固件均未覆盖。

- [服务入口](../scripts/salami-voice-uplink.py)在空闲时订阅 QMI VOICE 状态和编码事件。按呼叫 ID 和方向关联，只有单通通话进入交谈状态才传递格式。电话保持、结束、出现多路呼叫或丢失匹配时清除候选值。没有可信采样率时沿用当前格式。内核、机型或拓扑不匹配时运行原监听器。
- [监听器](../scripts/observe-salami-outgoing-call.py)通过每次呼叫独立的本地套接字传递呼叫 ID、方向和采样率。[音频助手](../scripts/salami-voice-audio.py)准备好播放、尚未准备采集时复核 ModemManager 实例、唯一活动呼叫及 PCM 状态。匹配后短暂加载并卸载[格式模块](../scripts/probes/salami-voice-format.c)。迟到或改变的速率可在两个声道都运行时处理。物理 PCM 仍为双声道。
- 新服务不会拨号、接听、录音或生成测试音。两次外呼由独立测试程序控制。只读诊断模块仅用于实测，未打入常驻包。

### 模拟与实机验证

构建批次 `voice-service-20261215-r1`。在匹配的 7.3.5 构建树和 GCC 13.3 环境中，以 `SALAMI_VOICE_FORMAT_TRIAL=1` 调用[模块构建脚本](../scripts/peripherals/build-phb110-voice-status.sh)，将产物目录和新输出目录传给[打包脚本](../scripts/peripherals/package-voice-uplink.sh)。排除 GNU Build ID 后，格式模块与成功回拨所用版本逐字节一致。[源码与构建信息](../build/phb110-voice-service-20261215-0934/v1/SOURCES.txt) · [源码快照](../build/phb110-voice-service-20261215-0934/v1/sources.tar.gz) · [归档校验](../build/phb110-voice-service-20261215-0934/SHA256SUMS)

[原生与 ARM64](../build/phb110-voice-service-20261215-0934/v1/uplink1.log)覆盖来电、外呼、速率改变、保持、呼叫替换、方向不符与挂断。[回归](../build/phb110-voice-service-20261215-0934/v1/reg1.log)覆盖 D-Bus、铃声释放、双向 PCM、诊断回包及退出清理。[QEMU](../build/phb110-voice-service-20261215-0934/v1/q1.log)覆盖单次试用、已装驱动、回退三种启动路径下的文件共存和模块检查。虚拟板按预期拒绝加载专用格式和诊断模块。

| 北京时间 | 实机操作 | 实测 |
| --- | --- | --- |
| 09:42 | [内存暂用新包拨 10000](../build/phb110-voice-service-20261215-0934/v1/ram.log) | 接通 5.045 秒，自动设置 8 kHz，挂断后还原原服务。 |
| 09:46 | [安装同一份 deb](../build/phb110-voice-service-20261215-0934/v1/install.log) | 先做 dpkg 预演，安装后比对 6 个文件摘要。只重启通话服务，两项监听均启动。 |
| 09:47 | [已装服务拨 10000](../build/phb110-voice-service-20261215-0934/v1/installed.log) | 接通 5.061 秒，PCM 4 和 5 均运行，PCM 3 全程关闭。挂断后恢复混音器。 |
| 09:47:33 | [收尾复查](../build/phb110-voice-service-20261215-0934/v1/after.log) | 无活动呼叫，所有 PCM 关闭，格式和诊断模块均已卸载。三包共存，服务已启用，自动重启次数为零，IMS 注册、语音与短信可用。 |

两次基带均报告 AMR 窄带。独立回读与校准表比对（[内存版](../build/phb110-voice-service-20261215-0934/v1/compare-ram.log)、[安装版](../build/phb110-voice-service-20261215-0934/v1/compare-installed.log)）均显示 4197 主路、4198 回声参考为 8000 Hz、16 位、单声道。41a7、455e、41aa 均未静音，增益为 1。辅助输入 458b 没有可读格式，VCPM 活动键仍返回错误 2 和 19。[按记录重放](../build/phb110-voice-service-20261215-0934/v1/replay.log)复用合成呼叫 ID，依次匹配外呼 8 kHz、来电 16 kHz、外呼 8 kHz，每次结束均清空。来电使用 09:27 的事件顺序，未再次实拨普通号码。

### 回退和待验项

已保留[基础通话包](../build/phb110-voice-service-20261215-0934/salami-voice_arm64.deb)和[来电修复包](../build/phb110-voice-service-20261215-0934/salami-voice-handoff_arm64.deb)。[独立根目录下的卸载测试](../build/phb110-voice-service-20261215-0934/v1/dpkg2.log)确认移除新增包后，原包文件摘要和链接清单一致。手机保持新包启用。需要回退时，确认没有正在进行或振铃的电话，再执行以下命令。

```sh
sudo dpkg --remove salami-voice-uplink
sudo systemctl daemon-reload
sudo systemctl restart salami-voice-router
systemctl is-active salami-voice-router
```

上述客服通话只验证连接、配置和清理。主麦是否有有效语音到达对端仍待真人核对。下一次在场时，保持测试音和播放器关闭，两机分处不同房间，先用普通号码来电、再从一加呼出。每次接通后双方各说一组临时选择的数字，让对方复述，同时检查铃声释放、延迟、断续和挂断清理。下次正常重启后还需在基础驱动上复测。
