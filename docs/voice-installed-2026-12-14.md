# PHB110 内置通话音频包

2026 年 12 月 14 日晚，国行一加 11 PHB110，COS15 `PHB110_15.0.0.831(CN01)`，内置 Ubuntu 26.04.1 构建 `phb110-ubuntu-userdata-20261205T050700Z`。本页时间为北京时间。

## 换卡与收发实测

新电信卡在物理槽 1，槽 2 为空。换卡后主卡会话缺失，USIM 为 `detected`。20:42 通过 USB NCM SSH 执行已安装的 `/usr/lib/salami/cellular-runtime initialize-sim`，基带开始使用槽 1，USIM 变为 `ready`。ModemManager 仍报 `sim-missing`，确认空闲后重启该服务。81voltd 自动恢复，IMS 语音可用。ModemManager 的 `primary-sim-slot` 仍指向 2，实际会话依据 QMI UIM 的 Primary GW 判定。热插拔自动恢复仍需处理。

- 20:43:36 通过 ModemManager 单次呼出 `10000`。基带在 1.979 秒进入 `conversation`。接通 5.024 秒后本机挂断，通话列表清空。此时尚未安装通话音频包。[呼叫检查](../build/phb110-voice-sim-20261214-204336/check.txt)
- 20:48:40 发送 `101` 至 `10001`，491 毫秒后成功，20:48:42 收到该短号回复。发送前看到 QMI DSD 的 5G SA 与 n78 射频，未测绑定蜂窝的 HTTPS。[短信检查](../build/phb110-sms-sim-20261214-204840/check.txt)
- 21:18:47 用 ModemManager 向机主指定的普通号码发送一条中文短信。21:18:51 收到号码和消息引用均匹配的送达回执，状态为 0。稍后在 Chatty 历史中只读核对到该对端 21:19:08 的独立来信。本次未在界面验收。结果仅适用于本次新卡和 `1.25.95-1ubuntu1+salami3`。

## 安装和重启

21:47 在现有内核 `7.3.5-salami-phosh-adsp-rpmh-trial` 上安装 `salami-voice 1.0+phb110.20261214`。核对原驱动、拓扑、底包 ADSP 清单、内核 notes 和 [12 月 13 日 boot_a](boot-a-2026-12-13.md) 后，备份原音频模块和拓扑。正常重启前后 boot_a 均为 `cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071`。没有写启动分区、切槽、安装 RAM 测试系统或替换基带服务。Ubuntu 未暴露锁定与槽位字段，最近一次 Fastboot 核验为已解锁、A 槽。

早期服务按内核 notes 和原件摘要筛选，在 udev 枚举前只读绑定四个模块和一份拓扑。原文件在重启时自动解除覆盖。路由服务确认两路通话 PCM 均已枚举后清除启动中标志。若早期复位留下 `/var/lib/salami-voice/pending`，下次启动跳过覆盖。服务不会拨号或录音。唯一一通接通的蜂窝电话默认双麦、外放，保持和挂断时关闭通路。听筒、拨号界面的静音与扬声器切换尚待验证。

21:47:57 正常重启。第 85 秒通过 USB SSH 看到登录进程、MultiMedia5 Playback 和 MultiMedia6 Capture，空闲时均关闭。第 99 秒已注册 IMS，语音、短信可用。拨杆服务首次启动超时，确认无通话后只重试该服务，输入设备恢复。第 237 秒系统为 `running`，复核四个已加载模块的 Build ID 与交叉编译产物相符。登录页实屏未单独确认。

[实机脱敏记录](../build/phb110-ct-audio-20261214-2122/installed-check.txt) · [安装包 SHA-256](../build/phb110-ct-audio-20261214-2122/release/SHA256SUMS) · [本机原件备份](../build/phb110-ct-audio-20261214-2122/stock.tar.gz)

## 来电接听与下行播放

机主自行拨接，按 Calls 本地记录、ModemManager、声卡状态和内核日志核对。运营商按机主描述区分。仅记录状态，未采集通话内容。

| 北京时间 | 方向 | 实际结果 |
| --- | --- | --- |
| 21:53:31、21:55:00 | 一加呼出电信客服 | 两次接通，机主确认听见客服播报。 |
| 21:53:59、21:55:24、22:01:57 | 一加呼出联通测试号码 | 三次均未进入 `active`，通话音频尚未启动。 |
| 21:54:30、21:55:55、22:02:10 | 同一联通号码呼入 | 三次接通都出现 `no RX control link`。机主反馈一加听不到对端。 |
| 22:01:27 | 一加呼出另一个普通号码 | 接通约 20 秒，无上述告警。机主反馈能听到移动对端。 |
| 22:09:55 | 同一联通号码再次呼入，临时修复 | 接通约 21 秒。铃声播放在 0.412 秒后释放，接收连接告警消失。机主确认一加听到对端，对端听不到一加。 |

