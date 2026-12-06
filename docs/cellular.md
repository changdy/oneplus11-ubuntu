# COS15 蜂窝数据、通话与短信

此流程沿用国行 PHB110 的 `PHB110_15.0.0.831(CN01)` 原厂基带和当前内置 Ubuntu。设备上的安装配置已通过实体 SIM、LTE 上网、WWAN 重连和基带单独重启验收。当前仍需做整机冷启动的蜂窝回归和 5G 实际数据验收。[真机结果](validation.md#12-月-5-日内刷-ubuntu-蜂窝数据复验)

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

使用 Ubuntu 签名软件源的 `modemmanager`、`libqmi-utils`、`qrtr-tools`、`tqftpserv` 和 `mobile-broadband-provider-info`。实测 rmtfs 包为本地构建的 `1.1.1-2+salami1`，源提交 `291e16dbd1f1c2cfc660ea7f77767571185e1a3a`，包含对 OnePlus OEM NV 文件名的支持，包与校验记录保存在 `build/rmtfs-companion-20261203T145900Z/`。[rmtfs 上游映射](https://github.com/linux-msm/rmtfs/commit/291e16dbd1f1c2cfc660ea7f77767571185e1a3a)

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

可从电脑经 USB NCM 的 SSH 执行下列命令，也可从同一局域网经 Wi-Fi SSH 执行。在手机上运行脚本，IPv4 HTTPS 绑定实际蜂窝接口并核对本地源地址、路由和收发计数，Wi-Fi 可保持连接。无 NR 证据时，默认模式只记录蜂窝上网。指定 `--require-nr` 后，蜂窝上网通过但 5G 未验证时返回 `2`，测试失败返回 `1`。

```bash
sudo python3 scripts/verify-cellular.py
sudo python3 scripts/verify-cellular.py --require-nr --wait 60
```

5G 验收要求 HTTPS 前后为同一蜂窝承载、ModemManager 报告本地注册与 NR、QMI DSD 的首选系统报告 NR 数据服务，并且基带报告活跃 NR 频段。NSA 仍可能保有 LTE 锚点。若观测到 LTE B8、NSA 不可用或 DCNR 受限且 SA 未就绪，保留 5G 优先和 LTE 回落，到已确认有电信 5G 数据覆盖的地点复测，并用同卡验证订阅与当地网络。现有报告不足以单独判定覆盖或订阅。[5G 排查记录](validation.md#5g-注册与数据承载排查) · [ETSI TS 24.301](https://www.etsi.org/deliver/etsi_ts/124300_124399/124301/15.05.00_60/ts_124301v150500p.pdf#page=110)

检查断线恢复时保持 USB 或 Wi-Fi SSH，从 `nmcli radio wwan off` 验证蜂窝承载消失，再 `nmcli radio wwan on`，待连接自动恢复后重跑 HTTPS 检查。

## 通话与短信

Phosh 镜像使用 Ubuntu 软件源的 GNOME Calls、Chatty、callaudiod 和 `81voltd`。完成本机固件与 NV 校验后，81voltd 随 ModemManager 启动。它在 QRTR 注册服务 770，基带可通过该服务请求 IMS 数据承载。镜像覆盖发行版单元的 `PrivateNetwork=yes`，因为当前 Salami 内核只允许在初始网络命名空间创建 QRTR socket。[Ubuntu 81voltd](https://packages.ubuntu.com/en/resolute/81voltd) · [Ubuntu Chatty](https://packages.ubuntu.com/resolute/chatty)

12 月 6 日，首台 PHB110 的内置 Ubuntu 在当前启动中运行 `sudo systemctl start 81voltd.service` 后回读到 IMS 已注册、语音可用。随后用原有的 ModemManager 实拨另一个手机号码并接通约 15.6 秒。相同设备之前在 IMS 未注册时，拨号返回 QMI 48。复测呼出可先在已启动的 Ubuntu 检查这组状态，免去一次 Bootloader 往返。当前这台设备的 81voltd 仍是手动启动。镜像尚未包含诊断工具时，可通过已配对的 USB SSH 运行仓库中的脚本。[内置系统实拨](validation.md#内置-ubuntu-实拨第二个号码) · [IMS 诊断脚本](../scripts/check-salami-ims.py)

电信 `10000` 的下行语音已在临时镜像通过实测。17:40 由监听器通过 ModemManager 的 `Voice.CallAdded` 识别指定外拨，客服 2.44 秒接通，机主听清了自动播报。18:59 用正式构建的发行版 ModemManager 再拨，2.29 秒接通。随包的 `voice-audio --follow-call` 自行识别活动通话，启动 `Voice1` 播放与采集并选通右扬声器，挂机后恢复混音器。内置系统已验证拨号及对端接听，其原声卡尚未提供这两路专用通话 PCM。麦克风上行仍需对端确认。[内置系统实测](validation.md#内置-ubuntu-拨打-10000-的下行声音) · [临时镜像听音验收](validation.md#临时镜像听清电信客服播报) · [正式构建复验](validation.md#正式-phosh-构建的通话复验)

```bash
sudo systemctl start 81voltd.service
sudo /usr/lib/salami/check-ims --settings --pdp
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

首台 PHB110 的电信主卡已报告 3GPP 短信服务就绪，并提供短信中心地址。基带的传输层和网络注册查询均返回 `DeviceNotReady`，IMS 仍未注册。后续按机主要求，只向运营商官方短信短号做查询测试。中国移动短信营业厅是 `10086`，官网面向中国移动客户说明服务。当前电信 SIM 的跨网短号回复待验证。电信官网另列 `10001` 的只读话费查询指令，可用于本运营商对照。记录 Chatty 发出及收到的状态、回复显示和 LTE 复验结果，保留脱敏记录。[短信实机记录](validation.md#12-月-5-日短信专项) · [中国移动短信营业厅](https://www.10086.cn/support/service/channel/sms/index.html) · [中国电信短信查询](https://m.gd.189.cn/gd/sms/)

实发时可通过 USB SSH 把本机的 `scripts/watch-sms.py` 传给手机的 `python3 - --timeout 180`。观察器记录新短信的方向、发送或接收状态、PDU 类型和送达回执状态。ModemManager 的 `sent` 表示本机提交成功，对端送达由测试对端确认。网络送达回执和普通回信可通过 PDU 类型区分。[ModemManager 短信对象](https://www.freedesktop.org/software/ModemManager/api/latest/gdbus-org.freedesktop.ModemManager1.Sms.html)

复测发送失败时，在 Phosh 会话正常退出 Chatty，再用用户管理器的 `systemd-run --user --pipe` 临时启动 `G_MESSAGES_DEBUG=chatty-mm-account chatty -v -v -v`。在按发送前，核对新进程的 `org.freedesktop.ModemManager1.Messaging` 授权。Chatty 0.8.9 会在该日志域输出创建或发送短信的错误。将进程输出交给本机 `scripts/chatty-send-error-filter.py`，只保存经过筛选的阶段、D-Bus 错误名和 QMI、RP、TP 错误码。与其他蜂窝实验错开时间，覆盖 ModemManager 的单段短信发送窗口，再检查对端送达。[权限对照](../build/sms-20261205/retry-polkit-context.txt) · [应用错误路径](../build/sms-20261205/chatty-status-source.txt) · [过滤器检查](../build/sms-20261205/chatty-send-error-filter-check.txt)
