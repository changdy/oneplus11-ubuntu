# COS15 蜂窝数据、通话与短信

**12 月 16 日联合试验后的业务复查**　根据当日机主反馈和试拨、短信会话记录，手机端进入呼出振铃，对端未收到来电。随后一次短信提交返回 QMI 54、RP 127，未收到回信。这两项是回到原系统后的单独观察，未纳入 k1 八项测试。错误码本身无法确定是否欠费。先核实账户和网络状态，再经授权分别复测数据、通话和短信。[验收清单](../TODO.md#手机硬件)

12 月 16 日 15:19 至 15:31，[split1 服务器联合验收](phb110-split-server-2026-12-16.md#手机功能与回退)中，原 split1、临时版、回到原 split1 后的蜂窝绑定 HTTPS 均未通过。临时版和回退后的复查均显示 LTE 注册、有 IPv4 和 IPv6 地址、无活动 NR 频段，能解析的测试目标均超时。Wi-Fi HTTPS 返回 204，IMS 已注册。后续需单独复查电信普通数据承载，不能沿用 12 月 15 日的通过结论。

12 月 15 日下午，[整合版](full-2026-12-15.md)在新电信卡上通过绑定蜂窝接口的 HTTPS。临时启动时为 5G IPv6，两次内置普通重启均先为 LTE IPv4，随后自动转为 5G IPv4。五次均返回 204。三次 5G 检查在请求前后均有 ModemManager、QMI DSD 和活跃 NR 频段证据。以下换卡前的重定向与超时保留为历史记录。

12 月 15 日下午，[开机 IMS 注册修复](phb110-ims-boot-2026-12-15.md)已在当前内置系统部署。已连接普通数据时先多等 6 秒再启动 `81voltd`，若本次服务报 `call-already-present` 且持续未注册，确认通话空闲后至多重试一次。三次普通重启都在首次启动服务后自动注册，包括一次重新搜网。没有实际拨号或收发短信。

12 月 15 日，[上行修补已装入通话服务](voice-uplink-2026-12-15.md#集成到内置通话服务)。早先普通号码回拨时，远端确认听到一加送出的数字测试音。安装后关闭测试音拨电信客服，服务按本次通话自动设置了 8 kHz 单声道，主麦和回声参考回读一致。真人双向听音仍待验。

12 月 14 日晚，[换卡实测和内置通话音频包](voice-installed-2026-12-14.md)记录了新电信卡的主卡会话恢复、中文短信双向收发和实际听音。机主能听到电信客服和一路普通呼出。修复铃声与通话共用扬声器的冲突后，同一联通号码回拨也能听见。对端仍听不到一加的话音。以下下午的呼出与短信失败记录对应换卡前的环境。

12 月 14 日下午，[普通号码四次复测](voice-2026-12-14.md)均在约 18 秒返回 149，电信短号曾接通。HTTP 跳至[电信充值页面](voice-2026-12-14.md#电信联网跳转的实机截图)，蜂窝外网 HTTPS 检查超时。仅凭页面、回铃和结束码无法判定账户状态或拒绝方。IMS 注册、通话接通、双向声音和互联网访问需分别验收。

12 月 14 日 11:42，内置 ModemManager 更新为 [1.25.95-1ubuntu1+salami3](gnss.md)。该版保留 `+salami1` 蜂窝重连修复，加入按需卫星定位，未合入短信试验。安装后已复核蜂窝连接和 IMS 注册。下文的三轮 LTE 重连测试对应 `+salami1`。

12 月 14 日已在内置系统安装 [ModemManager 蜂窝重连崩溃修复包](phb110-cellular-reconnect-2026-12-14.md)。连续三轮 LTE 断开再连接，进程未退出。安装前后经蜂窝接口的 HTTP 都重定向至电信门户，HTTPS 超时。12 月 11 日的短信合并试验包未部署。

此流程沿用国行 PHB110 的 `PHB110_15.0.0.831(CN01)` 原厂基带和当前内置 Ubuntu。12 月 5 日的安装配置曾通过实体 SIM、LTE 上网、WWAN 重连和基带单独重启验收。当前仍需做整机冷启动的蜂窝回归和 5G 实际数据验收。[真机结果](validation.md#12-月-5-日内刷-ubuntu-蜂窝数据复验)

## 固件和 NV 基线

1. 用[原厂 OTA 提取流程](firmware.md#复现提取)重建经手机原厂证书验签的 831 版 `modem.img`。从镜像的 `image/` 取 `modem`、`modem_dtb` 和 `ipa_fws` 的 `.mdt`、`.bNN`，共 40 个文件，并递归取出 `modem_pr/` 的 445 个配置文件。用这些内容生成 SHA-256 清单，记录相对 `image/` 的路径。本机实测所用清单在 `build/userdata-cos15-mobile-20261205/`。
2. 确认实机底包与原厂分区身份，读取 `blockdev --getro`，确认 `modem_a` 与下表的校准设备都为只读。将 `modem_a` 以 `ro,nosuid,nodev,noexec` 挂载，对其 `image/` 逐项执行清单校验。把匹配的文件复制到 Ubuntu 的 `/usr/lib/firmware/qcom/sm8550/oneplus/salami/`，保留 `modem_pr/` 目录层级。tqftpserv 通过 QRTR 提供 `modem_pr`。实机缺这批配置时会触发 `rf_nr5g_instance.c:510`，不宜从其他底包按文件名补齐。[tqftpserv 上游文件路径](https://github.com/linux-msm/tqftpserv/blob/master/README.md#file-paths)
3. 从同一手机的只读校准设备取得六份数据，复制到 `/var/lib/rmtfs/`，核对长度和源、目标 SHA-256，目录权限设为 `0700`、各文件为 `0600`。表中大小是首台测试设备的实际值。NV 文件和个人运行日志仅留在受控目录。

| 原厂分区 | Ubuntu 基线文件名 | 字节 |
| --- | --- | ---: |
| `modemst1` | `modem_fs1` | 3,145,728 |
| `modemst2` | `modem_fs2` | 3,145,728 |
| `fsg` | `modem_fsg` | 3,145,728 |
| `fsc` | `modem_fsc` | 131,072 |
| `oplusstanvbk_a` | `oem_stanvbk` | 20,971,520 |
| `oplusdycnvbk` | `oem_dycnvbk` | 20,971,520 |

## 用户空间服务

使用 Ubuntu 签名软件源的 `modemmanager`、`libqmi-utils`、`qrtr-tools`、`tqftpserv` 和 `mobile-broadband-provider-info`。实测 rmtfs 包为本地构建的 `1.1.1-2+salami1`，其 OnePlus OEM NV 文件名支持**直接来自开源社区上游项目** [`linux-msm/rmtfs`](https://github.com/linux-msm/rmtfs)（提交 `291e16dbd1f1c2cfc660ea7f77767571185e1a3a`，[rmtfs 上游映射](https://github.com/linux-msm/rmtfs/commit/291e16dbd1f1c2cfc660ea7f77767571185e1a3a)）；自动打包脚本与配套 systemd 覆盖配置已入库为 [`scripts/build-salami-rmtfs.sh`](../scripts/build-salami-rmtfs.sh) 与 [`config/rmtfs-salami-storage.conf`](../config/rmtfs-salami-storage.conf)，历史实测校验记录保存在 `build/rmtfs-companion-20261203T145900Z/`。

完成固件和 NV 核对后，将仓库的运行脚本和覆盖配置装到 Ubuntu。先安装配置，再允许 rmtfs 和 ModemManager 启动，以便 rmtfs 使用 tmpfs 工作副本。

```bash
sudo install -D -m 0755 scripts/salami-cellular-runtime.py /usr/lib/salami/cellular-runtime
sudo install -D -m 0644 config/salami-cellular-runtime.conf \
    /etc/systemd/system/rmtfs.service.d/65-salami-mobile.conf
sudo install -m 0600 /etc/salami-userdata-build /var/lib/rmtfs/.salami-mobile-ready
sudo systemctl daemon-reload
sudo systemctl enable rmtfs.service tqftpserv.service ModemManager.service
sudo systemctl start rmtfs.service ModemManager.service
```

`rmtfs` 使用 `/run/salami-cellular-nv/` 中的副本。启动脚本等待可用 USIM，按需初始化主卡会话并让基带进入 online，随后由 ModemManager 接手。NetworkManager 配置使用 `gsm.auto-config=yes`、`gsm.home-only=yes`、MTU 1496 和 IPv4 路由优先级 `ipv4.route-metric=900`，保留 Wi-Fi 的默认出口优先级。本机蜂窝设备为 `qrtr0`，实际承载接口为 `qmapmux0.0`，配置名为 `Salami COS15 mobile data`。

## 验收与排查

可从电脑经 USB NCM 或 Wi-Fi SSH 登录手机运行脚本。按蜂窝接口的可用地址依次尝试 IPv4 和 IPv6。HTTPS 绑定实际蜂窝接口并核对本地源地址、路由和收发计数，Wi-Fi 可保持连接。无 NR 证据时，默认模式只记录蜂窝上网。指定 `--require-nr` 后，蜂窝上网通过但 5G 未验证时返回 `2`，测试失败返回 `1`。电信卡同时有 IMS 承载时加 `--apn ctnet`。

```bash
sudo python3 scripts/verify-cellular.py
sudo python3 scripts/verify-cellular.py --require-nr --wait 60
```

5G 验收要求 HTTPS 前后为同一蜂窝承载、ModemManager 报告本地注册与 NR、QMI DSD 的首选系统报告 NR 数据服务，并且基带报告活跃 NR 频段。NSA 仍可能保有 LTE 锚点。若观测到 LTE B8、NSA 不可用或 DCNR 受限且 SA 未就绪，保留 5G 优先和 LTE 回落，到已确认有电信 5G 数据覆盖的地点复测，并用同卡验证订阅与当地网络。现有报告不足以单独判定覆盖或订阅。[5G 排查记录](validation.md#5g-注册与数据承载排查) · [ETSI TS 24.301](https://www.etsi.org/deliver/etsi_ts/124300_124399/124301/15.05.00_60/ts_124301v150500p.pdf#page=110)

检查断线恢复时保持 USB 或 Wi-Fi SSH，从 `nmcli radio wwan off` 验证蜂窝承载消失，再 `nmcli radio wwan on`，待连接自动恢复后重跑 HTTPS 检查。

## 通话与短信

Phosh 镜像使用 Ubuntu 软件源的 GNOME Calls、Chatty、callaudiod 和 `81voltd`。完成本机固件与 NV 校验后，81voltd 随 ModemManager 启动。它在 QRTR 注册服务 770，基带可通过该服务请求 IMS 数据承载。镜像覆盖发行版单元的 `PrivateNetwork=yes`，因为当前 Salami 内核只允许在初始网络命名空间创建 QRTR socket。[Ubuntu 81voltd](https://packages.ubuntu.com/en/resolute/81voltd) · [Ubuntu Chatty](https://packages.ubuntu.com/resolute/chatty)

12 月 14 日，首台 PHB110 已补上 `ModemManager.service.wants/81voltd.service`，正常重启后自动注册 IMS，语音可用。[启动配置](../config/salami-81voltd.conf)先等调制解调器连续两次处于已驻网或已连接状态，间隔 2 秒。等候超过 45 秒仍交给 81voltd 处理，避免无信号时一直等待。启动后先只读检查，手动启动会影响对自动注册的判断。[实机时序与回退](phb110-volte-boot-2026-12-14.md)

12 月 6 日，内置 Ubuntu 在 IMS 未注册时拨号曾返回 QMI 48，手动启动 81voltd 后拨通另一台手机约 15.6 秒。12 月 14 日在修改启动配置前，临时启动 81voltd 后拨通电信 `10000`。这两次接通均未验证双向声音。[内置系统实拨](validation.md#内置-ubuntu-实拨第二个号码) · [IMS 诊断脚本](../scripts/check-salami-ims.py)

电信 `10000` 的下行语音已在临时镜像通过实测。17:40 由监听器通过 ModemManager 的 `Voice.CallAdded` 识别指定外拨，客服 2.44 秒接通，机主听清了自动播报。18:59 用正式构建的发行版 ModemManager 再拨，2.29 秒接通。随包的 `voice-audio --follow-call` 自行识别活动通话，启动 `Voice1` 播放与采集并选通右扬声器，挂机后恢复混音器。内置系统已验证拨号及对端接听，其原声卡尚未提供这两路专用通话 PCM。麦克风上行仍需对端确认。[内置系统实测](validation.md#内置-ubuntu-拨打-10000-的下行声音) · [临时镜像听音验收](validation.md#临时镜像听清电信客服播报) · [正式构建复验](validation.md#正式-phosh-构建的通话复验)

```bash
systemctl show 81voltd.service -p UnitFileState -p WantedBy -p ActiveState -p NRestarts
sudo /usr/lib/salami/check-ims --settings
systemctl status 81voltd.service
mmcli -L
cat /proc/asound/pcm
```

`check-ims` 在同一 QRTR socket 上绑定和查询 IMSA，可读取 IMS 注册、语音和短信服务状态。`--settings` 额外查询基带的 IMS 总开关、VoLTE、短信和 IMS 移动数据设置。首台手机以主卡为验收对象。`enabled` 表示配置允许对应业务，`registered` 和 `available` 分别反映当前的网络注册及业务状态。读到 IMS 语音可用后，用已授权的对端分别验证呼出、接听和双向语音。短信在 Chatty 用已授权的对端验证送达和回信，可用一条中文短信同时核对显示和编码。[libqmi IMSA 消息](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-imsa.json)

新版诊断可加 `--policy` 读取 VoLTE 和 SMS 的策略位，并在 IMSA 报告时打印注册错误码。更正查询响应的字段解析后，本机的 IMS 总开关、VoLTE 和短信开关均报告已启用。QMI PDC 确认加载了 `OPLUS_hVoLTE_OPNMKT_CT`，IMSA 仍报告 `unregistered`。[实机记录](validation.md#12-月-5-日-ims-和通话音频续测) · [IMS 设置及策略字段定义](https://github.com/voorz/wwan-go/blob/v0.2.9/qcom/ims_settings.go)

仓库版 `check-ims --pdp` 在已绑定同一 SIM 的 IMSA socket 上加读 IMS 数据会话状态。`inactive` 表示调制解调器尚未建立会话，`active` 表示已建立。用该结果与 `registration`、`voice service` 一起定位激活、注册或语音服务阶段。[IMSA 会话诊断验证](validation.md#12-月-6-日-usb-复核及-ims-诊断)

`check-ims --pdp --block` 同时读取原厂 IMSA 注册阻断记录。记录缺失会显示 `not reported`。如果可选阻断查询被基带拒绝，仍会显示注册、语音服务和会话的读数，并返回错误码。阻断原因字段尚待 PHB110 真机回读。[原厂字段及离线验证](validation.md#12-月-6-日-ims-注册阻断查询)

用 `check-ims --watch 45 --pdp --block` 可在同一订阅上记录 45 秒的 IMS 注册和语音、短信状态通知，结束后读取一次注册、会话和阻断状态。通知包含相对时间和基带提供的数字错误码，适合观察重新驻网时的短暂状态变化。[通知观察回归](validation.md#12-月-6-日-ims-启动时序及通知观察)

通话音频使用 Salami 的 AudioReach 图与 VCPM 校准。内置基线提供 `MultiMedia1/2` 播放和 `MultiMedia3` 录音。已通过客服听音的临时镜像另有 `MultiMedia5 Playback` 和 `MultiMedia6 Capture`。12 月 6 日 19:33 和 20:11 实拨第二台手机，接听者两次均报告全程无声。第二次依照原厂通话配置调整麦克风增益，消除了校准录音的削顶，通话中机身完整播放了口播。上行听音未通过，听筒路由也尚待验收。[Salami 通话 UCM](../references/ubuntu-oneplus-salami/alsa-oneplus-salami/usr/share/alsa/ucm2/OnePlus/Salami/VoiceCall.conf) · [客服下行验收](validation.md#临时镜像听清电信客服播报) · [上行实拨](validation.md#比较麦克风增益并复拨对端)

遇到 IMS 试验影响蜂窝数据时，可用 `sudo systemctl disable --now 81voltd.service` 移除其随 ModemManager 启动的链接并停止服务。随后用本页的蜂窝数据检查验证 `ctnet`。若基带仍保留试验的 IMS 承载，按已验证的基带单独重启流程从原厂基线重新生成 RAM 工作副本并复查蜂窝连接。

### 短信独立验收

[12 月 14 日并行验证](sms-2026-12-14.md)记录了 GPS 开启期间的短信服务状态、一次实机提交、SIM 卡与基带的短信中心对照及收件确认回归。重启 ModemManager 后，LTE 已连接时 IMS 仍可能正在注册，实发前分别核对 IMS、短信域和 WMS。

12 月 5 日，首台 PHB110 的电信主卡已报告 3GPP 短信服务就绪，并提供短信中心地址。基带的传输层和网络注册查询均返回 `DeviceNotReady`，IMS 仍未注册。后续按机主要求，只向运营商官方短信短号做查询测试。中国移动短信营业厅是 `10086`，官网面向中国移动客户说明服务。当前电信 SIM 的跨网短号回复待验证。电信官网另列 `10001` 的只读话费查询指令，可用于本运营商对照。记录 Chatty 发出及收到的状态、回复显示和 LTE 复验结果，保留脱敏记录。[短信实机记录](validation.md#12-月-5-日短信专项) · [中国移动短信营业厅](https://www.10086.cn/support/service/channel/sms/index.html) · [中国电信短信查询](https://m.gd.189.cn/gd/sms/)

实发时可通过 USB SSH 把本机的 `scripts/watch-sms.py` 传给手机的 `python3 - --timeout 180`。观察器记录新短信的方向、发送或接收状态、PDU 类型和送达回执状态。ModemManager 的 `sent` 表示本机提交成功，对端送达由测试对端确认。网络送达回执和普通回信可通过 PDU 类型区分。[ModemManager 短信对象](https://www.freedesktop.org/software/ModemManager/api/latest/gdbus-org.freedesktop.ModemManager1.Sms.html)

用 `check-salami-ims.py --pdp --sms-transport` 同时检查 IMS 短信服务、NAS 的 LTE 短信域以及 WMS 的网络注册。通过 IMS 发短信时，对照 `SMS service: available`、`NAS LTE SMS domain: IMS` 和 `WMS network registration: full service`。这些字段说明基带如何报告当前服务。实际送达仍按对端结果验收。普通数据和 IMS 承载同时连接时，可用 `verify-cellular.py --apn ctnet` 核对电信上网承载。[libqmi WMS 注册查询](https://chromium.googlesource.com/external/gitlab.freedesktop.org/mobile-broadband/libqmi/%2B/e46d18ab28d77954785f255c5741309bd88a7b8b)

12 月 10 日至 11 日使用同一 PHB110 和原厂 COS15 831 底包复测。临时启动 81voltd 后，实机一度报告 IMS 已注册、LTE 短信域为 `IMS`、WMS 为 `full service`。此时分别通过 ModemManager 和显式选择 IMS 的 WMS 请求向 `10001` 提交 `101` 查询。两次均返回 QMI `54`、RP `127`、TP `0`，观察窗内均未收到回信。默认发送的 RP 和 TP 码来自同一时刻的 ModemManager 系统日志。RP `127` 表示未报告具体的互通失败原因。临时服务和试验 IMS 承载已清理，普通 LTE 注册保留。[ModemManager 对照](../build/peripheral-goal-20261210/sms-after-stale-ims.log) · [默认发送的 RP 和 TP 日志](../build/peripheral-goal-20261210/sms-modemmanager-rp-tp.log) · [显式 IMS 对照](../build/peripheral-goal-20261210/sms-explicit-ims.log) · [3GPP RP 原因码](https://www.etsi.org/deliver/etsi_ts/124000_124099/124011/17.02.00_60/ts_124011v170200p.pdf)

12 月 11 日再次读取 WMS，确认已配置国际格式的中国短信中心地址。在独立测试中将该地址显式编码到同一查询的 PDU，继续使用 IMS。基带仍返回 QMI `54`、RP `127`、TP `0`，128 秒内未观察到回信。临时 IMS 承载已清理，LTE 注册和 ModemManager 进程持续运行。[只读短信中心检查](../build/peripheral-goal-20261210/smsc-readonly.log) · [显式短信中心对照](../build/peripheral-goal-20261210/sms-explicit-smsc.log)

10:38 用同一条电信 `10001` 查询做有效期对照。此次按照 Android 15 的默认文本 PDU 编码省略 `TP-VP`，并继续显式指定 IMS。基带仍返回 `QMI 54 / RP 127 / TP 0`，128 秒内未出现新短信对象。卸下临时 IMS 后，手机启动 ID 和原进程 PID 均保持不变，普通蜂窝承载仍连接。[无有效期实机日志](../build/peripheral-goal-20261210/sms-explicit-ims-no-vp-live-20261211.log) · [Android 15 GSM SMS 编码](https://raw.githubusercontent.com/aosp-mirror/platform_frameworks_base/android-15.0.0_r1/telephony/java/com/android/internal/telephony/gsm/SmsMessage.java)

同日的只读 WMS 对照显示，IMS 短信服务上线后，基带从传输层未注册变为 `IMS`、`3GPP` 已注册。无指定消息类别的点对点短信继续使用转交客户端并由客户端应答的接收路由。`--sms-transport` 可复验这两个字段。此轮仅查询配置和运行状态，实际收件仍需对端发来短信。[实机传输层对照](../build/peripheral-goal-20261210/wms-transport-contrast.log) · [libqmi 接收动作](https://www.freedesktop.org/software/libqmi/libqmi-glib/latest/enum.WmsReceiptAction.html)

核对样机实际安装的 ModemManager `1.25.95-1ubuntu1` 源码。先前的 D-Bus `Create` 只传了号码和正文，因此 TP-VPF 为零，PDU 不带 TP-VP，相当于 AOSP 普通提交未指定有效期时的编码。显式 IMS 对照使用了相对有效期 `0xff`，默认提交也失败，故有效期字段无法单独解释现有结果。[Ubuntu 对应源码](https://packages.ubuntu.com/source/resolute/modemmanager) · [AOSP SMS-SUBMIT 编码](https://android.googlesource.com/platform/frameworks/base/%2B/fc2be9c0d2beddfbff420d64c0af3d287327a2ee/telephony/java/com/android/internal/telephony/gsm/SmsMessage.java)

在独立 D-Bus 上给 `watch-sms.py` 提供模拟的 ModemManager 对象。观察器记录了 `SMS-DELIVER` 从 `receiving` 到 `received`，并按 PDU 类型区分 `SMS-STATUS-REPORT`。日志省略号码和正文。此结果覆盖本机的观察入口，运营商下行接收仍待实测。[短信观察器回归](../build/peripheral-goal-20261210/sms-delivery-observer.log)

同版 ModemManager 在收到 WMS 转交的短信时发送 ACK，原处理省略了来信指示里的 `SMS on IMS` 字段。候选将该字段转发到 `Send Ack`，并保留原本缺省字段时的行为。ARM64 QEMU 用 libqmi `1.38.0` 解析来信指示并经过 PTY 捕获实际 QMUX 字节。覆盖标志为真、为假和缺省，以及短信无须 ACK 的情况。原版在标志为假时复现字段遗漏。候选修补的是收件确认路径，正常下行送达和发送失败原因仍待验证。[补丁](../patches/modemmanager-wms-ims-ack.patch) · [ACK 字节回归](../build/peripheral-goal-20261210/wms-ims-ack-wire-test.log) · [libqmi WMS 消息定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-wms.json)

以 Ubuntu `1.25.95-1ubuntu1` 源码和发行版 polkit 配置交叉编译了 ARM64 候选。最终二进制的 SHA-256 已复验，链接了 IMS ACK 接口，并用原 Phosh 根文件系统的动态库通过 `--version` 检查。样机的安装版 ModemManager 继续服务于夜测。[二进制校验](../build/peripheral-goal-20261210/wms-ims-ack/SHA256SUMS) · [Phosh 动态库检查](../build/peripheral-goal-20261210/wms-ims-ack/stock-rootfs-version.txt)

独占样机时可使用 `probe-salami-wms-ims-ack-runtime.sh` 临时切换候选。脚本在确认安装版本、正在运行的原版二进制和候选摘要后，安装只读的单服务绑定挂载并重启 ModemManager。自动恢复和主动关停都会撤下绑定挂载、确认原版进程、恢复原来活跃的 GSM 配置。完整 Ubuntu ARM64 QEMU 使用真实 ModemManager 和 D-Bus 验证了候选启动、错误摘要的拒绝、定时与手动恢复，以及候选无法执行时回退。GSM 配置重连使用模拟的 NetworkManager 命令。[已校验的在线试验包](../build/peripheral-goal-20261210/wms-ims-ack-runtime-bundle.tar.gz) · [运行时脚本](../scripts/probe-salami-wms-ims-ack-runtime.sh) · [服务回归](../build/peripheral-goal-20261210/wms-ims-ack-runtime-qemu.log)

另一个候选同时包含 IMS ACK 修补和 WMS 主客户端对照。启动脚本的时限参数之后可选传入 `inspect` 或 `set-primary`。两种模式都在设置短信路由前，使用 ModemManager 自己的 WMS 客户端读取 SIM 订阅、主客户端状态、传输层和网络注册。第二种模式只在确认客户端绑定到主 SIM 且当前为非主客户端时请求 `0x0045`，随后从同一客户端回读状态。省略模式时沿用安装版的主客户端行为。隔离测试验证了真实 ARM64 libqmi 发出的请求、客户端和事务号，以及查询失败、当前客户端已是主客户端、订阅不匹配等分支。完整 Ubuntu ARM64 QEMU 验证了两个模式的启动配置和回滚。[对照补丁](../patches/modemmanager-wms-primary-trial.patch) · [QMI 对照](../build/peripheral-goal-20261210/wms-primary-candidate-wire-test.log) · [系统服务复验](../build/peripheral-goal-20261210/wms-primary-trial-runtime-qemu-run.log) · [已校验试验包](../build/peripheral-goal-20261210/wms-primary-trial-runtime-bundle.tar.gz)

独占设备后可在 `/run/wms-primary-comparison` 解包，再向 `run-wms-primary-comparison.sh` 传入该目录和已确认的本次启动 ID。脚本先以 `inspect` 读取基线，确认绑定主 SIM、普通数据连接和 IMS 短信可用后，向 `10001` 提交一次 `101`。只有复现 WMS 投递失败且未收到回信时才尝试 `set-primary`。第二轮须回读到新角色，并满足和第一轮相同的 IMS 与 LTE 条件。两轮分别恢复安装版进程及原蜂窝配置。隔离脚本测试覆盖首轮成功、状态不匹配、回信归属不明确、请求拒绝和完整对照。[实机对照包 v2](../build/peripheral-goal-20261210/wms-primary-comparison-v2.tar.gz) · [脚本分支测试](../build/peripheral-goal-20261210/wms-primary-comparison-v2-fixture.log)

12 月 11 日第一次上线时，原版服务的默认 MSG 级别过滤了候选写出的 INFO 回读，试验在发短信前结束。安装版进程已回退，蜂窝配置在基带重新枚举后恢复。v2 把试验回读提升至 MSG，并等到 NetworkManager 报告 GSM 设备可用再补做激活。完整 Ubuntu ARM64 QEMU 验证了 GSM 延迟就绪后的恢复。[首轮实机恢复](../build/peripheral-goal-20261210/wms-primary-comparison-live-recovery-final.log) · [v2 服务回归](../build/peripheral-goal-20261210/wms-primary-trial-v2-runtime-qemu-run.log)

08:26 与 08:29 的实机对照都使用中国电信主 SIM，发送前均读到 IMS 已注册、LTE 短信域为 IMS、WMS 全服务。第一轮回读到 `primary=0`，第二轮的 `0x0045` 成功，同一客户端回读 `primary=1`。两轮向 `10001` 提交 `101` 均返回 QMI `54`、RP `127`、TP `0`，各观察约 115 秒均未收到短信。WMS 主客户端角色对本次投递错误没有可观察到的影响。试验服务与临时配置已撤下，原版进程和 GSM 承载已恢复。最后一轮回退时原版进程又发生一次 SIGSEGV 并自动恢复，之后的绑定接口 HTTPS 复验仍超时。[实机对照](../build/peripheral-goal-20261210/wms-primary-comparison-v2-live-20261211.log) · [两轮 RP 与 TP 码](../build/peripheral-goal-20261210/wms-primary-comparison-v2-live-qmi-causes.log) · [试验后核对](../build/peripheral-goal-20261210/wms-primary-v2-stock-postflight.log)

回退后，绑定普通蜂窝接口的两处公共地址在 IPv4 和 IPv6 上均能建立 TCP 连接，TLS 随后超时。改用 HTTP 时，两处地址均返回 302，将请求导向中国电信 `a.189.cn`。沿运营商域名内的跳转可以完成 TLS，最后收到 `www.189.cn` 的 HTTP 412。现有证据只定位到运营商入口重定向，账户状态和该现象与短信拒绝的关系仍待核实。[地址族对照](../build/peripheral-goal-20261210/wms-primary-v2-stock-ip-families.log) · [HTTP 对照](../build/peripheral-goal-20261210/wms-primary-v2-stock-http-contrast.log) · [门户跳转](../build/peripheral-goal-20261210/wms-primary-v2-carrier-portal.log)

08:41 使用安装版 ModemManager 和临时 IMS，以一次拨往电信 `10001` 自助入口的短呼叫尝试触发独立下行。呼叫约 1.6 秒接通，随后终止。只读复核确认临时呼叫对象已消失。短信观察器连续 100 秒未收到新对象，运营商是否为该呼叫下发短信未能确认。试验撤下 IMS 承载并停止 81voltd。呼叫前约一分钟，安装版 ModemManager 已在分组业务重连和创建 `qmapmux0.0` 后再次因 SIGSEGV 自动重启。本次短信观察期间进程保持不变。[呼叫及接收日志](../build/peripheral-goal-20261210/sms-inbound-carrier-call-live-20261211.log) · [呼叫状态](../build/peripheral-goal-20261210/sms-inbound-carrier-call-incident.log) · [前一次重连](../build/peripheral-goal-20261210/sms-inbound-ims-restart-context.log)

09:56 再次使用安装版 ModemManager 和临时 IMS 做独立下行探测。电信 `10001` 接通后，在 30 秒观察窗内一直保持通话，到时由本机挂断。短信观察器运行 135 秒，未看到新短信对象。随后撤下试验 IMS 承载并停止 81voltd，手机的启动和 ModemManager 进程均保持同一实例，普通数据承载仍为连接状态。独立下行仍缺少外部发送端的投递记录。[实机观察与恢复](../build/peripheral-goal-20261210/sms-inbound-carrier-call-full-window-live-20261211.log)

从验签的 ColorOS 831 更新包核对，`46011` 匹配中国电信配置 `2237`。该运营商资产和 SM8550 平台覆盖均未指定不同的 IMS 短信格式。AOSP Android 15 默认使用 3GPP，与样机此前回读到的 WMS IMS 传输能力一致。81voltd 停止后，样机回报 LTE 短信域为 `none`、WMS 无服务。现有数据尚未证明当地有可用的非 IMS 短信路径。[签名分区校验](../build/peripheral-goal-20261210/cos15-carrier-layout.log) · [原厂运营商配置](../build/peripheral-goal-20261210/cos15-831-china-telecom-sms-config.log) · [AOSP Android 15 默认值](https://github.com/aosp-mirror/platform_frameworks_base/blob/android-15.0.0_r1/telephony/java/android/telephony/CarrierConfigManager.java#L6733-L6744) · [LTE 域回读](../build/peripheral-goal-20261210/sms-baseline-domain-20261211-0905.log)

进一步核对了验签后提取的 ColorOS 831 短信库。原厂 IMS 提交使用 WMS `0x0020`，接收确认使用 `0x0037`。对 QMI `54` 的两处 RP 重试分支分别检查 `38、41、42、69` 和 `38、42、69`，两次实机返回的 `127` 均未命中。该对照确认了原厂的发送方式和已识别的 RP 重试条件，样机的 RP 127 仍待定位。[原厂分区与短信库校验](../build/peripheral-goal-20261210/cos15-wms-ims-retry-audit.log) · [样机 WMS 原因码](../build/peripheral-goal-20261210/wms-primary-comparison-v2-live-qmi-causes.log)

按签名原厂镜像里的 QMI 编码表和短信库实际字段赋值核对，IMS 发送设置 WMS Raw Send `0x0020` 的 `0x13` 为 1，IMS 收信确认设置 Send Ack `0x0037` 的 `0x12` 为 1。Linux 显式发送试验使用了对应的发送字段，接收候选将 IMS 指示转发到对应的 ACK 字段。实机仍需端到端收信来验证这项修补。[原厂 WMS 编码核对](../build/peripheral-goal-20261210/cos15-wms-ims-codec-audit.log)

安装版二进制与 Ubuntu 调试符号的 Build ID 一致。ARM64 QEMU 验证了只采集栈帧并将原信号交还进程，也验证了超时后解除附加。样机通过 16 秒附加与退出复验，ModemManager PID 保持不变。下一次自然 SIGSEGV 的真实堆栈仍待采集。[符号核对](../build/peripheral-goal-20261210/modemmanager-backtrace-stock-symbols.log) · [虚拟机回归](../build/peripheral-goal-20261210/modemmanager-backtrace-tcp-qemu-run.log) · [样机短窗口](../build/peripheral-goal-20261210/mm-backtrace-live-short.log)

08:52 至 09:53 对安装版 ModemManager 进行约一小时的被动观察。结束时 GDB 报远端连接关闭，未采到 SIGSEGV 堆栈。随后独立复核确认手机的启动 ID、进程 PID 和服务重启计数与观察开始时一致，调试器已解除附加，临时工具目录已清理，蜂窝数据保持连接。[观察日志](../build/peripheral-goal-20261210/mm-backtrace-live-watch-20261211.log) · [实机复核](../build/peripheral-goal-20261210/mm-backtrace-live-watch-postflight-20261211.log)

10:11 安装版再次在 `qmapmux0.0` 出现约 20 毫秒后因 SIGSEGV 退出，systemd 随即拉起新进程。另用校验过的 Ubuntu ARM64 GDB 在手机本地启动临时采集，避开 SSH 断开对采集的影响。17 秒实机回归确认调试器能解除附加，进程 PID 保持不变。10:30 启动了最长四小时的被动采集，宿主机在采集结束后保存结果并清理临时工具。[新一轮退出日志](../build/peripheral-goal-20261210/mm-1011-natural-restart-journal.log) · [短时解除附加验证](../build/peripheral-goal-20261210/mm-native-watch-smoke.log) · [实机采集状态](../build/peripheral-goal-20261210/mm-native-watch-live-state.log)

10:44 的手机本地采集获得了实际 SIGSEGV 堆栈，命中 `mm-netlink.c` 的 `transaction_complete()`。源码在移除事务时释放了事务对象，随后仍从中读取回调。已按上游提交 `9317cbc4702c` 回移修复并独立构建 ARM64 候选。候选的同一 netlink 对象在 QEMU 和样机上各通过 24 次只读链路查询。样机服务自动恢复并重新连接蜂窝。正式服务的修复部署和重连验收仍待完成，电信短信投递错误仍待独立定位。[实机堆栈](../build/peripheral-goal-20261210/mm-native-watch-20261211-complete.log) · [上游修复](https://chromium.googlesource.com/external/gitlab.freedesktop.org/mobile-broadband/ModemManager/+/9317cbc4702c7d6283e42a498cd9812e19eeccf3) · [项目回移补丁](../patches/modemmanager-netlink-lifetime.patch) · [实机只读回归](../build/peripheral-goal-20261210/mm-netlink-lifetime-native-smoke.log)

同日 02:00 的供电夜测期间，NetworkManager 先记下 `modem-no-carrier`。蜂窝重连创建 `qmapmux0.0` 后，安装版 ModemManager 因 SIGSEGV 退出，systemd 随即拉起新进程。只读检查时，蜂窝数据已连通，短信列表为空。未找到对应的 core 或堆栈，短信发送失败原因仍待实机对照。[网络日志](../build/peripheral-goal-20261210/modemmanager-segv-0200-network.log) · [服务日志](../build/peripheral-goal-20261210/modemmanager-segv-0200-readonly.log) · [短信列表计数](../build/peripheral-goal-20261210/sms-readonly-inventory.log)

02:47 同一启动中再次出现相同序列。两次均先收到 5G NR 分组业务拒绝和 WDS 通话结束原因 `(3,2509)`，随后分组业务重新附着。安装版 ModemManager 创建 `qmapmux0.0` 后在 24 毫秒内因 SIGSEGV 退出，服务自动恢复。后续实机短信对照须核对试验前后的进程和承载，避免把重连退出计作短信发送结果。[第一次基带事件](../build/peripheral-goal-20261210/modemmanager-first-incident-context.log) · [第二次基带事件](../build/peripheral-goal-20261210/modemmanager-second-incident-context.log) · [第二次服务退出](../build/peripheral-goal-20261210/modemmanager-second-incident-readonly.log)

复测发送失败时，在 Phosh 会话正常退出 Chatty，再用用户管理器的 `systemd-run --user --pipe` 临时启动 `G_MESSAGES_DEBUG=chatty-mm-account chatty -v -v -v`。在按发送前，核对新进程的 `org.freedesktop.ModemManager1.Messaging` 授权。Chatty 0.8.9 会在该日志域输出创建或发送短信的错误。将进程输出交给本机 `scripts/chatty-send-error-filter.py`，只保存经过筛选的阶段、D-Bus 错误名和 QMI、RP、TP 错误码。与其他蜂窝实验错开时间，覆盖 ModemManager 的单段短信发送窗口，再检查对端送达。[权限对照](../build/sms-20261205/retry-polkit-context.txt) · [应用错误路径](../build/sms-20261205/chatty-status-source.txt) · [过滤器检查](../build/sms-20261205/chatty-send-error-filter-check.txt)

### 保存短信与重连诊断

[原厂提取工具](../scripts/extract-stock-modem.py)支持从本地验签 OTA 提取 `vendor` 分区。将分区解出后，可用 [WMS 编码检查器](../scripts/probes/inspect-cos15-wms-tlvs.py)核对 831 版本 `libqmiservices.so` 中的 IMS 发送和 ACK 字段。现有 [ModemManager IMS ACK](../patches/modemmanager-wms-ims-ack.patch) 和 [WMS 客户端角色对照](../patches/modemmanager-wms-primary-trial.patch)分别保存在独立补丁中。

[Netlink 生命周期修补](../patches/modemmanager-netlink-lifetime.patch)用于 ModemManager 1.25.95。回归用的 [只读查询程序](../scripts/probes/test-mm-netlink-lifetime-smoke.c)与候选构建中的 Netlink 对象链接，在 ARM64 仿真和实机之间核对普通链路查询结果。[手机本地采集](../scripts/watch-salami-mm-native.sh)使用已经验签并放入 `/run` 的 GDB、同版调试符号和[堆栈记录程序](../scripts/probes/capture-mm-backtrace.py)。回放采集和基带测试的本机记录位于 `build/peripheral-goal-20261210/`。

12 月 11 日续测用独立构建合并了 Netlink 与 WMS 收件 ACK 修复，另留发行版 Chatty 和 `mmcli` 的 `10001` 最小回信对照。[当前装机读数、线级回归与实机窗口](sms-2026-12-11.md)

已验证的 `1.25.95-1ubuntu1-salami-netlink-lifetime` 二进制 SHA-256 为 `612d6f631a5c14b678cef6d35419dbc7b1545469cb25759c59b2be9d85e910e9`。
