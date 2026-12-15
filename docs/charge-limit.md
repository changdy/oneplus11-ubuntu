# PHB110 的 80% 限充

启用后，电量升到 **80%** 时驱动请求停充，降至 **75%** 时解除限充。在 76% 至 79% 之间维持上一次状态。开启时若已超过 80%，不会强制放电至 80%。本次保留原有闪充和温控设置。

## 下拉快捷开关

登录 Phosh 后从屏幕顶部下拉，点一次切换。高亮的 **限充 80%** 表示启用，灰色的 **限充已关** 表示允许正常充满。长按可打开电源设置。锁屏时不能切换。按钮显示的是限充开关，不能用它判断此刻是否正在充电。

开机时会恢复上次选择，无需先登录桌面。新系统默认打开。手动关闭后，重启或重新插线仍保持关闭。电池尚未就绪时显示“限充不可用”，等系统识别完成后再点。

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

[开机检查项](../config/salami-charge-limit.service)在 UPower 启动后运行。[检查脚本](../scripts/salami-charge-boot.sh)最多检查 30 次电池接口和 udev 属性，间隔一秒。确认有有效的保存值后，核对 UPower 支持状态、配置和开关。开启时还核对驱动的实际阈值。如不一致，只尝试重启一次 UPower 并复核，随后退出。没有检测到匹配的电池或规则时不改动系统。可用 `journalctl -b -u salami-charge-limit.service` 查看结果，完成后服务处于非运行状态是正常的。

[Phosh 插件](../scripts/salami-charge-limit.c)通过系统 D-Bus 异步调用同一电池的 `EnableChargeThreshold`，按 UPower 属性更新显示，也会响应电源面板的操作。沿用 UPower 对当前活动会话的授权。没有新增提权规则，按钮不直接写 sysfs。

## 安装与回退

新的 Phosh 构建会自动打包和[预装](../scripts/stage-charge-limit.sh)。已有系统可单独安装 `artifacts/salami-charge-limit_arm64.deb`，无需替换内核。先核对设备、授权及文件校验值，确认已有上述规则和 UPower 保存值。在手机安装包目录执行以下命令。

```bash
sudo dpkg -i ./salami-charge-limit_arm64.deb
sudo systemctl daemon-reload
sudo systemctl enable upower.service salami-charge-limit.service
sudo systemctl start --wait salami-charge-limit.service
```

下一次登录 Phosh 时加载插件。默认列表保留 Ubuntu 的原有快捷项。已自定义过快捷项列表时，可在 Phosh 移动设置中启用“80% 限充”。隐藏按钮不改变充电策略。

回退时，如曾手动添加按钮，先在移动设置中将它移除。执行以下命令后重新登录。原有 udev 规则、UPower 和已保存的开关都会保留。

```bash
sudo systemctl disable --now salami-charge-limit.service
sudo dpkg -r salami-charge-limit
sudo systemctl daemon-reload
```

## 2026 年 12 月 15 日开机恢复和下拉按钮

**真机问题。** PHB110 22811，COS15 `PHB110_15.0.0.831(CN01)`，内置 Ubuntu 26.04.1 `phb110-ubuntu-userdata-20261205T050700Z`，[12 月 15 日内核](usb-voice-2026-12-15.md) `link6`。14:38 [检查开机状态](../build/phb110-charge-tile-20261215/boot-evidence.txt)，UPower 已自启，保存值为 `1`，udev 已有 `CHARGE_LIMIT=75,80`。UPower 却同时报告已开启、不支持、阈值 0/0，驱动也为 0/0。UPower 1.91.1 在首次识别电池时初始化阈值。模拟环境中延迟提供 udev 属性可以复现该现象，实机首次识别时的属性值没有日志。

**离线验证。** [ARM64 QEMU 三次冷启动](../build/phb110-charge-tile-20261215/qemu-charge-limit.txt)使用 `phosh-adsp-rpmh-trial-f0dde104-20261210T022409Z`、模拟电池和真实 UPower。保存值为 `1` 和 `0` 时分别模拟属性延迟，检查项均恢复对应开关。正常启动的 UPower 进程未被替换。模拟电量跨过 75% 和 80%、按钮连点、锁屏禁用、其他程序更改开关、UPower 重启和电池移除再加入均通过。另在完整的 Phosh 0.54.0 虚拟桌面上以模拟 D-Bus 电池验证[开启](../build/phb110-charge-tile-20261215/panel.png)和[点击关闭](../build/phb110-charge-tile-20261215/off.png)的显示。图中电池电量不代表实际手机。