22:02:11.201 通话播放已经启动，普通播放 PCM 到 22:02:15.733 才关闭。[驱动](../patches/salami-voice-audioreach.patch)在打开通话图时跳过已占用的后端，导致同一次 `GRAPH_OPEN` 中有 `MAILBOX_RX` 却没有 `I2S_SINK`。同一对端修复前后的来电对照支持铃声占用这一解释。此前的普通呼出未接通需分开排查。

22:11:37 经机主授权安装 `salami-voice-handoff 1.0+phb110.20261214`。仅在路由服务内部绑定[更新后的助手](../scripts/salami-voice-audio.py)，原包校验保持通过。助手只向已空闲的内置扬声器发送暂停请求，等普通播放 PCM 释放后再启动通话。用户会话不可用时等自然释放。若其他媒体持续占用超过约 6.5 秒，保留原播放并尝试启动通话，此时仍可能无下行。真机静音数据验证释放耗时 0.129 秒。本次仅重启通话路由服务，尚未复验下次整机启动。

[修复前的三次告警](../build/phb110-ct-audio-20261214-2122/handoff/before.txt) · [释放时序和安装](../build/phb110-ct-audio-20261214-2122/handoff/after.txt) · [补充包摘要](../build/phb110-ct-audio-20261214-2122/handoff/SHA256SUMS)

## 麦克风上行

- 22:09 的双麦通话中，AMIC1/5 和 ADC1/4 均上电，两个 ADC 的音量值分别为 20、0，两个 TX 增益均为 100。
- 22:13:10 联通测试号码再次呼入。保持已装的下行修复，临时给本次通话加 `--mic main --stock-mic-gain`。0.941 秒后普通播放关闭。两个 TX 输入均为 SWR_MIC0，ADC1 开启且有两路输出，ADC4 关闭。ADC1/4 均设为 6，TX_DEC0/1 均设为 84，Voice1 采集为 48 kHz 双通道。机主确认对端仍听不到一加。22:13:22 挂断后恢复混音器，撤销单次覆盖，常驻服务重新核对通过。[主麦对照](../build/phb110-ct-audio-20261214-2122/handoff/main.txt)
- 22:15:34 至 22:15:46 在空闲状态执行 `--loopback --mic main --stock-mic-gain --output earpiece --seconds 10`。Loopback1 两路 PCM 均为 RUNNING，结束后均关闭，控件复原，无蜂窝通话。机主反馈好像没有听到回放，尚未证实回环可听。[本机回环](../build/phb110-ct-audio-20261214-2122/handoff/loopback.txt)

实机 `sdw-master-2-0` 对应 `6ad0000.soundwire`，设备树标记为 RX。有声和无声的电话都出现了这路时钟恢复超时。TX 对应 `6d30000.soundwire`。通话混音控件 `MultiMedia6 Mixer TX_CODEC_DMA_TX_3` 读出 `on,off`，本次编译的 `topology.c` 中连接读写都只看第一项，不能从第二项判定有一路麦克风被静音。

22:16:08 系统为 `running`，路由、准备服务和 ModemManager 均为活动，无通话，所有 PCM 已关闭。随后 USB 和 Wi-Fi SSH 均超时，Windows 暂时看不到 USB NCM 网卡。22:21:49 [USB 恢复](../build/phb110-ct-audio-20261214-2122/handoff/reconnect.txt)，原开机仍在运行，内核、启动镜像、固件和已安装助手摘要均匹配。未再次重启，断连原因未确认。

### 本机麦克风电平

按机主要求在空闲时用机身扬声器依次播放 740、1280、940 Hz，各持续 0.5 秒。每 100 毫秒按声道计算去直流后的 RMS 和三个目标频率的分量，48 kHz、双声道、16 位有符号采样。表内为播放前的中位值、全程最大值和停播后中位值，单位为数字采样幅度。只保留测量值，未保存声音。

