# PHB110 正常重启后自动注册 VoLTE

12 月 15 日，旧版与[USB 和通话整合版](usb-voice-2026-12-15.md#真机记录)各出现一次 `call-already-present` 后 IMS 未注册。两次均在通话空闲时单独重启 `81voltd` 后恢复。本页保留 14 日当次结果，后续处理见[开机时序调整与限定重试](phb110-ims-boot-2026-12-15.md)。

12 月 14 日，国行一加 11 PHB110（项目 22811、COS15 831、已解锁 A 槽）在内置 Ubuntu 正常重启一次后自动注册了 IMS。系统构建为 `phb110-ubuntu-userdata-20261205T050700Z`，使用 [12 月 13 日的内置内核](boot-a-2026-12-13.md)、`81voltd 1.1.0-1` 和 [ModemManager 1.25.95-1ubuntu1+salami1](phb110-cellular-reconnect-2026-12-14.md)。下文使用北京时间。

## 修改前的对照

09:00 两次拨号均在振铃前收到 QMI 48。内置系统缺少 `ModemManager.service.wants/81voltd.service`，当次开机 81voltd 未启动，检查时 LTE 已连接，IMS 未注册。10:25:08 手动启动服务，约 3 秒后读到 IMS 注册及语音可用。10:27 直接调用 ModemManager 时，测试程序收到启动错误后过早挂断。10:30:53 只通过 GNOME Calls 发起一次呼叫，电信 `10000` 振铃后接通，约 4 秒后本机挂断。[两次拨号记录](../build/phb110-cellular-reconnect-20261214/voice-10000-20261214-103053.log)

## 启动配置

- [镜像构建](../scripts/customize-phosh.sh)原本已用 `systemctl add-wants ModemManager.service 81voltd.service` 建立依赖。本次在内置系统补上同一链接，保留原先的就绪标记、`After`、`BindsTo` 及 QRTR 网络命名空间配置。
- [81voltd 配置](../config/salami-81voltd.conf)增加启动前检查。ModemManager 获得总线名称时手机可能尚未驻网，12 月 11 日的临时镜像曾在启动时遇到 IMS 承载取消。现在每次查询第一台调制解调器，间隔 2 秒的两次读数均为 `registered` 或 `connected` 后才启动。移动数据关闭时也可满足条件。等待 45 秒超时后仍允许 81voltd 运行。没有定时重启基带或反复断开数据连接。
- 10:42:55 将配置安装到 `/etc/systemd/system/81voltd.service.d/65-salami.conf`，重新加载 systemd，核对 `WantedBy` 和两个进程的 PID。未修改启动分区、基带、APN 或通话音频。[安装记录](../build/phb110-volte-boot-20261214/install.log)

## 验证

[ARM64 QEMU 两次启动](../build/phb110-volte-boot-20261214/try-AJxIcZNE.log)使用修复版 ModemManager、真实 systemd 单元、模拟的 mmcli 状态和替代 81voltd 的测试进程。验证了无就绪标记时跳过、延迟驻网、未连接数据时启动、超时后继续、服务停止联动和移除链接后的行为。实机对已连接调制解调器执行同一[等待检查](../build/phb110-volte-boot-20261214/preflight.log)，用时 2.20 秒。

10:43:09 从内置系统发起[普通重启](../build/phb110-volte-boot-20261214/reboot.log)。启动标识前缀由 `40c88d6d` 变为 `b652b3cb`。重启后仅通过已配对 USB SSH 读取状态，未手动启动服务、拨号或发短信。

| 开机后时间 | 真机读数 |
| --- | --- |
| 67.86 秒 | ModemManager 启动，81voltd 进入启动前检查 |
| 77.19 秒 | 主卡在本地网完成注册 |
| 77.28 秒 | 蜂窝数据连接建立 |
| 80.25 秒 | 81voltd 主进程启动 |
| 84.54 秒起的采样 | IMS 为 `registered`，语音与短信服务均为 `available` |
| 204.26 秒复核 | IMS 数据会话仍为 `active`，语音可用。ModemManager 和 81voltd 均无自动重启 |

时间来自[启动日志](../build/phb110-volte-boot-20261214/boot-events.log)、[状态采样](../build/phb110-volte-boot-20261214/boot-samples.log)及[最终复核](../build/phb110-volte-boot-20261214/final.log)。首次读到注册的时间仅说明此时已经可用。USB 高速连接、Wi-Fi 和 LTE 均已恢复，系统无失败单元。未目视确认屏幕。通话音频、短信实际送达、断电后冷启动和长期弱信号恢复仍待验证。

## 离线复测

使用[重连修复包的构建目录](phb110-cellular-reconnect-2026-12-14.md#重建与加入镜像)和带原版 ModemManager、81voltd 及其启动依赖的 Phosh 工作目录。测试在隔离的写时复制根上运行，模拟驻网时序，不连接手机。

```bash
sudo bash scripts/probes/qemu-volte-boot.sh "$work" "$out" config/salami-81voltd.conf "$new_qemu_dir"
```

## 检查与回退

复核时先查看 `systemctl show 81voltd.service -p WantedBy -p ActiveState -p NRestarts` 和 `sudo /usr/lib/salami/check-ims --settings`。若启动配置需要回退，在没有活动电话时撤销本次增加的 `/etc/systemd/system/ModemManager.service.wants/81voltd.service` 链接，用[留存的原配置](../build/phb110-volte-boot-20261214/65-salami.before)恢复 `65-salami.conf`，再执行 `sudo systemctl daemon-reload`。原件 SHA-256 为 `20d1e36f401093efb356fb9d8d390b8d9600544a55311db36428cbfb42f1f95f`。此操作保留正在运行的服务，下一次开机恢复手动启动。无需回退 ModemManager。
