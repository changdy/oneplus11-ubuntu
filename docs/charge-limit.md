# PHB110 的 80% 限充

启用后，电量升到 **80%** 时驱动请求停充，降至 **75%** 时解除限充。在 76% 至 79% 之间维持上一次状态。开启时若已超过 80%，不会强制放电至 80%。本次保留原有闪充和温控设置。

## 查看和切换

GNOME 电源面板的 Battery Charging 分组提供 Preserve Battery Health 和 Maximize Charge 两个选项。实机已核对安装包内的选项名称，未目视确认界面。也可在手机终端查看系统开关和实际阈值。

```bash
dev=/org/freedesktop/UPower/devices/battery_qcom_battmgr_bat
upower -i "$dev" | grep -E 'threshold|percentage|state:'
cat /sys/class/power_supply/qcom-battmgr-bat/charge_control_{start,end}_threshold
```

开关由 UPower 保存。以下命令开启限充，将末尾的 `true` 改为 `false` 可恢复正常充满。关闭后检查上限为 100，驱动可能把下限显示为 50。

```bash
sudo busctl call org.freedesktop.UPower \
  /org/freedesktop/UPower/devices/battery_qcom_battmgr_bat \
  org.freedesktop.UPower.Device EnableChargeThreshold b true
```

## 实现

[udev 规则](../config/80-salami-charge-limit.rules)只在 `qcom-battmgr-bat` 同时提供两个阈值接口时向 UPower 声明 `CHARGE_LIMIT=75,80`。规则不直接写阈值，电池事件不会把用户关闭的限充重新打开。[Phosh 构建](../scripts/customize-phosh.sh)启用 UPower 并在没有保存值的新系统上初始化开关。UPower 1.91.1 存储开关的文件是 `/var/lib/upower/charging-threshold-status`，内容为单字节 `1` 或 `0`。

当前内置内核的 `qcom_battmgr_sm8550_charge_control()` 根据电量和两个阈值切换 `OPLUS_SM8550_BATT_CHG_EN`。USB 接通时驱动在收到通知后检查，正常轮询间隔约 30 秒。不需要额外的轮询服务。沿用 [Salami 内核的实现](../references/oneplus11-mainline-linux/patches/kernel-064-salami-bringup.patch)，未移植一加 10 Pro 控制器，也未写入 USB 输入电流、VOOC 开关或降速参数。

## 2026 年 12 月 14 日验证

**模拟验证。** [两次 ARM64 QEMU 启动记录](../build/phb110-charge-limit-20261214/run.w40P0VGQ.log)使用实际的 udev、UPower 和测试电池。测试模块复用内置内核对应源码的阈值设置和停充判断，以模拟电量和命令响应替代物理电池。85% 和 76% 保持停充，75% 解除，回升到 79% 仍可充，80% 再次停充。再次启动后保留开关。关闭后触发电池事件并重启 UPower，上限仍为 100，重新开启后回到 75/80。

**真机验证。** 国行一加 11 PHB110、COS15 831、已解锁 A 槽，内置 `phb110-ubuntu-userdata-20261205T050700Z`，使用 [12 月 13 日启动修复版](boot-a-2026-12-13.md)。10:57 [启用前](../build/phb110-charge-limit-20261214/device-before.log)电量 100%，两项阈值均为 0。安装规则后只触发本机电池的 change 事件，重新加载 UPower，通过 D-Bus [开启限充](../build/phb110-charge-limit-20261214/install.log)。10:59 [重启 UPower 后](../build/phb110-charge-limit-20261214/persistence.log)，服务、开关和 75/80 阈值均已确认。USB 保持在线，VOOC 参数仍为 `N` 和 `0`。

**验证边界。** [采样期间](../build/phb110-charge-limit-20261214/sampling.log)电量一直为 100%。电池驱动的 `status` 仍报 `Charging`，UPower 重载后曾报 `discharging`，两者并不一致。仅凭状态文字、满电电流或配置读数无法确认真实的停充点。真机未重启，未做完整充放电循环。后续可在自然使用至 75% 以下后接上普通 USB 电源，对照电量、电流、状态和阈值，观察上升到 80% 和回落到 75% 时的行为。

## 离线复测

在构建机准备带 UPower 1.91.1 的 Phosh 工作目录 `$work` 和[配套内核源码](boot-a-2026-12-13.md#精确重建)。脚本从 qcom_battmgr.c 提取并核验阈值逻辑，编译仅用于 QEMU virt 的模拟电池。两次启动使用同一份临时 USB 磁盘，覆盖无规则时的启用或预装时的默认值、跨阈值、重启保存和用户关闭再开启。

```bash
sudo bash scripts/probes/qemu-charge-limit.sh "$work" "$base/work/kernel" \
    config/80-salami-charge-limit.rules "$new_qemu_dir"
```