| 入口和输入方式 | 播放前 | 最大值 | 停播后 | 三个目标频率相对同频背景的增幅 |
| --- | ---: | ---: | ---: | --- |
| [22:24 PipeWire 默认主麦，左声道](../build/phb110-ct-audio-20261214-2122/handoff/pipewire-mic1.txt) | 288.45 | 943.09 | 301.72 | 39.2 至 44.8 dB |
| [22:26 双麦原厂增益，SWR_MIC1](../build/phb110-ct-audio-20261214-2122/handoff/pipewire-stereo.txt) | 12.16 | 41.55 | 5.17 | 31.8 至 49.5 dB |
| 同上，SWR_MIC0 | 11.98 | 21.47 | 4.43 | 37.1 至 42.1 dB |
| [22:28 ALSA 直读，通话默认双麦增益，SWR_MIC1](../build/phb110-ct-audio-20261214-2122/handoff/explicit-start.txt) | 27.81 | 89.15 | 13.23 | 32.5 至 55.8 dB |
| 同上，SWR_MIC0 | 555.85 | 1186.83 | 335.83 | 34.9 至 46.0 dB |

三轮都按序检出三个测试音，均未见削顶。首次 ALSA 直读每次只请求 4800 帧，低于启动阈值 12000 帧，出现[读取超时](../build/phb110-ct-audio-20261214-2122/handoff/direct-attempt.txt)。在读取前主动执行 `snd_pcm_start` 后通过。常驻通话助手本身已显式启动 PCM。以上都从 MultiMedia3 普通录音路径测量，双麦测试复用了通话的输入映射。声卡驱动的 MultiMedia6 仅控制 DSP 内的语音会话，无法从该 PCM 直接读取传给基带的样本。

### 通话发送静音状态

在已核对的实机上以 root 执行[只读检查](../scripts/probes/observe-salami-voice-tx.py)并加 `--wait 90`，可等待机主发起的测试。脚本不打开声道、不拨号，仅在采集 PCM 活动时读 TX0/1 的 `TX_PATH_CTL` 位 4，取样避开驱动的 100 毫秒启动静音。已用合成寄存器在 [ARM64 QEMU](../build/phb110-ct-audio-20261214-2122/handoff/qemu-tx.txt) 验证解码与缺失值处理。

22:27:09 的回环已启动，检查脚本因传输时字符串被替换而未取样。修正后 22:27:29 补做 [4 秒主麦回环](../build/phb110-ct-audio-20261214-2122/handoff/loopback-gates.txt)，连续三次均为 `TX_AIF1 Capture Switch=on`，DEC0/1 静音位均为 0。regmap 可能返回缓存值，不能据此推断语音已经送达。尚缺实际蜂窝 Voice1 会话的静音读数和 DSP 上行信号证据。22:29:07 [收尾复核](../build/phb110-ct-audio-20261214-2122/handoff/closed.txt)时系统正常、无通话、所有声道关闭，混音器已恢复，只有来电修复常驻。

### 指定来电自动接听和固定语音

22:38:02 经机主明确授权，内置系统仅对指定号码的一次来电自动接听。22:38:03 通话播放和采集均已启动。22:38:04 从一加的 PipeWire 内置扬声器播放约 13 秒的中文合成语音，包含两组数字和词语。22:38:16 播放进程正常退出，22:38:19 自动挂断，单次接听程序退出。22:38:21 所有 PCM 和两只功放均关闭。22:38:46 核对通话列表为空、混音器已恢复、原路由服务运行，已清理手机上的临时语音文件。没有保存现场或通话录音。

机主确认对端接通后全程无声。通话期间双麦采集开关为开，两路 TX 静音位持续为 0，两个功放均开启，普通播放与通话 PCM 同时运行，未见接收连接告警。机主不在一加旁边，机身实际声压未验证。源文件有信号。当前声卡未暴露向蜂窝上行直接写入媒体的接口，[驱动](../patches/salami-voice-audioreach.patch)的通话 PCM 只控制 DSP。普通外放经空气回到麦克风时可能被回声消除处理，本次测试不能确定信号在哪一环消失。后续可用独立声源对照，或在 DSP 处理前后分别测量电平。

[实机时序及声卡控件](../build/phb110-ct-audio-20261214-2122/fixed-source/observed.txt) · [合成语音](../build/phb110-ct-audio-20261214-2122/fixed-source/call.wav) · [源文件电平](../build/phb110-ct-audio-20261214-2122/fixed-source/source-levels.txt) · [单次接听 ARM64 模拟验证](../build/phb110-ct-audio-20261214-2122/fixed-source/qemu-one.txt)

### 单声道和提前启动对照