[外置根回归](../build/phb110-charge-tile-20261215/verify-phosh.txt)沿用 `phosh-root-checks-20261215T020322Z` 的配套内核、启动镜像及暂存根，在副本中预装新包后重新打包。三种无效根均被拒绝，有效 USB 根启动检查项并进入登录提示。[安装和卸载](../build/phb110-charge-tile-20261215/rollback.txt)都保留已保存的关闭选择。[新包和软件源头文件摘要](../build/phb110-charge-tile-20261215/SHA256SUMS)及[验证镜像清单](../build/phb110-charge-tile-20261215/ext3.sha256)仅保存在本机。

**真机安装。** 最近的 [Fastboot 核验](../build/phb110-usb-voice-field2-20261215/boot2.txt)为已解锁、A 槽。Ubuntu 未提供实时解锁和槽位字段，安装前复查设备树、根盘、底包固件、两个槽的启动分区和运行内核摘要。14:47 经授权[安装并启用](../build/phb110-charge-tile-20261215/installed.txt) `salami-charge-limit 1.1+phb110.20261215`。检查项重启一次 UPower，保持保存值 `1`，UPower 和驱动阈值均恢复为 75/80。原有快捷项保留，新增按钮仅一份。以普通用户在手机的独立 Phoc 虚拟显示上[只读加载按钮](../build/phb110-charge-tile-20261215/verified.txt)，显示“限充 80%”且可用。未改闪充、温控、内核或启动分区。

**待验证。** 手机停在登录界面，未重启或在实屏点击，尚待下次正常开机复核。实机电量仍为 100%，需自然充放电跨过 80% 和 75% 后再判断物理停充和恢复。

## 2026 年 12 月 14 日验证

**模拟验证。** [两次 ARM64 QEMU 启动记录](../build/phb110-charge-limit-20261214/run.w40P0VGQ.log)使用实际的 udev、UPower 和测试电池。测试模块复用内置内核对应源码的阈值设置和停充判断，以模拟电量和命令响应替代物理电池。85% 和 76% 保持停充，75% 解除，回升到 79% 仍可充，80% 再次停充。再次启动后保留开关。关闭后触发电池事件并重启 UPower，上限仍为 100，重新开启后回到 75/80。

**真机验证。** 国行一加 11 PHB110、COS15 831、已解锁 A 槽，内置 `phb110-ubuntu-userdata-20261205T050700Z`，使用 [12 月 13 日启动修复版](boot-a-2026-12-13.md)。10:57 [启用前](../build/phb110-charge-limit-20261214/device-before.log)电量 100%，两项阈值均为 0。安装规则后只触发本机电池的 change 事件，重新加载 UPower，通过 D-Bus [开启限充](../build/phb110-charge-limit-20261214/install.log)。10:59 [重启 UPower 后](../build/phb110-charge-limit-20261214/persistence.log)，服务、开关和 75/80 阈值均已确认。USB 保持在线，VOOC 参数仍为 `N` 和 `0`。

**验证边界。** [采样期间](../build/phb110-charge-limit-20261214/sampling.log)电量一直为 100%。电池驱动的 `status` 仍报 `Charging`，UPower 重载后曾报 `discharging`，两者并不一致。仅凭状态文字、满电电流或配置读数无法确认真实的停充点。真机未重启，未做完整充放电循环。后续可在自然使用至 75% 以下后接上普通 USB 电源，对照电量、电流、状态和阈值，观察上升到 80% 和回落到 75% 时的行为。

## 离线复测

在构建机准备带 UPower 1.91.1 的 Phosh 工作目录 `$work` 和[配套内核源码](boot-a-2026-12-13.md#精确重建)。单独[打包](../scripts/package-charge-limit.sh)时用可联网解析 Ubuntu 软件源的 ARM64 暂存根目录，开发包仅解包到构建目录。也可直接使用新 Phosh 构建生成的 deb。输出目录均应为新的 Linux 路径。

```bash
sudo bash scripts/package-charge-limit.sh "$staging_root" "$new_package_dir"
sudo bash scripts/probes/qemu-charge-limit.sh "$work" "$base/work/kernel" \
    config/80-salami-charge-limit.rules "$new_qemu_dir" "$new_package_dir/salami-charge-limit_arm64.deb"
```

脚本从 qcom_battmgr.c 提取并核验阈值逻辑，编译仅用于 QEMU virt 的模拟电池。传入 deb 时在同一个临时 USB 根上启动三次，测试 udev 属性延迟、正常启动、[快捷按钮](../scripts/probes/test-charge-tile.py)和关闭后的再次启动。省略 deb 时仍运行原来的两次限充回归。
