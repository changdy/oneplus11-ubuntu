# PHB110 内置 Ubuntu 三段拨杆

**split1 和 k2 请使用[统一构建与升级入口](phb110-mobile.md)。** 下文保留先前的单内核包和验收记录。12 月 14 日安装的包只匹配 12 月 13 日内核，不能随新内核自动生效。

12 月 16 日已在 split1 升级到 `1+20261216104738`。普通重启后服务自动启动，输入设备报告中档（1）。[部署记录](validation.md#12-月-16-日-phb110-外设统一升级)

12 月 24 日已升级至 `1+20261224142155`（`phb110-mobile-20261224T142228Z-d6f794fc4e2b`）修复冷启动超时，连续 3 次普通冷启动一次通过（实体三档切换、振动与提示浮层待现场复测）。[验证记录](validation.md#12-月-24-日三段拨杆冷启动超时修复)

默认包配套 [12 月 13 日的内置启动镜像](boot-a-2026-12-13.md)，适用机型为国行一加 11 PHB110，项目号 22811，底包为 ColorOS 15 831。它只向 Ubuntu 安装文件。启动镜像、分区表和槽位保持原状。

2026 年 12 月 14 日，机主在内置 Ubuntu 上实测三段拨杆，确认档位切换正常，振动反馈可用。已启用开机加载。10:43 正常重启后，原内置版拨杆服务已自动启动。初始档位同步与重启后的拨动仍待复测。

| 拨杆位置 | 内核 `ABS_SND_PROFILE` | feedbackd | Phosh 提示 |
| --- | --- | --- | --- |
| 上 | 0 | silent | 静音 |
| 中 | 1 | quiet | 振动 |
| 下 | 2 | full | 响铃 |

拨杆控制桌面通知反馈模式，音乐和视频播放音量保持独立。Phosh 会话里的 `fbd-alert-slider` 读取初始档位并处理后续变化。提示程序只监听 feedbackd 的模式变化，不重复写入档位。登录时若档位和原模式相同，无需弹窗。手动更改同一反馈模式也会显示提示。

## 构建和安装

在 Linux 文件系统中指定已有的 Phosh 构建目录、内置启动镜像的证据目录，以及新的输出目录。构建会用 `Module.symvers` 和配置比对编译树与目标内核，检查合并后的设备树。安装包只匹配目标的 `/sys/kernel/notes` 摘要，避免同版本号的其他临时内核误用模块。

```bash
base=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210
boot=build/mm-recovery-20261213/mm1
out=$(mktemp -d /opt/salami-build/hall-installed.XXXXXXXX)
sudo bash scripts/peripherals/build-peripheral-modules.sh "$base" "$out/modules" --hall-runtime
sudo bash scripts/peripherals/package-hall-installed.sh "$base" "$boot" "$out/modules" "$out/deb"
```

### F1.1 + USB 配套包

旧包与新内核的摘要不同。切换内核前用同一份编译基线和拨杆模块另行打包，保留旧包供回退。`$combined` 指向 [--f11-usb 的完整输出目录](phb110-f1-1-2026-12-14.md)，包含 `lab-F/boot.img`。传入该参数会核验镜像、内核标识、设备树、配置和符号表。只接受比原版多 `salami_mm_frame_done` 一个导出符号的已知版本。

```bash
sudo bash scripts/peripherals/package-hall-installed.sh "$base" "$combined" "$out/modules" "$out/deb-f11-usb" --f11-usb
```

拨杆服务仍只匹配一种内核。旧包在合并版上会跳过加载，回退内核时也需换回旧包。合并版配套包仍需实机验证。

### 安装

将 `$out/deb/` 或匹配新内核的 `$out/deb-f11-usb/` 下的 ARM64 包和 `SHA256SUMS` 复制到已核对型号、底包、解锁状态和槽位的手机，在手机的安装目录中执行以下命令。发行版反馈服务随 Phosh 登录启动，在已登录的桌面中安装时需要重新启动拨杆处理程序。本文链接的 `build/` 目录仅保存在建档电脑上。

```bash
sha256sum -c SHA256SUMS
sudo dpkg -i ./salami-hall-slider_arm64.deb
sudo systemctl daemon-reload
sudo udevadm control --reload
for node in /sys/class/input/event*; do
    if [ "$(cat "$node/device/name")" = qcom-spmi-haptics ]; then
        sudo udevadm trigger --action=change --settle "$node"
    fi
done
sudo systemctl enable --now salami-hall-slider.service
systemctl is-active salami-hall-slider.service
# 已登录 Phosh 时，以桌面用户执行
systemctl --user daemon-reload
systemctl --user restart fbd-alert-slider.service
systemctl --user is-active fbd-alert-slider.service salami-slider-osd.service
```

服务在登录前加载设备树覆盖，检查两路供电和芯片 ID，选择对应的驱动。该机为 MXM1120。udev 为活动会话授予拨杆访问权限，并建立 `/dev/input/salami-alert-slider`。实体复测可运行以下命令，依次拨到上、中、下，每档停留两秒。核对事件顺序、快速设置和屏幕提示。

```bash
sudo /usr/lib/salami/hall-slider/read-hall-slider /dev/input/salami-alert-slider 20 --require-all
busctl --user get-property org.sigxcpu.Feedback /org/sigxcpu/Feedback org.sigxcpu.Feedback Profile
```

## 回退

在已登录的 Phosh 会话中先关闭两个用户服务。系统服务停止后核对驱动和覆盖已卸载，再卸载包。内核对运行时修改的 `status` 和 `clock-frequency` 属性会报内存保留警告，避免在一次开机内反复装卸。正常使用每次启动只加载一次。

```bash
systemctl --user stop salami-slider-osd.service fbd-alert-slider.service
sudo systemctl disable --now salami-hall-slider.service
test ! -e /sys/module/salami_hall_runtime_overlay && test ! -e /sys/module/mxm1120_slider &&
    sudo dpkg --purge salami-hall-slider
sudo systemctl daemon-reload
sudo udevadm control --reload
systemctl --user daemon-reload
```

## 2026 年 12 月 14 日验证

最初的[内置系统检查](../build/hall-check-20261214/installed-desktop.log)显示 I²C9 禁用，没有输入节点和识别服务。[ARM64 QEMU 模拟测试](../build/hall-check-20261214/qemu-deb1.log)安装了实际 deb，确认其他内核被跳过。仅在测试副本内将摘要改为模拟内核的值，确认服务加载模拟 MXM1120、停用后总线恢复，再启动后 Phosh 依次进入静音、振动、响铃、静音。Phosh 日志记录了三次中文浮层调用。

第二轮[模拟启动](../build/hall-check-20261214/qemu-auto.log)在启动前解开同一个包并启用服务。测试目标沿用 multi-user.target 的拨杆依赖，模拟硬件在服务前就绪。在启动图形会话前已出现输入设备和 udev 访问标记，随后三个模式、提示和关机均通过。两轮均使用模拟器专用的内核摘要，手机包保留内置内核的摘要。

### PHB110 实机安装

北京时间 08:53，在已恢复的内置系统上[安装](../build/hall-check-20261214/installed-result.log) `salami-hall-slider 1+20261214004438`，启动标识前八位为 `40c88d6d`。安装前后 `boot_a` 的 SHA-256 均为 `cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071`。软件包 SHA-256 为 `547537a08c3f95d72970d4de9caa6bb75a1f07f4756febd297abc2a0e3f0fba2`。

- [实机检查](../build/hall-check-20261214/live-verified.log)确认两个地址 `0x0c/0x0d` 均读到 ID `0x9c`，MXM1120 配对，输入设备为 `/dev/input/event6`。服务为 enabled、active，拨杆和振动器分别有 alert-slider 和 vibra 标记。内核记录了前述两条覆盖移除警告。
- [重新加载用户服务配置](../build/hall-check-20261214/user-reloaded.log)后，图形会话依赖 `fbd-alert-slider`，其依赖中含 `salami-slider-osd`。当时用户仍在 Phrog 登录页。
- [08:54 的 60 秒观察](../build/hall-check-20261214/live-observe.log)发生在登录页，读到初始值 2（响铃）。这段采集先于机主操作，未记录到档位变化。安装期间没有为拨杆重启或重刷手机。

### 机主现场验收

机主随后实际拨动三段开关，确认切换正常，振动反馈也正常。实体三档和振动按机主反馈记为通过。逐档事件序列和三条中文浮层的日志来自 QEMU，现场未单独留存各档截图或事件序列。10:43 正常重启后约 119 秒，[实机采样](../build/phb110-volte-boot-20261214/mid-check.log)确认服务为 active、enabled，结果为 success。此轮使用 12 月 13 日内置版，未复核初始档位同步。