同一部 PHB110、同一张电信卡和同一联通来电。两次均由机主单独授权只接听当次指定来电，使用同一段本机合成语音，没有录音。下列为内置旧驱动的结果。参照 [giulia-voiced.c](https://github.com/oboev/oneplus-giulia/blob/main/debs/device/giulia-voiced.c) 增加可选的 `--tx-channels 1` 和 `--ringing-call`，后者仅能为指定的单一呼入会话预开声道，等待接听上限为 6 秒。音频助手本身不会接听电话。

| 北京时间 | 实机变化与证据 | 对端听音 |
| --- | --- | --- |
| 22:52:13 至 22:52:30 | 接通后依次启动 RX、TX。保留双麦输入，TX 前端改为 48 kHz 单声道，每周期 960 帧。RX 为双声道，每周期 480 帧。[运行时参数](../build/phb110-voice-tx-20261214-2243/mono-params.txt) · [通话状态](../build/phb110-voice-tx-20261214-2243/mono.txt) | 全程无声 |
| 22:55:47 至 22:56:04 | 同一配置，来电响铃时启动，22:55:47.987 两路均为 RUNNING，控制程序确认后于 22:55:48 发起接听。日志精度不足以认定提前了整整一秒。[时序](../build/phb110-voice-tx-20261214-2243/early/pcms.txt) · [单次接听结果](../build/phb110-voice-tx-20261214-2243/early/result.txt) | 全程无声 |

两次均见 TX 开关打开、DEC0/1 静音位为 0、播放进程成功退出。重复出现的 SoundWire 超时属于前述 RX 总线。22:56:06 所有 PCM 和功放关闭，22:56:25 [确认恢复](../build/phb110-voice-tx-20261214-2243/early/restored.txt)原来的来电处理，无自动接听或临时路由。以上只改变了应用启动顺序和 TX 前端参数。外放是否实际发声、独立人声能否进入语音编码器仍需分别验证。

### VCPM 会话初始化试用包

[SM8550 PAL 源码](https://github.com/AOSPA/android_vendor_qcom_opensource_arpal-lx/blob/uvite-8550/session/src/SessionAlsaVoice.cpp#L764-L893)在打开 RX 和 TX 后发送 VSID 和 TX 设备声道数，再启动两个 PCM。核对本机 COS15 831 的 `libar-pal.so`（SHA-256 `14daccbdd811f7c32ae78272e0af95cda2b5d65c65f458b2753c6f248806fd84`），[静态调用次序](../build/phb110-voice-tx-20261214-2243/pal-order.log)中两个 `pcm_open` 后为两次 `setConfig`，随后为 RX 格式配置和两次 `pcm_start`。这是代码路径对照，未采集原厂实机通话数据。

现有 Linux 驱动在 RX 的 `prepare` 中设置 VSID 并立即启动 DSP 图，到 TX 的 `prepare` 才再次设置 VSID 和发送声道数。改变接听时间不会改变这一顺序。[试用补丁](../patches/salami-voice-session.patch)允许助手在打开 PCM 前声明 `Voice TX Channels`。当双向声道已打开且两张 TX 校准表均注册成功时，在第一张图准备前发送会话参数，对参数块做 8 字节对齐，保留实际参数长度。第二个方向仍校验角色和实际声道数，不重复配置。关闭任一方向即清除会话标志。默认构建不启用补丁。

试用版本 `1.0+phb110.20261214+vcpm1` 与 12 月 13 日内置内核配套。[构建清单](../build/phb110-voice-tx-20261214-2243/vcpm1/SOURCES.txt) · [校验值](../build/phb110-voice-tx-20261214-2243/vcpm1/SHA256SUMS) · [源文件](../build/phb110-voice-tx-20261214-2243/vcpm1/inputs.sha256)

- [原生及 ARM64 命令测试](../build/phb110-voice-tx-20261214-2243/vcpm1/session.log)使用编译目录中的实际驱动函数和模拟 DSP 回应，检查参数顺序、对齐、声道不一致、失败重试、回环和会话清理。[音频助手回归](../build/phb110-voice-tx-20261214-2243/vcpm1/audio-qemu.log)覆盖旧驱动、新控件、铃声释放及挂断恢复。
- [新包两次引导](../build/phb110-voice-tx-20261214-2243/vcpm1/qemu.log)和[一次性试用连续三次引导](../build/phb110-voice-tx-20261214-2243/vcpm1/q-once.log)通过。后者使用已装版本的两个包构造合成根，依次加载试用模块、已安装的通话模块、上次启动未确认时的原始声卡模块。QEMU 直接调用启动脚本并模拟声卡枚举确认，未实测 systemd 时序、真实 DSP 和通话。
- 试用归档默认未激活。经机主确认现场条件并授权后才能写入内置系统并重启。启动前置脚本消耗一次性标志，临时只读绑定模块及助手，保留已装包。确认成功后再重启回原通话包，确认前复位仍按 `pending` 保护跳过覆盖。正常清理时先撤掉 `90-session-once.conf` 并重新加载 systemd，等下次开机解除绑定后再移除试用目录。不会刷写启动分区。实机待核对 `VCPM session accepted before RX prepare`、两个校准表、声卡和 IMS，再用独立人声复测两个方向。

### 23 时一次性启动实测

23:15 经机主明确授权，在无人现场的情况下远程试用一次。设备与原内置系统相同。Ubuntu 没有提供实时解锁和槽位字段，最近的 Fastboot 结果为已解锁、A 槽。重启前后复核设备树、内核 notes、`boot_a` 摘要、COS15 831 基带和 ADSP 固件、内置 ext4 根。未写启动分区，未切槽。下列为北京时间，登录画面没有现场目视确认。

- [部署前检查与重启](../build/phb110-voice-tx-20261214-2243/live/preflight.txt)确认无通话，所有声道关闭，桌面锁定且空闲，无注销阻止项。23:15:11 正常注销完成。校验归档 `7c7a877ab39d0c5c4f1e49154431e90778ebd668f815aae988546b8e7c7d1d00`，将试用目录放入 `/var/lib/salami-voice/session-once`，为原准备服务添加一次性启动前置检查。23:15:29 系统接受正常重启。
- [试用包加载](../build/phb110-voice-tx-20261214-2243/live/activation.txt)在开机第 73 秒恢复 USB SSH，第 79 秒读到活动的 Wayland 登录会话。4 个内核模块的实际 Build ID、通话助手、路由进程所见的助手、原铃声释放选项均正确。声卡 MultiMedia5/6 和 `Voice TX Channels` 已枚举。自动消费 `armed`，清除 `pending`。23:17:35 复核后移除一次性服务配置并重新加载 systemd。只读绑定在本轮开机继续生效，原两个软件包保留，下一次正常启动不会重新叠加试用包。拨杆服务首次启动超时，单独重试后输入设备恢复。
- [蜂窝注册](../build/phb110-voice-tx-20261214-2243/live/ims.txt)开机第 164 秒 IMS 仍未注册，IMS 数据会话未激活。81voltd 报 `call-already-present`，普通 LTE 数据已连接。23:18:55 再次核对无通话，只重启 81voltd，23:19:04 恢复注册，语音和短信均为可用。ModemManager 进程未变，原数据连接保留。23:19:32 再查 IMS 数据会话处于活动状态。本轮自动注册未通过，重试后恢复。Wi-Fi 在登录会话等待认证，网络就绪服务超时。未改动网络配置。

再次开机后可在确认试用绑定已解除时清理留存的试用目录。

### 试用包首次来电

23:21:47 [复核](../build/phb110-voice-tx-20261214-2243/live/ready.txt)通话服务、固件、已加载模块与语音注册。经机主单独授权，复用同一份合成语音。此时内置扬声器属于登录会话，按该会话的权限播放，未登录机主桌面。[ARM64 模拟验证](../build/phb110-voice-tx-20261214-2243/live/qemu-answer.txt)覆盖来电匹配和失败挂断。

- 23:24:13 只接听指定来电，沿用新驱动默认双通道，未启用单声道或提前接听试验。23:24:14 内核输出 `VCPM session accepted before RX prepare, TX 2 ch, 2 tables`，接着两路 PCM 启动。[通话中采样](../build/phb110-voice-tx-20261214-2243/live/during.txt)的声道枚举为 2，媒体、通话播放与通话采集均处于 RUNNING。
- 23:24:15 至 23:24:27 [固定语音播放](../build/phb110-voice-tx-20261214-2243/live/call.txt)耗时 12.13 秒，进程退出码为 0。采集中两个功放均为开，两个 TX 静音位均为 0。23:24:30 挂断并解除自动接听。23:24:38 [收尾复核](../build/phb110-voice-tx-20261214-2243/live/end.txt)已恢复混音器，所有 PCM、功放关闭，手机上的临时文件已清理，IMS 仍注册。未录音。

- 机主确认对端从接通到挂断仍无声。提前向 VCPM 提交通话参数和两张表没有恢复本次上行。内核确认收到了请求回执，尚未读回实际生效的校准键，无法据此推断编码器收到了非零样本。本次无人到场，未确认实际外放或独立人声。

- 23:52 [空闲复核](../build/phb110-voice-tx-20261214-2243/diag1/idle.txt)核对型号、COS15 831 固件、内核、boot_a、启动根和试用绑定。未发现通话，全部 PCM 关闭，已撤销下次试用，未加载新诊断模块。IMS 语音和短信仍可用。Wi-Fi 等待认证，NetworkManager-wait-online 仍失败。没有登录桌面或修改网络。

## 23 时上行对照检查

以下是源码、固件和 QEMU 结果。实机仍使用上文的 vcpm1，尚未做下面的试验。

### 核对实际生效的参数

- [VCPM 接口定义](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/api/vcpm/vcpm_api.h#L530-L570)支持按子图读取 ACTIVE_CAL_KEYS。参照 [cupid-linux 对键值的查询方式](https://github.com/Toemmsen96/cupid-linux/blob/01207d8b2eff58ddcb2037447f58daa741323ccc/scripts/voicecall/voicecall.py)设计[临时只读模块](../scripts/probes/salami-voice-status.c)。加载时不发请求，读文件才通过独立 GPR 端口发固定的 GET_CFG。没有通用发包接口、音频样本、定时器或自动接听。请求超时 300 毫秒即停止后续查询，同步注销端口。
- 只查发送处理 400c、发送流 400d、接收流 400b 的活动键，以及发送链中 41a7、455e、41aa 三处主静音和 Q13 增益。只打印键数、编码类别、采样率、网络类别和控制值或查询错误。按 [Soft Volume 公开实现](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/modules/processing/volume_control/capi/soft_vol/src/capi_soft_vol.cpp#L439-L477)，8192 对应单位增益，主静音为 0 只表明没有全部静音。没有数据、返回错误和静音须分开判读。按 [SPF 分配回包的实现](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/spf/utils/cmn/src/spf_svc_calib.c)兼容返回完整预留区和缩短参数长度。COS15 的实际支持程度须由回包确认。
- [读取助手](../scripts/probes/observe-phb110-voice-status.py)限制在匹配的试用环境，前后核对同一通唯一活动电话、Voice1、两个 PCM 在运行和声道数。没有使用号码。下一步在另行同意的通话中先测当前配置。实机按项目流程复核身份、启动状态和文件摘要，空闲时从临时目录加载模块，接通稳定后用助手读一次，结束后卸载模块并清除临时文件。不要直接轮询 debugfs。此次试用仍在时无需重启即可查参数。
- 优先复测独立人声。若两张 TX 表的采样率缺失或不一致，先查会话选表。若有静音或增益为零，先定位对应音量模块。若都正常且对端听不到，再试只改编码器出口的版本。即使全部读数正常，也不能证明实际送出了非零语音包。

### 只改编码器出口的对照包

[离线对照](../build/phb110-voice-tx-20261214-2243/diag1/topology.log)从 COS15 831 vendor 的七个 ACDB 文件中筛出符合长度与条数的 APM 模块连接表。每个文件都有编码器 `41ae:1 → 41b0:4` 直接送往 TX 邮箱的连接，分别出现 28 或 32 次。均未发现 Ubuntu 当前的 `41ae:1 → 60c1:2` 和 `60c1:1 → 41b0:4` 两段。这仅表明配置差异，不能确定原厂通话具体选择了哪张图，也未证明中间的调试模块会截断数据。当前发送图没有 41a0 的原厂 SMECNS 和相邻 41a4，缺少证据将静音归因于回声消除。

[两张校准表](../config/salami-voice-firmware.sha256)各含 AMR、EVRC、EVS 三类和 8、16、32、48 kHz 四档的 12 组键。四个采样率转换模块的各档输出均为对应频率、16 位、单声道。三个音量模块的静态主增益均为 8192，41aa 主静音为 0，另两处未显式指定。两张表均未引用 60c1。

[转换脚本](../scripts/peripherals/phb110-voice-direct-encoder.py)仅接受校验过的原拓扑。移除 stream5.tap_enc，将编码器出口接到邮箱输入端口 4，同步更新 DAPM 路由和计数。[回归测试](../scripts/probes/test-phb110-voice-topology.py)用 alsatplg 独立解码并比对全文，确认其他控件、端口和连线不变。输出为 40952 字节，SHA-256 为 `0259946a4e25567ecf588ac86f5d4d8e22d7bb32c505a45ed12a9274af862de5`。仅在单次试用打包时启用。未改动原 deb、固件基线或手机。

- [输入和构建](../build/phb110-voice-tx-20261214-2243/diag1/SOURCES.txt) · [输出摘要](../build/phb110-voice-tx-20261214-2243/diag1/SHA256SUMS) · [模块编译](../build/phb110-voice-tx-20261214-2243/diag1/m2.log)
- [本机和 ARM64 模拟回包](../build/phb110-voice-tx-20261214-2243/diag1/wire2.log)覆盖 9 个查询、报错、截断、重复回包、超时后回包和端口释放。[通话路由回归](../build/phb110-voice-tx-20261214-2243/diag1/regression.log)含 ARM64 Python 和 libasound 空设备。
- [直连版 QEMU](../build/phb110-voice-tx-20261214-2243/diag1/q2.log)和[默认版 QEMU](../build/phb110-voice-tx-20261214-2243/diag1/q3.log)各跑三次启动，均通过单次试用、恢复已装包、遗留标志回退、写入范围和非 Salami 拒载诊断模块检查。QEMU 没有真实 ADSP，未验证上行或真机回包。

重建时沿用下节的环境及 vcpm1 两个 deb。对照包的试用目录与当前绑定同名，不可在现机仍绑定时覆盖。若后续决定上机，需另行安排重启和回退。

```bash
set -euo pipefail
diag=$(mktemp -d /opt/salami-build/voice-diag.XXXXXXXX)
bash scripts/peripherals/build-phb110-voice-status.sh "$base" "$diag/mod"
python3 -B scripts/probes/test-phb110-voice-status.py
SALAMI_VOICE_DIRECT_ENCODER=1 bash scripts/peripherals/package-voice-session-once.sh \
    "$deb" "$out/handoff/salami-voice-handoff_arm64.deb" "$diag/direct"
python3 -B scripts/probes/test-phb110-voice-topology.py \
    "$out/kit/firmware" "$diag/direct/session-once/voice/salamisnd-tplg.bin" "$vendor/etc/acdbdata"
SALAMI_QEMU_VOICE_STATUS="$diag/mod/salami-voice-status.ko" \
    python3 -B scripts/probes/test-phb110-voice-boot.py "$base" "$result" "$installed" \
    "$stock_root" "$diag/qemu" "$installed_handoff" "$diag/direct/session-once.tar.gz"
```

### 外放与直接送入上行

12 月 15 日根据以下对照另做了[数字测试音试用包](voice-uplink-2026-12-15.md)，尚未上机。

[原厂通话播放检查](../scripts/probes/check-phb110-incall-music.py)分别读 COS15 831 的默认、sku_kalama、sku_kalama_qssi 音频策略，确认三者均将 `incall_music_uplink` 接到 `Telephony Tx`，声明 16 位双声道和 8、16、48 kHz。按 usecaseKvManager.xml 中 `PAL_STREAM_VOICE_CALL_MUSIC` 的键值 `a1000000=a1000013` 解析图索引，七份 ACDB 的子图 b00000d6 都能从共享内存写入端 458e 走到 458b 的输入 2。各自的上游模块和端口有差别。[七份配置与 Ubuntu 对照](../build/phb110-voice-tx-20261214-2243/diag1/music.log) · [ACDB 表布局参考](https://github.com/Toemmsen96/cupid-linux/blob/01207d8b2eff58ddcb2037447f58daa741323ccc/scripts/acdb/acdb.py)

当前 Ubuntu 保留了 458b，缺少上述写入端和到 458b 的输入连接。按 [Priority Sync 端口定义](https://github.com/AudioReach/audioreach-engine/blob/d416046c2acc858400adcc605b86954c63c34cae/fwk/spf/modules/priority_sync/api/priority_sync_api.h)，麦克风路径的 455e 进入 458c 主输入 2，458b 进入辅助输入 4。两个输出再交给 458d 混音。缺的是独立播放支路，不能据此认定它导致麦克风失声。此前普通播放器只能经扬声器和空气把声音送给麦克风。若要绕过麦克风做数字对照，还需单独适配写入端和通话期间的连接与释放。上述编码器出口对照包没有加入该功能。

```bash
python3 -B scripts/probes/check-phb110-incall-music.py "$vendor/etc" "$out/kit/firmware/salamisnd-tplg.bin"
```

## 重建和验证

在 Linux 文件系统使用 [原内核构建](boot-a-2026-12-13.md#精确重建)的 `base` 和 `result`。使用同版交叉编译器，`alsa_root` 为原 ARM64 Phosh 构建的 rootfs，包含 Ubuntu 的 amixer 和 alsactl。`stock_root` 提供原版声卡拓扑。部署前单独核查原机 ADSP 文件和校验清单，清单 SHA-256 为 `97e92fe1bc28926c19419061d0932aa71a5ea264e739b39c0618cbad45ec36ab`。含固件的包留在本机。

```bash
set -euo pipefail
out=$(mktemp -d /opt/salami-build/voice-installed.XXXXXXXX)
bash scripts/peripherals/build-phb110-voice-modules.sh "$base" "$result" "$out/modules"
bash scripts/peripherals/package-phb110-voice.sh "$out/modules" "$alsa_root" "$out/kit"
bash scripts/peripherals/package-voice-handoff.sh "$out/handoff"
python3 -B scripts/probes/test-salami-voice-handoff.py
python3 -B scripts/probes/test-phb110-voice-boot.py "$base" "$result" \
    "$out/kit/salami-voice_arm64.deb" "$stock_root" "$out/qemu"
```

QEMU 使用现机内核与合成根两次引导，检查新旧模块加载、遗留标志回退和写入范围。独立 D-Bus 及 ARM64 测试覆盖接通、保持、进程退出和混音器恢复。QEMU 没有验证实机 DSP 音频。[引导](../build/phb110-ct-audio-20261214-2122/qa1.log) · [路由](../build/phb110-ct-audio-20261214-2122/router-test.log) · [音频助手](../build/phb110-ct-audio-20261214-2122/audio-test.log)

补充包的 ARM64 用户态 QEMU 回归覆盖空闲扬声器筛选、释放、挂断、超时、SIGTERM、主麦映射及混音器恢复。原基础包封装于来电修复前，当前源码重建的基础助手已包含受环境变量控制的等待逻辑，仍需补充包启用。[切换测试](../build/phb110-ct-audio-20261214-2122/handoff/qemu-handoff.txt) · [主麦与恢复](../build/phb110-ct-audio-20261214-2122/handoff/qemu-main.txt)

重建会话试用版时使用新目录。下面的 `installed` 和 `installed_handoff` 为 21:47 和 22:11 部署的本地原包。完整 Phosh 构建另需同时设置 `SALAMI_VOICE_AUDIO=1` 和 `SALAMI_VOICE_SESSION_TRIAL=1`，本轮仅构建内置内核配套模块。

```bash
set -euo pipefail
out=$(mktemp -d /opt/salami-build/voice-vcpm.XXXXXXXX)
SALAMI_VOICE_SESSION_TRIAL=1 bash scripts/peripherals/build-phb110-voice-modules.sh "$base" "$result" "$out/modules"
python3 -B scripts/probes/test-phb110-voice-session.py "$out/modules/kernel-upper/sound/soc/qcom/qdsp6"
python3 -B scripts/probes/test-salami-voice-duplex.py
bash scripts/peripherals/package-phb110-voice.sh "$out/modules" "$alsa_root" "$out/kit"
deb=$out/kit/salami-voice_arm64.deb
bash scripts/peripherals/package-voice-handoff.sh "$out/handoff" "$deb"
bash scripts/peripherals/package-voice-session-once.sh "$deb" "$out/handoff/salami-voice-handoff_arm64.deb" "$out/once"
python3 -B scripts/probes/test-phb110-voice-boot.py "$base" "$result" "$deb" "$stock_root" "$out/qemu"
python3 -B scripts/probes/test-phb110-voice-boot.py "$base" "$result" "$installed" "$stock_root" "$out/q-once" \
    "$installed_handoff" "$out/once/session-once.tar.gz"
```

## 回退

单独撤销来电修复时，保持通话空闲，依次执行 `sudo dpkg --remove salami-voice-handoff`、`sudo systemctl daemon-reload`、`sudo systemctl restart salami-voice-router.service`。完整回退前先撤销这个补充包。

保持通话空闲，执行 `sudo systemctl disable salami-voice-router.service salami-voice-prepare.service`。按现场流程正常重启，确认 `/run/salami-voice-ready` 不存在，原声卡只剩 MultiMedia1/2/3。再执行 `sudo dpkg --remove salami-voice`。若因早期中断留下空的 `/var/lib/salami-voice/pending`，复查原因后可用 `rmdir` 移除空目录。不要在通话中卸载驱动或停止服务。
