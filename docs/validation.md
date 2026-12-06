# 验证记录

本文按轮次保留 2026-12-03 至 2026-12-05 的实测和模拟记录。设备为国行一加 11 PHB110，项目号 22811，原厂底包为 `PHB110_15.0.0.831(CN01)`。本节是 12 月 3 日通过已解锁的 Bootloader 在 A 槽执行 `fastboot boot` 的首批验证。[当前进度](status.md)

| 测试 | 结果 |
| --- | --- |
| 自编 RAM 探针 `probe-f0dde104-20261202T123559Z` | 手机运行 Linux `7.3.5-salami-probe`，通过 USB NCM 返回设备树和内核日志。探针自动重启，09:57 确认 ColorOS 完成开机。 |
| 上游 `v0.68-7.3.5` 原版维护镜像 | 11:28 读到构建编号 `salami-wireless-040` 和内核 `7.3.5-salami068`，USB 维护端口可达。六个 UFS 逻辑盘报告只读。11:31 超时回 Fastboot，执行普通重启后确认 ColorOS 完成开机。 |
| `phosh-f0dde104-20261203T021609Z` 桌面构建 | Ubuntu 26.04.1 LTS ARM64，Phosh 和 Phoc 0.54.0，Phrog 0.50.0。用 QEMU 通过虚拟 USB 盘切换根文件系统并启动至 Ubuntu 串口登录。最小测试盘改接为非 USB 块设备后，初始化脚本跳过同名分区并重启。 |

截至 12 月 3 日，真机 USB-C 供电、外置根和图形会话仍待测试。12 月 4 日至 5 日的真机结果见下文。[COS15 内刷前复核](#12-月-5-日-cos15-内刷前复核)

## 12 月 5 日 Phosh 日常应用

- 真机为 PHB110，内置 Ubuntu 构建 `phb110-ubuntu-userdata-20261205T050700Z`。用固定主机密钥的 USB SSH 复核 `/dev/sda14` ext4 根、A 槽启动镜像和只读 `modem_a`。基带有效数据的 SHA-256 与已验签的 ColorOS `PHB110_15.0.0.831(CN01)` OTA 一致。
- 从 Ubuntu 签名源安装清单中的 17 个应用，另装 Mozilla 签名源的 Firefox `161.0.1~build1` 和发布页 SHA-256 校验过的 LocalSend `1.19.0+65`。传入手机的离线包重新校验摘要，APT 模拟确认新增 114 个软件包、升级三个 Perl 依赖、移除零个软件包。安装后 `dpkg --audit` 和 `apt-get check` 通过。[应用清单](../config/phosh-apps.txt) · [实机安装日志](../build/phosh-apps-20261205T143041Z/phone-install.txt)
- 实机确认 19 个 `.desktop` 入口及其执行文件，Firefox 返回版本 `161.0.1`。Phosh 保持手机适配筛选，Firefox 和 LocalSend 两个启动器增加显示规则。Authenticator 和 Secrets 未纳入。GNOME Camera 已安装，拍照和录像仍待实机验收。[实机验证](../build/phosh-apps-20261205T143041Z/phone-verify.txt)
- Firefox 在隔离网络和临时用户配置中把本地页面渲染为 PNG。LocalSend 的可执行文件解析到全部共享库。实机当时的两个 V4L 节点均属于 Qualcomm Iris 视频编解码器。[应用试跑](../build/phosh-apps-20261205T143041Z/phone-app-smoke.txt)
- QEMU 用户态模拟在现有 ARM64 根文件系统的隔离副本中运行 Firefox 版本检查，并核对 LocalSend ARM64 包和两个启动器。[用户态模拟记录](../build/phosh-apps-20261205T143041Z/arm64-app-smoke.txt)

## 12 月 5 日至 6 日内置系统外设调试

国行 PHB110（项目 `22811`），ColorOS 15 `PHB110_15.0.0.831(CN01)` 底包，内置 Ubuntu 构建 `phb110-ubuntu-userdata-20261205T050700Z`，内核 `7.3.5-salami-phosh-adsp`。从固定主机密钥的 USB SSH 接入。当前根为 `/dev/sda14` ext4，`boot_a` 的镜像范围与安装记录的 SHA-256 一致，保留的 `dtbo_a` 和 `vendor_boot_a` 与本机原厂归档逐字节相符。运行中的 Linux 本轮未提供解锁状态字段。读取原厂 `vendor_a` 和 `odm_a` 时校验了 `super` 的分区表摘要，使用只读映射及只读挂载，提取后卸载。原厂二进制留在本机。 [身份核对](../build/hardware-peripherals-20261205/phone-preflight.log) · [原厂启动分区校验](../build/hardware-peripherals-20261205/stock-and-seat.log) · [原厂文件盘点](../build/hardware-peripherals-20261205/live-stock-files.log)

| 项目 | 本轮观察与下一项验证 |
| --- | --- |
| 振动 | ARM64 测试程序上传 120 毫秒、幅度 `12288` 的 `FF_RUMBLE`，播放、停止和释放均返回成功。在 `/run` 加入临时 `udev` 规则后，活动桌面 UID 可以打开马达节点，已运行的 `feedbackd` 持有该节点，`button-pressed` 请求返回成功。下一镜像已接入同一规则，冷启动和手感待验。 [强制反馈日志](../build/hardware-peripherals-20261205/vibration.log) · [Phosh 会话日志](../build/hardware-peripherals-20261205/desktop-vibration.log) |
| 手电筒 | `leds-qcom-flash` 的低档亮度完成 `0 → 1 → 0`，三个阶段均无驱动故障标志。现有设备名是 `white:flash-0`，本机 Phosh 的查找规则是 `*:torch` 与 `*:flash`。Phosh 构建移除唯一 LED 的功能编号，DTB 已编译并复核，快速设置开关和实际发光仍待实机验收。 [真机日志](../build/hardware-peripherals-20261205/torch.log) · [设备树修正](../patches/phosh-torch-name.patch) |
| 三段拨杆 | 原厂 Kalama DTBO 的霍尔总线对应主线 `i2c9`，原厂同时列有 IST8801 和 MXM1120 两种器件。IST8801 候选接到原厂同组的 `L1B` 1.800 V、`L2B` 3.008 V。候选驱动修正轮询与卸载争锁、解绑和失败路径的供电回退，编出了匹配当前内核 ABI 的模块及独立 DTB。待用真机芯片 ID 确认器件，再验证三个档位、Phosh 反馈模式和卸载后的回退。 [校验输出目录](../build/hardware-peripherals-20261205/) |
| 自动亮度与旋转 | 低档手电完成开关，三个阶段都没有 IIO 照度通道。原厂 `sscrpcd` 使用 `sensorspd`；Linux FastRPC 传感器域附着成功。Ubuntu `hexagonrpcd` 0.4.0 收到 DSP 文件请求，但拒绝注册表临时文件写入。带注册表写入支持的公开候选在同一次启动中打开了 ADSP FastRPC，500 份 RAM 注册表副本未观察到变化，QRTR 服务 400 仍无实例。待确认传感器域的首次初始化和服务发布，再测 lux、三轴读数、实际亮度和方向。 [手电对照](../build/hardware-peripherals-20261205/ambient-light-torch.log) · [发行版服务试验](../build/hardware-peripherals-20261205/live-sensor-daemon.log) · [公开候选复测](../build/hardware-peripherals-20261205/live-sensor-daemon-pr27-diagnostics.log) |
| NFC | 核对原厂 `SN110T`、`i2c0` 地址 `0x28`、VEN 30、FWDL 59、IRQ 55、`L15B` 1.8 V 和 `BBCLK2`。编出了管理原厂电源和时钟的匹配内核模块及独立设备树，NFC 节点保持禁用。待验证控制器注册、启停、IRQ 空闲计数及读卡。 [原厂引脚与时钟](../build/hardware-peripherals-20261205/check-nfc-sensors.txt) |
| 摄像头 | 从现机的原厂 ODM 校验并解析了 IMX890、IMX581、IMX709 和 S5K3P9 四份 CamX 配置。现机两个 V4L 节点为 Iris 编解码器。首镜头的 IMX890 模块和独立 DTB 已构建，对照了 CCI0、CSIPHY2、MCLK2 和 GPIO 117。原厂主摄五路电源使用实际 sensor0 的电压设定，候选相机节点禁用。待验上电、芯片 ID 和出图。 [四个镜头的解析摘要](../build/hardware-peripherals-20261205/camera-descriptors.txt) · [主摄原厂电源](../build/hardware-peripherals-20261205/check-main-camera-rails.txt) |

本轮在同一次启动中完成。收尾时 USB SSH 可用，手电亮度为 0，ADSP 与基带保持运行，临时原厂挂载、映射和传感器服务均已清理。传感器公开候选固定到 `40e50412812adce9dddc2be9a4510ebce05eef89`，其缓冲区、文件系统和 RPC 三项测试在 ARM64 QEMU 通过。正常 Phosh 构建 `phosh-adsp-f0dde104-20261205T155232Z` 的配套内核包为 `1+salami20261205T155232Z`，启动镜像 SHA-256 为 `d5757950f7b1ca005ff7a27304f9a1fcb640142853db70e01f982e931febc4c8`，AVB 验证通过。完整根文件系统仍在构建时只记录配套内核和独立候选的验证结果。 [收尾实测](../build/hardware-peripherals-20261205/phone-health-final.log) · [HexagonRPC 公开候选](https://github.com/linux-msm/hexagonrpc/pull/27) · [独立候选校验清单](../build/hardware-peripherals-20261205/HARDWARE-CANDIDATE-SHA256SUMS)

使用现用 `7.3.5-salami-phosh-adsp` 内核在 ARM64 QEMU 通过 USB 根启动测试夹具。内核模块连续两次加载和撤销设备树覆盖，覆盖加载时设备树节点和对应平台设备均出现，撤销后均消失。NFC 总线与控制器待真机验证。 [QEMU 日志](../build/hardware-peripherals-20261205/overlay-trial/qemu-overlay.log)

### 12 月 6 日外设候选复核

- 原厂 `nxp-nci.ko` 以 `IRQF_TRIGGER_HIGH` 请求 NFC 中断，注册后立即屏蔽。候选按同样的高电平模式，仅在控制器工作时启用中断，对连续空读设限，退出时先停中断线程再注销设备，并让 NCI 的关闭回调自行取得锁。按现用内核 ABI 编译两个模块。ARM64 QEMU 从 USB 根加载候选和依赖，连续两次启用预先禁用的模拟 I²C 节点，撤销后节点恢复 `disabled`，平台设备和模拟 NFC 子节点消失，最后卸载模块。内核提示覆盖现有 `status` 属性时会保留内存。PHB110 覆盖与基线 DTB 的离线合并确认 a80000 总线、GPIO、电源、时钟和本地引脚引用均指向预期节点。本轮未在真机加载覆盖，控制器启停和读卡待测。 [原厂中断参数](../build/hardware-peripherals-20261205/stock-nfc-irq-assembly.txt) · [QEMU 日志](../build/hardware-peripherals-20261205/overlay-trial/qemu-nfc-overlay.log) · [DTB 合并校验](../build/hardware-peripherals-20261205/overlay-trial/phb110-overlay-check.txt) · [一加原厂 NFC 配置](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/oneplus/sm8550_v_15.0.0_oneplus11/kernel_platform/qcom/proprietary/devicetree/oplus/nfc/salami_nfc_es1.dtsi)
- 自动亮度与旋转复核了 5 份原厂基础 DTB 和 9 份 PHB110 DTBO 条目。`oplus,sensor-devinfo` 没有逐器件子节点。经 `vendor_dlkm_a` 只读取出的 `oplus_sensor.ko` 确认分配全局 SMEM 项 `130`，并将 `5236` 字节清零，与一加公开的 COS15 驱动一致。隔离候选仅在 Salami 的 SM8550 ADSP 解除复位前执行，并保留已存在的共享内存项。原构建会话停止后，沿用同一目录中的对象文件完成 `probe-adsp-ssc-smem-f0dde104-20261205T172851Z`。五件产物通过 SHA-256，启动镜像通过 AVB 核验。该内核在 ARM64 QEMU 到达 RAM `/init`，未执行 Salami 专用初始化。待真机核对 SSC 服务 400、照度和加速度。 [原厂模块摘要](../build/hardware-peripherals-20261205/stock-sensor-modules.log) · [分配参数](../build/hardware-peripherals-20261205/sensor-stock-smem-assembly.txt) · [探针校验](../build/hardware-peripherals-20261205/ssc-probe-build-checksums.txt) · [探针 QEMU 日志](../build/hardware-peripherals-20261205/ssc-probe-qemu.log) · [一加原厂驱动](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/oneplus/sm8550_v_15.0.0_oneplus11/vendor/oplus/sensor/kernel/qcom/sensor/oplus_sensor_devinfo.c)
- 完整 Phosh 构建 `phosh-adsp-f0dde104-20261205T155232Z` 在生成内核包和 rootfs 后，封装进程在写入来源与校验清单前退出。现用脚本语法检查通过。从同一输出目录核对内核包版本、启动镜像、ADSP 清单、振动权限规则和压缩归档，补齐来源与校验清单，八件交付文件的 SHA-256 均通过。`verify-phosh.sh` 通过 ARM64 软件包检查和三轮 QEMU 回归。虚拟机拒绝同名非 USB 根和缺少发行版标记的 USB 根，挂载有效 USB 根并到达 `salami-phosh login:`，两种用于保护核对的磁盘摘要一致。 [交付校验](../build/hardware-peripherals-20261205/phosh-build-checksums.txt) · [Phosh 回归日志](../build/hardware-peripherals-20261205/phosh-qemu-run.log)
- 三段拨杆在 ARM64 QEMU 使用同 ABI 的 IST8801 候选和模拟 I²C 设备。只读识别工具分别认出了模拟的 IST8801 与 MXM1120 地址对。IST8801 候选两轮均逐档看到 `ABS_SND_PROFILE` 事件，且 `EVIOCGABS` 读回一致。已打开 evdev 的读进程在解绑时收到设备移除，单颗响应不会注册拨杆，两颗恢复后重新注册。新 udev 规则根据 I²C 父驱动标记拨杆，保留 feedbackd 0.8.9 要求的 `Alert slider` 名称。完整 Ubuntu QEMU 副本读取到 `FEEDBACKD_TYPE=alert-slider` 与 `uaccess`，发行版 `fbd-alert-slider` 打开 evdev，D-Bus 按档位返回 `full → silent → quiet → full`。此回归使用隔离的会话总线，真机芯片型号、档位方向和活动桌面访问待测。 [驱动 QEMU 日志](../build/hardware-peripherals-20261205/hall-trial/qemu-hall.log) · [反馈档位 QEMU 日志](../build/hardware-peripherals-20261205/hall-trial/qemu-feedbackd.log) · [原厂模块摘要](../build/hardware-peripherals-20261205/stock-sensor-modules.log) · [MXM1120 寄存器说明](https://static.chipdip.ru/lib2/a/851/DOC063851499.pdf#page=18)
- 主摄编译成两套独立候选 DTB。一套启用 IMX890 和 CCI0，用于先验证芯片 ID，另一套另启 CAMSS，供验证出图。解析 DTB 复核了 `0x1a`、五路 PM8010 电源、19.2 MHz MCLK2、复位 GPIO 117 和通向 CSIPHY2 的三路 C-PHY 链路。当前包清单中已有 GNOME Camera、GStreamer libcamera、PipeWire 和 WirePlumber。下一镜像增加 WirePlumber 使用的 `libspa-0.2-libcamera`，ARM64 软件包从 Ubuntu 签名源下载并验证，依赖模拟只需新增这一个包。上电、ID 和画面待真机验证。 [候选设备树校验](../build/hardware-peripherals-20261205/camera-stage-verification.txt) · [Ubuntu 包校验](../build/hardware-peripherals-20261205/camera-spa-package.log) · [WirePlumber 摄像头后端](https://pipewire.pages.freedesktop.org/wireplumber/daemon/configuration/video.html)
- 通过 USB SSH 只读复验启动镜像、原厂 DTBO 和 `vendor_boot_a` 的摘要。现机启动盘 GPT 的表头与分区表 CRC 通过，`boot_a` 是当前唯一 active 且可启动的槽。`devinfo` 不符合可识别的公开布局，`misc` 无有效的 AOSP 槽记录。解锁状态仍需直接复验，真机保持原开机状态。 [真机只读取证](../build/hardware-peripherals-20261205/live-boot-state.log) · [Qualcomm 槽位实现](https://github.com/SHIFTPHONES/android_bootable_bootloader_edk2/blob/sos-3.x/QcomModulePkg/Library/BootLib/PartitionTableUpdate.c#L1287)
- 已校验的本机原厂 `persist` 中，`alsps_platform.config` 记录总线实例 2、IRQ 16、`slave_config=70`。加速度相关注册表保留 ICM4x6xx、BMI26x 和 LSM6DSV 条目。此证据用于下一次 SSC 初始化对照，实际器件由传感器服务的枚举和实时读数确认。 [原厂总线字段](../build/hardware-peripherals-20261205/ssc-factory-layout.txt)
- 前一套 RAM 探针把 FastRPC 和闪光灯驱动编成模块，启动时无法使用这两项。新探针把两项编进内核，并内置已校验的 ARM64 `ssccli`、`qrtr-lookup`、传感器文件服务和同底包的工厂配置。采样仅在 Salami 上执行，从 RAM 副本读取工厂配置。发现 QRTR 服务 400 后记录三轴加速度及三组照度，中间以最低档短时点亮手电。模拟设备验证了采样、手电超时后恢复关灯、已点亮时保持原状态和服务未发布时退出。背面闪光灯能否照到前方光感取决于环境反射，实机读数待测。 [采样脚本](../scripts/initramfs/ssc-evidence.sh) · [隔离测试日志](../build/hardware-peripherals-20261205/ssc-evidence-fixture.log) · [工具运行库](../build/hardware-peripherals-20261205/ssccli-linkage.txt)
- 新探针 `probe-adsp-ssc-measurement-f0dde104-20261205T182901Z` 的启动镜像 SHA-256 为 `131aedeff860d9d752866d7f5e6227fab079b6a12e65fbd55f0de69d0cfdf247`。五件产物通过 SHA-256，启动镜像通过 AVB 核验，FastRPC、QRTR、闪光灯与相关电源驱动为内建。ARM64 QEMU 启动至 `/init`，识别到通用机器后跳过 Salami 采样。带原厂配置的镜像与源清单保存在本机受控的 Linux 构建目录。 [校验记录](../build/hardware-peripherals-20261205/ssc-measurement-build-checksums.txt) · [内核配置检查](../build/hardware-peripherals-20261205/ssc-measurement-kconfig.txt) · [ARM64 QEMU 日志](../build/hardware-peripherals-20261205/ssc-measurement-qemu.log)
- Ubuntu 签名源的 `iio-sensor-proxy` 3.8 未编入 SSC 后端。单独从 Debian 签名源提取 ARM64 3.9 候选并在 QEMU 用户态解析到配套 Ubuntu 运行库。候选通过 `net.hadess.SensorProxy` 提供桌面接口，默认匹配 ADSP 的光感和指南针。加速度与距离后端已编入，仍需对应的设备规则和真机读数。配套 Phosh 0.54.0 源码确认亮度管理器监听照度，旋转管理器订阅同一接口的方向属性。此轮只检查隔离副本。 [候选校验与运行库](../build/hardware-peripherals-20261205/ssc-desktop-path.log) · [Phosh 源码核对](../build/hardware-peripherals-20261205/phosh-sensor-path.log) · [3.9 发布记录](https://codegraph.jelmer.uk/iio-sensor-proxy/3.9-1/NEWS)
- 手电筒在配套 Ubuntu 的 ARM64 QEMU 副本上加载两个模拟 LED。Phosh 0.54.0 使用的 GUdev 规则跳过 `white:flash-0`，选中 `white:flash`。普通登录用户经真实 logind `SetBrightness` 完成 `0 → 1 → 0`，旧节点保持 0。试验通过，实机快速设置和发光待验。 [手电筒 QEMU 日志](../build/hardware-peripherals-20261205/torch-trial/qemu-torch.log)
- Ubuntu Resolute 签名源没有 `neard` ARM64 候选。从 Debian 签名源提取的 0.20-3 在配套 Ubuntu 运行库下通过 `nfctool --help` 和 `neard --version`，可供后续列出 NCI 控制器和以 initiator 模式轮询测试标签。控制器上电和实卡读取待真机验证。 [NFC 验收工具校验](../build/hardware-peripherals-20261205/nfc-tools.log) · [nfctool 手册](https://manpages.debian.org/unstable/neard-tools/nfctool.1.en.html)
- 主摄下一版 Phosh 增加 Ubuntu 签名源的 `libcamera-ipa`，启动时加载 `system_heap`，向活动本地会话授予 `/dev/dma_heap/system` 访问。Ubuntu `libcamera` 0.7.0 的 `qcom-camss` 路径启用了软件 ISP，缺少 IMX890 专用调优时会使用通用配置。ARM64 QEMU 已验证自动加载和 udev 标记，`seat0` 的普通登录用户可分配 DMA 缓冲，无会话测试账户无法写入。使用 VIMC 虚拟相机，`cam` 取得三帧 1920×1080 图像，GStreamer 直接从 libcamera 和经 PipeWire 各取得三个 640×480 缓冲。实机 ISP、取帧和 GNOME Camera 仍待测。 [会话权限 QEMU 日志](../build/hardware-peripherals-20261205/camera-trial/qemu-camera-seat.log) · [QEMU 取帧日志](../build/hardware-peripherals-20261205/camera-trial/qemu-camera-pipewire.log) · [Ubuntu libcamera 源码核对](../build/hardware-peripherals-20261205/camera-trial/libcamera-sensor-check.log) · [Ubuntu libcamera 测试计划](https://ubuntu.com/project/docs/maintainers/test-plans/desktop-team/Libcamera/)
- 基于已校验的 `phosh-adsp-f0dde104-20261205T155232Z` 外置 Phosh 内核，封装了 `boot-camera-identify.img` 和 `boot-camera-stream.img`，并用同一内核构建目录重新生成 `imx890.ko`。解包逐字节比对两个候选的内核和对应 DTB，核对 Android v4 启动头，AVB 和产物 SHA-256 全部通过。识别镜像用于验证驱动读取芯片 ID `0890`，取帧镜像另启用 CAMSS。两套均走外置根临时启动路径，待实机回退条件具备后验证。 [封装校验日志](../build/hardware-peripherals-20261205/camera-trial/camera-package-check.log) · [本机构建目录](../build/hardware-peripherals-20261205/camera-trial/camera-package-path.txt)
- 核对同一 COS15 的 QTech IMX890 描述符和一加公开枚举，确认五路相机电源先按 VANA、CUSTOM1、VDIG、VIO、CUSTOM2 的顺序启用，再开 MCLK 和释放复位。原候选使用的 `regulator_bulk_enable()` 会并发启动电源。独立 IMX890 模块改为依次开启五路、保留原厂等待间隔，在任一电源或时钟失败后逆序撤销已开启的电源。编译后用模拟驱动调用覆盖成功路径及六种失败位置。实机上电仍待验证。 [候选补丁](../patches/salami-imx890-power-up.patch) · [原厂顺序与失败回退验证](../build/hardware-peripherals-20261205/camera-trial/imx890-power-check.log) · [一加原厂电源枚举](https://raw.githubusercontent.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/oneplus/sm8550_v_15.0.0_oneplus11/vendor/qcom/opensource/camera-kernel/drivers/cam_sensor_module/cam_sensor_utils/cam_sensor_cmn_header.h)
- 将同一份 `imx890.ko` 放进 ARM64 QEMU 的外置根，模拟 I²C 设备仅响应 16 位芯片 ID 寄存器 `0x0016`。驱动拒绝 `0x0891`，接受 `0x0890` 后成功绑定，卸载时绑定和虚拟设备均清理。此测试未接入物理 CCI 和 CAMSS。 [芯片识别 QEMU 日志](../build/hardware-peripherals-20261205/camera-trial/qemu-camera-id.log)
- 新的 Phosh 根文件系统在 `mmdebstrap` 安装软件包时因总线错误中止。Windows `C:` 当时只剩约 178 MiB，WSL 随后报告 I/O 错误、只读回退和 `WSL_E_DISK_CORRUPTED`。主摄候选在异常前通过校验，恢复后的校验如下。 [构建中断日志](../build/hardware-peripherals-20261205/camera-trial/camera-rootfs-run.log) · [异常前的 SHA-256 清单](../build/hardware-peripherals-20261205/camera-trial/camera-SHA256SUMS.txt)

### Windows 与 WSL 恢复后的复验

- WSL 停用时从 Windows 只读访问 `ext4.vhdx`，按故障前清单重验主摄候选、SSC RAM 探针及完整 Phosh 基线，包含配套内核包和根文件系统归档。主摄的两套临时启动镜像、DTB 和模块另做本机压缩包，解压流再次通过所有 SHA-256。SSC 探针归档存放在当前用户及管理员可访问的受控目录。 [主摄恢复包](../build/hardware-peripherals-20261205/camera-trial/camera-verified-recovery.zip) · [恢复校验脚本](../build/hardware-peripherals-20261205/recover-windows.py)
- Windows ARM64 QEMU 使用已核对的主摄内核和同一份 IMX890 驱动，模拟总线再次拒绝 `0x0891`、绑定 `0x0890`，卸载后关机。SSC 镜像到达 `/init`，在通用硬件上触发 Salami 采样保护条件。 [主摄识别复验](../build/hardware-peripherals-20261205/camera-trial/qemu-camera-id-windows.log) · [SSC 启动复验](../build/hardware-peripherals-20261205/ssc-windows-qemu.log)
- 无损压缩本机 58 个 QEMU 程序，逐个确认 SHA-256 一致，Windows 释放约 392 MiB。随后 WSL 和工作区恢复读写挂载。三组本轮临时相机测试根和虚拟盘回收 WSL 内部约 29 GiB，Windows 宿主仍只剩约 410 MiB。新的完整 Phosh 根镜像仍待重建。 [空间回收日志](../build/hardware-peripherals-20261205/windows-reclaim-camera-space.log)
- 在已校验完整 Phosh 基线的临时写层中实际安装 Ubuntu 的 `libcamera-ipa` 和 `libspa-0.2-libcamera`。`dpkg --audit` 和 `apt-get check` 通过。检查了 IPA、PipeWire 后端、`system_heap` 自动加载配置，以及同配套内核的 `imx890.ko` 依赖解析，并从基线路径复核了原文件状态。 [相机安装复验](../build/hardware-peripherals-20261205/camera-trial/camera-overlay-install.log) · [Ubuntu 相机包校验清单](../build/hardware-peripherals-20261205/camera-trial/ubuntu-packages/SHA256SUMS)
- ARM64 QEMU 使用同一内核的 `/dev/virtual_nci` 跑原生 NFC 自测试，NCI 1.0、2.0 的初始化、轮询、Type 4 标签读取和反初始化共 8 项通过。候选 ARM64 `nfctool` 在配套 Ubuntu 运行库下也枚举到了虚拟控制器。PHB110 的 SN110T 供电、中断和实卡读取仍待验收。 [NCI 内核及用户态回归日志](../build/hardware-peripherals-20261205/overlay-trial/qemu-nci-userspace.log)

### 12 月 6 日振动的会话权限与反馈回归

- 在 ARM64 QEMU 中从只读 Ubuntu Phosh 构建基线生成 RAM 试验盘，应用仓库的 `70-salami-feedbackd.rules`。模拟输入设备沿用 PHB110 驱动的名称、总线类型和强制反馈能力。设备自身的 add 事件得到 `ID_INPUT=1`、`FEEDBACKD_TYPE=vibra` 和 `uaccess`。活动 `seat0` 的普通 `salami` 用户能读写 evdev，独立账户 `nobody` 的写权限检查未通过。试验盘单独屏蔽虚拟机中卡住的通用 udev 扫描。 [QEMU 运行记录](../build/hardware-peripherals-20261205/haptic-trial/qemu-haptic.log) · [试验入口](../build/hardware-peripherals-20261205/haptic-trial/verify-qemu.sh)
- 用 Ubuntu 的 feedbackd `0.8.9-1` 经会话 D-Bus 首次激活服务。模拟驱动收到主增益 `49152`，正常模式的 `button-pressed` 和安静模式的 `button-released` 分别送到内核 `7 ms / 4369` 和 `12 ms / 10922` 的正弦效果，两轮均收到停止和释放。数值是内核转换后的强度参数。静音模式的按键请求未产生播放。初版夹具遗漏了已声明的增益回调，虚拟机在反馈服务初始化时出错，补齐回调后通过。PHB110 上短脉冲的实际触感及重启后的 Phosh 界面反馈仍待验收。 [失败夹具记录](../build/hardware-peripherals-20261205/haptic-trial/qemu-haptic-incomplete-fixture.log) · [通过日志](../build/hardware-peripherals-20261205/haptic-trial/run.log)
- 补测实际界面触发路径。ARM64 QEMU 在活动 `seat0` 运行发行版 Phosh 0.54.0、Phoc 和 feedbackd 0.8.9-1，经 GTK 无障碍接口激活快捷设置里的实际手电筒按钮。由会话 D-Bus 设置三个反馈档位。正常和安静档的每次按钮操作各触发一次 `7 ms / 4369` 的正弦效果，收到停止和释放。静音档仍能开关模拟手电，模拟马达的播放、停止、释放计数均未增加，虚拟机正常关机。PHB110 当前设备树的马达标称周期为 `7692 µs`，真机短脉冲手感待验。 [Phosh 图形回归](../build/hardware-peripherals-20261205/haptic-trial/qemu-phosh-haptic.log) · [试验入口](../build/hardware-peripherals-20261205/torch-trial/verify-ui-qemu.sh) · [板级马达参数](../references/oneplus11-mainline-linux/kernel/sm8550-oneplus-salami.dts)

### 12 月 6 日振动 PMIC 播放状态回读

- 为 PHB110 项目 `22811` 及 ColorOS `PHB110_15.0.0.831(CN01)` 单独封装 `probe-haptic-pmic-20261206T020815Z`。保留 PM8550B 的原设备树参数 `1720 mV`、`7692 µs`，候选驱动增加只读寄存器回读。探针在 RAM 中发出已于该机验证提交的 `120 ms`、幅度 `0x3000` 的 `FF_RUMBLE`，分别记录初始、播放中和自动停机后的使能位、播放位与幅度，经维护 HTTP 端点提供 `/haptic.txt`。 [驱动回读补丁](../patches/salami-haptics-playback-state.patch) · [用户态读取入口](../scripts/probes/read-haptic-playback.c) · [本机镜像位置](../build/hardware-peripherals-20261205/haptic-trial/haptic-pmic-output-path.txt)
- ARM64 QEMU 加载镜像内的 `qcom-spmi-haptics`，由模拟 PMIC 提供寄存器。实际输入路径令播放寄存器 `0x00 → 0x81 → 0x00`，幅度读回 `0x1f`。运行时挂起后模块使能位也清零。模拟写入 `PLAY_EN` 返回 `-EIO` 时，输入已接收请求，探针正确报告未观察到播放。撤销故障后再次通过回读及停机，最后卸载驱动与夹具。首轮纠正了夹具分配 IRQ 0 的问题，另一轮确认该版本输入设备拒绝直接提交未声明的 `FF_SINE`，改用现机已验证的 `FF_RUMBLE`，由输入核心完成转换。 [通过日志](../build/hardware-peripherals-20261205/haptic-trial/haptic-pmic-evidence/qemu-module-abi.log) · [IRQ 夹具对照](../build/hardware-peripherals-20261205/haptic-trial/haptic-pmic-evidence/qemu-invalid-fixture-irq.log) · [波形声明对照](../build/hardware-peripherals-20261205/haptic-trial/haptic-pmic-evidence/qemu-direct-sine-unadvertised.log)
- 启动镜像 SHA-256 为 `7c96c0bb4db0cd35e7c297a20548c7f6486c5fcecc999dc1b36ec5b274a76be0`。镜像通过 Android v4、AVB 与配套文件校验。原样镜像在通用虚拟机跳过硬件动作，在 `/init` 后 `180.03` 秒重启，同名 USB 测试盘摘要一致。PHB110 的实际寄存器读回和马达的机械振动仍待验证。 [打包与校验](../build/hardware-peripherals-20261205/haptic-trial/haptic-pmic-package.log) · [自动回退](../build/hardware-peripherals-20261205/haptic-trial/haptic-pmic-qemu.log)

### 12 月 6 日 Phosh 手电筒快捷设置回归

- 从现有 Ubuntu 26.04.1 ARM64 Phosh 基线生成隔离的 USB 根测试盘。活动 `seat0` 的普通用户运行发行版 Phoc 和 Phosh 0.54.0，由虚拟指针展开快捷设置，经 GTK 无障碍接口两次触发实际手电筒按钮。真实 logind 对模拟 `white:flash` 执行 `0 → 15 → 0`，其中 `15` 是测试 LED 的最大亮度。模拟旧节点 `white:flash-0` 全程保持 0。 [快捷设置 QEMU 日志](../build/hardware-peripherals-20261205/torch-trial/qemu-torch-ui.log) · [试验入口](../build/hardware-peripherals-20261205/torch-trial/verify-ui-qemu.sh)
- 测试登录通过 PAM 继承的 `CAP_WAKE_ALARM` 曾使 Bubblewrap 拒绝启动 GTK 的图标加载器。只在 QEMU 测试进程启动前清除继承与环境能力，Bubblewrap 自检和 Phosh 加载通过。PHB110 先前已完成低档 `0 → 1 → 0` 并检查驱动故障标志。修正 LED 名称后的图形开关、实际发光与最高档温升待真机验收。 [启动复测日志](../build/hardware-peripherals-20261205/torch-trial/qemu-torch-ui-shell-ready.log) · [真机低档记录](../build/hardware-peripherals-20261205/torch.log)

### 12 月 6 日手电筒 PM8550 通道故障回归

- 复用 `7.3.5-salami-probe-adsp-ssc-smem` 的 ARM64 内核，通过 Salami 设备树同样的 `<1>, <2>` 和 `500000 µA` 参数，让实际 `leds-qcom-flash` 驱动绑定 QEMU 中的模拟 PM8550 寄存器。`white:flash` 写入低档 `1` 后，模块使能和双通道读回为 `0x80/0x03`，两个通道均使用 `5 mA` 的最低档位，闪光计时器关闭。注入温度状态位后，`flash_fault` 报 `controller-over-temperature`。撤销注入、关灯后，模块和通道均读回零。 [寄存器夹具](../build/hardware-peripherals-20261205/torch-trial/pmic-fixture.c) · [验证入口](../build/hardware-peripherals-20261205/torch-trial/verify-pmic.sh)
- 注入通道使能写入 `-EIO`。旧驱动留下 `0x80/0x00`，修复后实测为 `0x00/0x00`。移除注入后，模拟灯可以按 Phosh 请求的最大亮度重新开启，两个通道的目标值均为 `0x31`，再次关灯及卸载均成功。标准构建入口应用回退补丁，并把补丁 SHA-256 写入来源清单。实体手电的快捷设置、发光和温度仍待使用新镜像在 PHB110 `PHB110_15.0.0.831(CN01)` 上验收。 [修复前 QEMU 日志](../build/hardware-peripherals-20261205/torch-trial/qemu-pmic-baseline.log) · [修复后 QEMU 日志](../build/hardware-peripherals-20261205/torch-trial/qemu-pmic-patched.log) · [回退补丁](../patches/salami-torch-enable-rollback.patch)
- 反编译 `phosh-peripherals-20261205T155157Z` 交付镜像所附的原样 DTB，发现 `function-enumerator=<0>` 仍在。参考打包脚本会从参考目录向内核树再复制一次 DTS。标准构建现将命名补丁应用到实际被两次复制的参考 DTS，并登记该补丁的 SHA-256。交付验证从 Android 启动镜像抽出 DTB，检查白色闪光灯仍绑定通道 1、2，且不带功能编号。 [命名补丁](../patches/phosh-torch-name.patch) · [启动镜像检查](../build/hardware-peripherals-20261205/torch-trial/check-phosh-pmic-image.py)
- 后续标准 Phosh 验证调用仓库内的启动镜像检查。旧交付镜像因功能编号存在而被拒绝。本轮重建的 `boot.img` 通过，两个通道保持 `<1 2>`，启动镜像 SHA-256 为 `6a22b0c076b328029ac4d10d29d077208bee282506257dbe13d05eada3133fee`。再从同一次构建生成的 `.deb` 抽取 `led-class-flash` 和 `leds-qcom-flash`，在打包内核的 QEMU 测试副本重复低档、过温回读、使能故障、恢复和卸载，均通过。 [标准 Phosh 验证](../scripts/verify-phosh.sh) · [DTB 检查](../scripts/verify-phosh-torch.py) · [打包模块回归](../build/hardware-peripherals-20261205/torch-trial/qemu-pmic-packaged.log)
- 同一轮重建的内核及内核包中的两个闪光灯模块已接到既有 Ubuntu 26.04.1 Phosh 根的隔离副本。ARM64 QEMU 在普通 `seat0` 用户会话里点击两次实际 Phosh 快捷设置按钮。Phosh 选中 `white:flash`，亮度到 `255` 时模拟 PM8550 读回 `module=0x80`、`channels=0x03`，关灯时亮度、模块和通道均归零。虚拟的旧名节点 `white:flash-0` 始终为零。虚拟机正常关机。此轮使用既有用户空间和模拟 PMIC 寄存器。 [桌面与打包驱动联动](../build/hardware-peripherals-20261205/torch-trial/phosh-torch-pmic-20261206T022707Z/qemu-torch-pmic-staged-ui.log)

### 12 月 6 日 IMX890 识别 RAM 临时镜像

- 在 `7.3.5-salami-probe-adsp-ssc-smem` 基线上封装 `probe-imx890-identity-20261205T211658Z`，供 PHB110 项目 `22811` 的 COS15 `PHB110_15.0.0.831(CN01)` 底包试机。镜像从 RAM 启动，设备树仅启用 CCI0 的主摄总线和地址 `0x1a`，CAMSS 保持禁用。复核五路 PM8010 电源、19.2 MHz MCLK2、GPIO 117 和端点引用，同时从同一份相机配置复编两阶段 DTB，识别版与镜像内逐字节一致。镜像通过 Android v4 启动头、附加 DTB、AVB 数据摘要和 SHA-256 校验。镜像 SHA-256 为 `a431087a094a68959c4e9a721968b28780f1bddc48d5b451c683fec55f7f06d1`。 [WSL 镜像位置](../build/hardware-peripherals-20261205/camera-trial/imx890-ram-output-path.txt) · [封装记录](../build/hardware-peripherals-20261205/camera-trial/imx890-ram-package.log) · [两阶段 DTB 校验](../build/hardware-peripherals-20261205/camera-trial/imx890-shared-dtb.log) · [Linux CCI 设备树绑定](https://github.com/torvalds/linux/blob/master/Documentation/devicetree/bindings/i2c/qcom%2Ci2c-cci.yaml)
- ARM64 QEMU 用交付内核的 RAM shell 测试副本加载及卸载镜像内的 CCI 模块，再从只读虚拟盘加载模拟 I²C 适配器。识别探针拒绝 `0x0891`，连续两次接受 `0x0890`，均进入运行时挂起，解除绑定并卸载媒体模块后模拟电源的引用数恢复。用原样镜像启动时，通用机器跳过探针，同名 `salami_phosh_usb` 测试盘摘要一致，虚拟机在 `/init` 开始后 `180.03` 秒重启。 [识别及清理回归](../build/hardware-peripherals-20261205/camera-trial/imx890-ram-evidence/qemu-module-abi.log) · [回退验证](../build/hardware-peripherals-20261205/camera-trial/imx890-ram-verification.log)
- 首次真机临时启动仍需按现机回退路径安排。探针把结果写到 RAM 的 `/run/evidence/imx890.txt`，维护 HTTP 端点可读取 `/imx890.txt`。实机待验 CCI 枚举、芯片 ID、运行时断电及返回 A 槽 Ubuntu，CAMSS 取帧仍是独立的后续阶段。 [识别脚本](../scripts/initramfs/imx890-evidence.sh) · [现机回退路径](#这台-phb110-的回退路径)

### 12 月 6 日 IMX890 首帧 RAM 临时镜像

- 在已校验的 `7.3.5-salami-probe-adsp-ssc-smem` 上封装 `probe-imx890-stream-20261205T212821Z`，用于 PHB110 项目 `22811`、底包 `PHB110_15.0.0.831(CN01)` 的主摄取帧。沿用识别探针核对过的电源和 CCI0，另启用 CAMSS。按本版内核的媒体实体及端口配置 CSIPHY2 → CSID0 → VFE0 RDI0，取一帧 4096×3072 的 packed BGGR RAW10（`pBAA`）。ARM64 `media-ctl` 和 `v4l2-ctl` 来自 Ubuntu 签名源的 `v4l-utils 1.32.0-2ubuntu1`。启动头、附加 DTB、AVB 数据摘要和配套模块通过校验，镜像 SHA-256 为 `7dda21353e7efe99cf7c1e8c70acd162744aed814f77d3e6e6b581b42260c754`。 [WSL 镜像位置](../build/hardware-peripherals-20261205/camera-trial/imx890-stream-output-path.txt) · [封装记录](../build/hardware-peripherals-20261205/camera-trial/imx890-stream-package.log) · [工具校验清单](../build/hardware-peripherals-20261205/camera-trial/ram-tool-packages/SHA256SUMS)
- 探针打开传感器内置色条，约束取帧超时，核对协商格式、整帧字节数和中间行的横向对比，退出时清除测试图案并删除 RAM 中的帧。报告落在 `/run/evidence/imx890-stream.txt`，维护 HTTP 端点可读取 `/imx890-stream.txt`。ARM64 QEMU 用交付镜像内的模块和工具通过装卸及版本检查。用合成缓冲验证了探针接受完整色条，并拒绝错误格式、超时、短帧和纯色帧，五种路径均检查清理。 [取帧探针](../scripts/initramfs/imx890-capture-frame.sh) · [QEMU 夹具结果](../build/hardware-peripherals-20261205/camera-trial/imx890-stream-evidence/qemu-module-abi.log)
- 原样镜像在通用虚拟机跳过 Salami 取帧，发现同名 `salami_phosh_usb` 测试盘后仍在 RAM 运行，磁盘前后摘要相同，`/init` 启动后 `180.03` 秒重启。PHB110 首次试机按回退路径先验证识别探针，再验证真实 C-PHY 色条、关流和正常返回 A 槽。实际入光、桌面预览和其余镜头仍待验收。 [回退验证](../build/hardware-peripherals-20261205/camera-trial/imx890-stream-verification.log) · [现机回退路径](#这台-phb110-的回退路径)

### 12 月 6 日 IMX890 色条与场景切换探针

- 保留 4096×3072 的 BGGR RAW10 链路。先核对上、中、下三行的色条变化。关闭传感器测试图案后重新开流，跳过两个缓冲，再核对这三行的有效像素是否变化。每轮均校验完整帧长度，按协商的 stride 跳行并排除行尾填充。取帧和统计只在 RAM 中运行，退出时清除原始帧和临时统计文件。 [采样脚本](../scripts/initramfs/imx890-capture-frame.sh) · [Linux RAW10 打包说明](https://docs.kernel.org/6.6/userspace-api/media/v4l/pixfmt-srggb10p.html)
- `probe-imx890-scene-20261206T030316Z` 使用 PHB110 项目 `22811`、底包 `PHB110_15.0.0.831(CN01)` 的首帧候选设备树与同一内核基线，Android v4 封装、AVB 和 SHA-256 校验通过。启动镜像 SHA-256 为 `84e39b7aa36906dc5127e2f4cad01da9cca8feec32101e0288a32052fcc81c9e`。ARM64 QEMU 加载并卸载镜像内的实际相机模块，确认 `v4l2-ctl 1.32.0` 支持跳缓冲。合成数据验证接受两种 stride 的完整色条和场景切换，拒绝仅中间一行有数据、只有行尾填充变化、关色条后仍得到相同画面、模式写入失败、超时、短帧及错误格式。各路径均核对清理。 [WSL 镜像位置](../build/hardware-peripherals-20261205/camera-trial/imx890-scene-output-path.txt) · [ARM64 回归](../build/hardware-peripherals-20261205/camera-trial/imx890-scene-evidence/qemu-module-abi.log)
- 原样镜像在通用 QEMU 机器跳过实体摄像头采样，在 `/init` 后 `180.21` 秒重启。同名 USB 测试盘的 SHA-256 前后一致。板上 RAW10 色条、关色条后的实际入光和 A 槽回退待真机验收。 [原样镜像及重启日志](../build/hardware-peripherals-20261205/camera-trial/imx890-scene-evidence/qemu-ram-watchdog.log)

### 12 月 6 日 IMX890 自动曝光增益换算

- 对照 PHB110 原厂 ODM 内 QTech IMX890 描述符与现有 Linux 单一 `4096×3072` 模式。原厂有多组同分辨率模式，增益上限分别为 `16×` 和 `64×`。最接近的原厂全视野合并模式有 119 个候选寄存器值相同，仍有输出 PLL 和帧长度差异。保留首帧候选时序供真机确认。 [原厂寄存器对照](../build/hardware-peripherals-20261205/camera-trial/stock-imx890-mode-matching.log)
- Ubuntu `libcamera 0.7.0-1ubuntu2` 的软件 ISP 缺少 IMX890 增益辅助类，默认路径直接使用 V4L2 寄存器码。候选沿用现行内核 `16384 / (16384 - code)` 的对应关系，使用 libcamera 的既有增益换算类。用同版源码编译的对照验证了原版缺项、候选工厂可创建 IMX890、`1× → 0x0000`、`64× → 0x3f00`，整个 16,321 码值范围单调且往返误差最多一码。IMX708 既有换算复测通过。 [候选补丁](../patches/libcamera-imx890-gain.patch) · [工厂及增益回归](../build/hardware-peripherals-20261205/camera-trial/imx890-gain-fixture.log)
- 从同版已验签 Ubuntu 源码交叉构建独立 ARM64 软件 ISP 模块 `imx890-gain-ipa-20261205T230625Z`。编译保留了原源码的未使用参数警告。ARM64 QEMU 用户态用现有 Ubuntu 库分别加载发行版原模块和候选，确认两者均提供 `ipaCreate`，公布 `API 1`、管线版本 `0` 和 `simple` 管线。候选模块 SHA-256 为 `8f407fd59fd9be85983c6643128a524439133c741b3b13b1b2b0a361450c176c`。这是独立加载检查，首帧、自动曝光和桌面预览仍待 PHB110 实测。 [构建日志](../build/hardware-peripherals-20261205/camera-trial/imx890-gain-ipa-build.log) · [加载及接口对照](../build/hardware-peripherals-20261205/camera-trial/imx890-gain-ipa-abi.log) · [候选源码与产物校验](../build/hardware-peripherals-20261205/camera-trial/imx890-gain-ipa-20261205T230625Z/SHA256SUMS)

### 12 月 6 日 GNOME Camera 图形会话回归

- ARM64 QEMU 从 `phosh-peripherals-20261205T155157Z` 的 Ubuntu USB 根副本启动，使用已校验的 `libcamera-ipa` 和 `libspa-0.2-libcamera`。普通 `seat0` 用户可访问模拟相机媒体设备和 `/dev/dma_heap/system`，无会话用户无法写入媒体设备。真实 WirePlumber 导出一个 VIMC libcamera 源，发行版相机 portal 在 GNOME Camera 50.0 启动前返回 `IsCameraPresent=true`。 [会话回归入口](../build/hardware-peripherals-20261205/torch-trial/verify-ui-qemu.sh) · [Portal 就绪验证](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot-pipewire-poll-timeout.log)
- 第一轮在启动时遍历已失效的 AT-SPI 对象而中止，使用逐项遍历后复现到相机应用启动阶段。随后针对反复启动 `pw-dump` 查询超时，将验证改为先等待相机的 D-Bus 请求，再检查 PipeWire 链路。 [第一轮日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot-defunct-atspi.log) · [后续检查脚本](../build/hardware-peripherals-20261205/camera-trial/verify-phosh-snapshot.py)
- 改用 D-Bus 等待后，应用日志从 `Application::startup` 到 `Application::activate` 间隔约 67 秒。随后进入相机控件的 GStreamer 初始化，仍在首个 `AccessCamera` 请求前达到该轮等待上限。延长等待后可见窗口构造和图库初始化日志，仍未捕获 `AccessCamera`。Snapshot 50.0 的窗口代码在获得焦点时启动相机，下一轮校验加入 Phoc 窗口激活和状态读回。 [启动计时日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot-cold-start-timeout.log) · [延长等待日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot-before-focus.log) · [Snapshot 50.0 窗口代码](https://raw.githubusercontent.com/GNOME/snapshot/50.0/src/widgets/window.rs)
- 后一轮中，Phoc 已登记 `org.gnome.Snapshot` 窗口，通过 `wlrctl` 聚焦并读回 `state:active`。随后 40 秒内仍未捕获 `AccessCamera`，Snapshot 进程仍在运行，夹具结束后虚拟机正常关机。此次已验证到桌面识别虚拟相机和窗口聚焦，应用预览和拍照待验证。PHB110 的 IMX890 上电、CCI 芯片 ID、CAMSS 取帧和真实画面也仍待真机检验。 [窗口聚焦及串口日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot-focus-no-request.log)
- 随后在已聚焦的虚拟座席发送一个未绑定动作的键盘事件。GNOME Camera 此时发出 `AccessCamera`，Phosh 批准后应用调用 `OpenPipeWireRemote` 并获得描述符。GStreamer `camerabin` 尝试由 `Paused` 切到 `Playing`，等待后重新发起切换。这一轮没有观察到彩色预览。 [应用授权及状态切换日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot-portal-no-preview.log)
- 用独立客户端确认 `Sensor B` 能出帧后，通过 GNOME Camera 的 `last-camera-id` 在虚拟机中优先选择该相机。首次运行在窗口出现后遇到 WSL 内存不足，QEMU 被内核终止。测试入口改用 WSL 文件系统上的稀疏临时 USB 磁盘，保留原 Ubuntu 外置根和来宾内存，重跑完成。 [中断日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot-host-oom.log) · [回归入口](../build/hardware-peripherals-20261205/torch-trial/verify-ui-qemu.sh)
- 重跑中，普通 `seat0` 用户在 Phosh 授权后取得 PipeWire 描述符，建立从 `Sensor B` 到应用的活动链路。`480×960` 的 Phoc 截屏在预览区测得 6 组颜色，点击实际快门按钮后保存 `1920×1080` JPEG，解码结果同样有 6 组颜色。回归标记为 `SALAMI_PHOSH_SNAPSHOT_UI_PASS`，虚拟机正常关机。此轮使用 VIMC 色条。两套 IMX890 真机试启动镜像及其配套文件再度通过各自 SHA-256 清单，PHB110 仍待实际取帧。 [预览与拍照日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-snapshot.log)

### 12 月 6 日 通过相机 portal 读取视频帧

- 同一 ARM64 QEMU 外置 Ubuntu 根和 `seat0` 会话内，用独立测试客户端在发行版 portal 注册应用 ID。`AccessCamera` 弹出 Phosh 的相机授权对话框，点击 `Ok` 后收到 `Response=0`。`OpenPipeWireRemote` 返回受权限管理的 PipeWire 文件描述符。首轮客户端没有匹配该按钮，授权请求在夹具时限内无响应；修正按钮识别后授权通过。 [初次授权日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-camera-portal-prompt-unanswered.log) · [相机 portal 接口](https://flatpak.github.io/xdg-desktop-portal/docs/doc-org.freedesktop.portal.Camera.html)
- 发行版 GStreamer 从 portal 返回的描述符枚举视频设备。对照普通 PipeWire 图中的节点序列号，确认取得 `Sensor B` 对应的 libcamera 节点，排除了同名封装和其他 V4L2 节点的干扰。通过该描述符连接后读到三帧 RGB `640×480`，各帧采样得到 9 组颜色，三个时间戳递增。此结果覆盖虚拟相机经 libcamera、WirePlumber、相机授权和 GStreamer 到应用客户端的取帧。同一虚拟相机随后通过上节的 GNOME Camera 预览和拍照回归。 [重复枚举日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-camera-portal-duplicate-sources.log) · [授权及取帧日志](../build/hardware-peripherals-20261205/camera-trial/qemu-phosh-camera-portal.log) · [客户端脚本](../build/hardware-peripherals-20261205/camera-trial/verify-phosh-camera-portal.py)

### 12 月 6 日 SN110T 传输层回归

- 以 `phosh-adsp-numeric-ssh-20261204T145126Z` 的 `7.3.5-salami-phosh-adsp` 内核和提交 `d027b44fc439d27447e9e4c0d442a27416f4dc29` 构建一对 NXP NCI 候选模块。旧候选在卸载前屏蔽了 I²C 中断，NCI 等待复位回包直至超时，同一回归脚本在卸载阶段检出这个故障。补丁保留传输直到 NCI 注销并完成正常关闭，再将硬件切到 COLD、同步中断线程并释放控制器。保留独立候选补丁，常规 Phosh 构建尚未启用。 [传输层补丁](../patches/salami-sn110-transport.patch) · [旧候选失败日志](../build/hardware-peripherals-20261205/overlay-trial/qemu-sn110-transport-negative.log) · [模块及源码 SHA-256](../build/hardware-peripherals-20261205/overlay-trial/transport-v3/SHA256SUMS)
- ARM64 QEMU 从虚拟 USB 外置根启动，用模拟的 I²C 总线、VEN/FWDL 和高电平触发中断接实际候选模块。冷态 12 次模拟触发产生 0 次 I²C 空读。启用后连续 8 次 `-ENXIO` 使中断屏蔽，再触发 12 次仍是 8 次空读。故障注入后的关闭仍有一次复位超时，关闭后可重新启用。健康状态卸载时读到复位回复，VEN 回到低电平、中断已屏蔽，控制器与绑定消失；随后冷态重新绑定和卸载也通过。待在 PHB110 原底包上验证实际供电、IRQ 和实体标签读取。 [回归脚本](../build/hardware-peripherals-20261205/overlay-trial/verify-sn110-transport.sh) · [修正后日志](../build/hardware-peripherals-20261205/overlay-trial/transport-v3/qemu-sn110-transport.log)

### 12 月 6 日 SN110T RAM 临时镜像

- PHB110（项目 `22811`，底包 `PHB110_15.0.0.831(CN01)`）的候选 `probe-nfc-controller-20261205T210454Z` 沿用 `7.3.5-salami-probe-adsp-ssc-smem`，重链接内嵌 initramfs，并启用独立 DTB 中的 SN110T。镜像包含五个匹配内核 ABI 的模块和 ARM64 `nfctool`。Salami 专用脚本只检查 `a80000` 总线的 `0x28` 控制器，在 RAM 中记录 `/run/evidence/nfc.txt`，可从维护 HTTP 端点读取 `/nfc.txt`。原始启动镜像的 SHA-256 为 `7624deb87e673933e55780badd4c140f20607eaa4edf541a28e5e902fa37228b`，已核对 Android v4 启动头、附加 DTB、AVB 数据摘要和归档解压的镜像摘要。 [WSL 镜像位置](../build/hardware-peripherals-20261205/overlay-trial/nfc-ram-output-path.txt) · [镜像压缩包](../build/hardware-peripherals-20261205/overlay-trial/nfc-ram-evidence/boot-nfc-controller.img.gz) · [压缩包校验](../build/hardware-peripherals-20261205/overlay-trial/nfc-ram-evidence/ARCHIVE-SHA256SUMS) · [来源清单](../build/hardware-peripherals-20261205/overlay-trial/nfc-ram-evidence/SOURCES.txt)
- ARM64 QEMU 将交付内核的测试副本改为进入 RAM shell，再从只读虚拟盘加载模拟控制器。用交付镜像内的模块、工具与探针验证了有模拟 Type 4 标签和无标签的两条路径，两种情况均收到轮询确认、完成两轮启停，最终关闭 VEN、屏蔽 IRQ 并卸载五个模块。另一轮用原样镜像确认通用机器跳过 Salami 探针，同名 `salami_phosh_usb` 虚拟盘的摘要保持一致，虚拟机在 `/init` 启动后 `180.03` 秒重启。真机仍待验证控制器供电、实际中断、实体标签发现及返回 A 槽 Ubuntu。 [控制器回归](../build/hardware-peripherals-20261205/overlay-trial/nfc-ram-evidence/qemu-module-abi.log) · [计时和磁盘校验](../build/hardware-peripherals-20261205/overlay-trial/nfc-ram-verification.log) · [现机回退路径](#这台-phb110-的回退路径)

### 12 月 6 日 NFC 故障关闭复测

- SN110T 候选在连续 8 次 `-ENXIO` 后屏蔽中断。此前 NCI 核心忽略命令发送失败，关闭时仍等待不会到来的复位应答。补丁让 NCI 在传输层拒绝命令时立即结束等待并恢复命令队列。在同一 ARM64 QEMU I²C 夹具上，故障关闭耗时从 `5530 ms` 降到 `260 ms`，VEN 降低、中断保持屏蔽，随后重新启用和正常卸载均通过。使用修正版 NCI 模块复跑内核的 NCI 1.0、2.0 初始化、轮询、Type 4 标签读取和反初始化，共 8 项通过。 [NCI 补丁](../patches/salami-sn110-cmd-error.patch) · [前后对照](../build/hardware-peripherals-20261205/overlay-trial/nfc-fast-close-comparison.log) · [内核自测试](../build/hardware-peripherals-20261205/overlay-trial/nfc-fast-close-selftest.log)
- 新镜像 `probe-nfc-controller-fast-close-20261205T224402Z` 使用 `7.3.5-salami-probe-adsp-ssc-smem` 和同一 PHB110 COS15 NFC 设备树。Android v4 启动头、AVB 和产物校验均通过，启动镜像 SHA-256 为 `05b5a1568dac3779fc7c8e28b37ae2287a52360c84f7084f299a6a7877e64a52`。ARM64 QEMU 使用镜像内的五个模块和 `nfctool`，有模拟标签和无标签都完成启停，故障关闭耗时 `120 ms`。首轮夹具在延迟中断尚未全部触发时读了计数，改为等待预期中断状态后用原样候选复测通过。PHB110 的实际供电、中断和实体标签读取仍待验收。 [本机镜像位置](../build/hardware-peripherals-20261205/overlay-trial/nfc-fast-close-ram-output-path.txt) · [早取样日志](../build/hardware-peripherals-20261205/overlay-trial/nfc-fast-close-ram-evidence/qemu-fixture-early-sample.log) · [镜像内模块复测](../build/hardware-peripherals-20261205/overlay-trial/nfc-fast-close-ram-evidence/qemu-module-abi.log)

- 原样新镜像在通用 ARM64 QEMU 跳过 Salami 专用探针。同名 USB 测试盘在启动前后的 SHA-256 一致，虚拟机从 `/init` 起 `180.03` 秒正常重启。 [计时与磁盘回归](../build/hardware-peripherals-20261205/overlay-trial/nfc-fast-close-ram-verification.log)

### 12 月 6 日 NFC Type 4A 文本读取

- 在 ARM64 QEMU 中使用 `probe-nfc-controller-fast-close-20261205T224402Z` 的内核和镜像内五个匹配模块。只读虚拟 USB 盘带入 SN110T I²C 夹具、Debian 签名源的 ARM64 `neard` 0.20-3 及配套 Ubuntu 运行库。启用控制器后，无标签对照完成轮询和停止，NDEF 读取计数为零。模拟标签经候选驱动返回 ISO-DEP 数据，`neard` 通过系统 D-Bus 连续两轮导出只读 Type 4A 标签和 UTF-8 文本 `Salami NFC test`，每轮均核对 I²C 夹具收到一次正文读取。 [测试入口](../build/hardware-peripherals-20261205/hall-trial/verify-hall-ram.sh) · [读标签回归](../build/hardware-peripherals-20261205/overlay-trial/nfc-ndef-evidence/qemu-module-abi.log) · [neard 标签接口](https://raw.githubusercontent.com/linux-nfc/neard/master/doc/tag-api.txt)
- 首轮 RAM 夹具缺少账户数据库，D-Bus 无法按 UID 确认 `root`。补齐夹具账户后读到标签，随后验证出标签仍连接时关闭控制器返回 `EBUSY`。复测先调用 `org.neard.Tag.Deactivate`，确认记录对象消失，再关闭控制器。两轮均在关闭后读到 `VEN=0`、IRQ 已屏蔽、空读计数为零，最后顺利卸载候选驱动和模拟器。扩展后的夹具复跑原有传输故障，仍在连续 8 次空读后屏蔽 IRQ，故障关闭用时 `260 ms`，重新启用和卸载通过。PHB110 在 `PHB110_15.0.0.831(CN01)` 底包上的实际供电、中断和实体标签读取仍待验证。 [活动标签关机对照](../build/hardware-peripherals-20261205/overlay-trial/nfc-ndef-evidence/qemu-neard-tag-busy.log) · [传输故障回归](../build/hardware-peripherals-20261205/overlay-trial/nfc-ndef-evidence/qemu-transport-regression.log)

### 12 月 6 日 NFC RAM 探针读标签

- 针对 PHB110（项目 `22811`、底包 `PHB110_15.0.0.831(CN01)`），用原来的 SN110T 设备树和五个候选模块封装 `probe-nfc-field-ndef-20261206T014009Z`。镜像内包含从 Debian 签名源校验的 ARM64 `neard` 0.20-3 及相应 Ubuntu 运行库。探针为目标控制器启动独立 D-Bus，只在限时窗口内以 initiator 模式读标签，通过 neard 对象确认存在已解码的 NDEF。`/nfc.txt` 仅记录发现、解码、关电和卸载状态。 [读取入口](../scripts/initramfs/nfc-read-tag.sh) · [neard 标签接口](https://raw.githubusercontent.com/linux-nfc/neard/master/doc/tag-api.txt)
- 首轮 QEMU 检出 BusyBox 计时表达式错误。修正后，无标签试验确认了关闭控制器和模块卸载；显式执行清理后，卸载确认也写入 RAM 报告。有标签试验的模拟控制器收到正文读取，但探针未从 introspection 找到标签对象。调整为从 `ObjectManager.GetManagedObjects` 取得对象路径，再用实际接口核对。 [计时故障](../build/hardware-peripherals-20261205/overlay-trial/nfc-field-ndef-evidence/qemu-uptime-arithmetic.log) · [卸载报告复现](../build/hardware-peripherals-20261205/overlay-trial/nfc-field-ndef-evidence/qemu-cleanup-report.log) · [标签对象查找复现](../build/hardware-peripherals-20261205/overlay-trial/nfc-field-ndef-evidence/qemu-tag-path-discovery.log)
- 从正常封装入口重打后，ARM64 QEMU 用镜像内的读标签入口完成无标签对照和两轮模拟 Type 4A 标签读取。三个窗口的 NDEF 正文读取累计数为 `0 → 1 → 2`，测试文本没有进入报告。每轮退出后 VEN 为低、IRQ 已屏蔽、I²C 空读为零，模块已卸载，临时 D-Bus 已清理。原样镜像在通用机器跳过 Salami 探针，于 `/init` 后 `180.03` 秒自动重启，同名 USB 测试盘摘要一致。启动镜像 SHA-256 为 `a99c4d1eeb20fd6c0fe94d73f7cc67352c7660b1dd4026a20a360ca1adb6099f`，Android v4 封装、AVB 和配套 SHA-256 均通过。实体标签、实际供电和中断仍待 PHB110 验证。 [本机镜像位置](../build/hardware-peripherals-20261205/overlay-trial/nfc-field-ndef-output-path.txt) · [读标签回归](../build/hardware-peripherals-20261205/overlay-trial/nfc-field-ndef-evidence/qemu-module-abi.log) · [回退校验](../build/hardware-peripherals-20261205/overlay-trial/nfc-field-ndef-qemu.log)

### 12 月 6 日三段拨杆的两种霍尔候选

- 复核已校验 `dtbo_a` 中 9 条 PHB110 项目 `22811` 的外设配置。IST8801 和 MXM1120 的上下器件都通过 `__fixups__` 解析到 `L2B` VDD、`L1B` VIO、TLMM GPIO 14/17 和同一对上拉引脚状态。两种地址对分别为 `0x18/0x19` 和 `0x0c/0x0d`，芯片型号待实际读 ID 确认。 [原厂 DTBO 复核](../build/hardware-peripherals-20261205/hall-trial/stock-hall-supply-audit.log)
- 从本机一加 10 Pro 参考仓库 `local-7.3.bundle` 恢复 MXM1120 原驱动文件对象 `3e133216241d887bded566e28b07fc4d74c15c04`，用于编译配套 `7.3.5-salami-phosh-adsp` 的候选模块。独立 DTB 核对了 I²C9、供电、GPIO 和下降沿中断。ARM64 QEMU 经虚拟 USB 根加载候选，使用模拟 I²C 和中断两次验证三档事件及读回。只有一颗应答时打开失败，关闭输入后两颗传感器均停采样并关闭中断源，解绑后已打开的读取进程收到设备移除。IST8801 原候选用同一夹具复验通过。Phosh 的现有 `udev` 规则已补充 MXM1120 驱动匹配，候选 DTB 未纳入标准构建。 [独立 DTB 配置](../config/salami-mxm1120-trial.dtsi) · [模块校验](../build/hardware-peripherals-20261205/hall-trial/mxm1120/SHA256SUMS) · [MXM1120 QEMU 日志](../build/hardware-peripherals-20261205/hall-trial/mxm1120/qemu-mxm1120.log) · [IST8801 QEMU 日志](../build/hardware-peripherals-20261205/hall-trial/qemu-hall-after-mxm1120.log)
- 另编译只读识别模块和独立 PHB110 DTB。模块先保留四个确定的 I²C 地址，按原厂电源顺序短时上电，仅通过寄存器 `0x09` 读取芯片 ID，结束后按相反顺序释放供电引用及地址。QEMU 分别识别两种完整器件对，拒绝仅一颗响应及地址被占用的情况，四种路径的电源用量都回到初始值。识别 DTB 已离线核对，仅启用目标总线及探测节点。下一次临时试机先读本机 ID，再采用对应候选确认实际档位、Phosh 模式和退出后的恢复。 [只读识别源码](../scripts/probes/salami-hall-identify.c) · [DTB 和模块校验](../build/hardware-peripherals-20261205/hall-trial/identify/SHA256SUMS) · [识别 QEMU 日志](../build/hardware-peripherals-20261205/hall-trial/identify/qemu-hall-identify.log)

### 12 月 6 日拨杆 RAM 临时镜像

- 基于 `probe-adsp-ssc-smem-f0dde104-20261205T172851Z`，在私有 WSL 挂载的内存副本中编译识别模块并重链接内嵌 initramfs，得到 `probe-hall-identity-20261205T201850Z`。核对 Android v4 启动头、内核、追加的 PHB110 DTB、AVB 和 SHA-256，重验基线文件摘要一致。镜像保留 180 秒恢复计时，仅在 Salami 上运行识别，报告留在 RAM 的 `/run/evidence/hall-id.txt`，维护 HTTP 端点可读取 `/hall-id.txt`。候选镜像省略外置盘写日志的脚本。 [临时启动镜像](../build/hardware-peripherals-20261205/hall-trial/probe-hall-identity-20261205T201850Z/boot-hall-identity.img) · [校验清单](../build/hardware-peripherals-20261205/hall-trial/probe-hall-identity-20261205T201850Z/SHA256SUMS) · [封装日志](../build/hardware-peripherals-20261205/hall-trial/hall-ram-package.log)
- ARM64 QEMU 从交付镜像提取内核，用仅替换命令行的测试副本进入 RAM shell，验证同镜像内置的识别模块能加载及卸载。原样内核的另一轮 QEMU 启动确认通用设备跳过识别，发现同名 `salami_phosh_usb` 虚拟盘后继续使用 RAM，盘前后 SHA-256 相同。虚拟机在 `/init` 开始后约 `180.03` 秒正常重启。首次真机临时启动仍需核对底包、解锁状态和槽位，验证 NCM 取日志、实际芯片 ID 和回到 A 槽 Ubuntu。 [模块加载日志](../build/hardware-peripherals-20261205/hall-trial/probe-hall-identity-20261205T201850Z/qemu-module-abi.log) · [启动与回退日志](../build/hardware-peripherals-20261205/hall-trial/probe-hall-identity-20261205T201850Z/qemu-ram-watchdog.log) · [现机回退路径](#这台-phb110-的回退路径)

### 12 月 6 日拨杆自动选择驱动的 RAM 镜像

- 针对项目 `22811`、底包 `PHB110_15.0.0.831(CN01)`，基于 `7.3.5-salami-probe-adsp-ssc-smem` 封装 `probe-hall-slider-20261205T220230Z`。识别模块在 I²C9 上读四个已知地址的芯片 ID，确认恰好一个完整器件对并释放识别阶段的供电引用后，才加载对应的 IST8801 或 MXM1120 驱动。探针记录初始 `ABS_SND_PROFILE` 和随后 25 秒内的档位变化，卸载后经维护 HTTP 端点提供 `/hall-slider.txt`。启动头、附加 DTB、AVB 摘要与 SHA-256 校验通过，启动镜像 SHA-256 为 `eda294d526457a4ec38e6a63185d9c7533d3b28ac18057112c2a094703283ae8`。 [WSL 镜像位置](../build/hardware-peripherals-20261205/hall-trial/hall-slider-output-path.txt) · [封装日志](../build/hardware-peripherals-20261205/hall-trial/hall-slider-package.log) · [Linux I²C 静态实例化说明](https://www.kernel.org/doc/html/v7.0-rc4/i2c/instantiating-devices.html)

- ARM64 QEMU 使用交付镜像内的识别模块、两种驱动和 evdev 读取工具。两个模拟器件对均只启用了匹配的驱动，读到三个档位，关闭输入并卸载后两路电源引用数恢复。只有一颗应答时，没有加载档位驱动。最初在 BusyBox 中卸载确认写到了控制台，将重定向放到探针子进程内部后，复测确认卸载信息进入 RAM 报告。原样镜像在通用虚拟机跳过拨杆探针，同名 USB 盘摘要一致，`/init` 启动后 `180.03` 秒重启。实际芯片 ID、档位方向、阈值和 Phosh 反馈仍待 PHB110 验证。 [器件选择与回退日志](../build/hardware-peripherals-20261205/hall-trial/hall-slider-evidence/qemu-module-abi.log) · [计时和磁盘校验](../build/hardware-peripherals-20261205/hall-trial/hall-slider-verification.log) · [真机回退路径](#这台-phb110-的回退路径)

### 12 月 6 日三段拨杆与 Phosh 桌面联动

- ARM64 QEMU 从 `phosh-peripherals-20261205T155157Z` 的 Ubuntu USB 根副本启动，内核为 `phosh-adsp-numeric-ssh-20261204T145126Z` 的 `7.3.5-salami-phosh-adsp`。用模拟 I²C 器件分别验证 IST8801、MXM1120。每轮用当前识别模块读芯片 ID，只加载匹配的拨杆驱动。udev 标记 `FEEDBACKD_TYPE=alert-slider` 后，Ubuntu 自带的 `fbd-alert-slider` 由图形会话目标启动，打开 evdev 并同步初始静音档。测试使用普通用户会话的 D-Bus。 [测试入口](../build/hardware-peripherals-20261205/torch-trial/verify-ui-qemu.sh) · [IST8801 串口日志](../build/hardware-peripherals-20261205/hall-trial/qemu-phosh-slider-ist8801.log) · [MXM1120 串口日志](../build/hardware-peripherals-20261205/hall-trial/qemu-phosh-slider-mxm1120.log)
- 两轮均从模拟器件切换档位，Phosh 快速设置依次显示 `Silent → Quiet → On → Silent`。逐档点击实际 Phosh 手电筒按钮，模拟 LED 亮度为 `15 → 0 → 15 → 0`。轻柔及开启档的按钮点击各播放并释放一次振动效果，两次静音档的点击均不播放。测试把拨杆自身的档位反馈与按钮点击分开计数。本机芯片 ID、实体档位方向、判定阈值和振动手感仍待在 `PHB110_15.0.0.831(CN01)` 真机确认。 [桌面自动化验证](../build/hardware-peripherals-20261205/hall-trial/verify-slider-ui.py)

### 12 月 6 日三段拨杆方向与阈值

- 复核 PHB110 项目 `22811`、ColorOS 15 `PHB110_15.0.0.831(CN01)` 原厂 `oplus_bsp_tri_key.ko` 的 ELF 指令、重定位与日志字符串。`hall_down` 和 `hall_up` 分别读取到 `data0` 和 `data1`。开机以 `data1 - data0` 判档，任一计数为负时整体反号。以 `31` 和 `-31` 为两端首个计数，上、下、中分别由原厂日志确认。运行中的校准判档另有各档位窗口。对照一加公开定义和本地一加 10 Pro 的实机记录，修正 IST8801 将上档报成响铃的路径，令上、中、下分别输出静音、振动和响铃。 [原厂静态取证](../build/hardware-peripherals-20261205/hall-trial/stock-hall-profile-audit.log) · [候选补丁](../patches/salami-ist8801-profile.patch) · [一加拨杆说明](https://www.oneplus.com/nl/blog/finals_week)
- ARM64 QEMU 将两种模拟霍尔统一按实体上、中、下提供独立读数，并测试正负两侧的 `30/31` 计数边界。首轮发现 IST8801 打开时排队的初始档位与 `EVIOCGABS` 读回重复，读取工具改为仅将变化记录为事件。重打镜像后，两个模块均按预期输出档位，卸载后两路供电引用恢复；只有一颗应答时不加载档位驱动。 [初始事件复现](../build/hardware-peripherals-20261205/hall-trial/hall-slider-profile-evidence/qemu-queued-initial-event.log) · [镜像内回归](../build/hardware-peripherals-20261205/hall-trial/hall-slider-profile-evidence/qemu-module-abi.log)
- 新候选 `probe-hall-slider-profile-20261206T015240Z` 的启动镜像 SHA-256 为 `6b46921e7acd5280c27459e639d5ec302bc33bc5f688926271e91a4b0e4c3532`。Android v4 封装、AVB 和文件清单通过校验。原样候选在通用 ARM64 QEMU 跳过 Salami 专用探针，`/init` 启动后 `180.03` 秒重启，同名 USB 测试盘摘要一致。PHB110 的芯片型号、实际磁场读数和物理档位仍待真机确认。 [本机镜像位置](../build/hardware-peripherals-20261205/hall-trial/hall-slider-profile-output-path.txt) · [打包结果](../build/hardware-peripherals-20261205/hall-trial/hall-slider-profile-package.log) · [回退验证](../build/hardware-peripherals-20261205/hall-trial/hall-slider-profile-qemu.log)
- 在实际 Ubuntu 外置根和普通用户 Phosh 会话中复编同一补丁。模拟上档开机时，`fbd-alert-slider` 读回静音；上、中、下、上依次显示 `Silent → Quiet → On → Silent`。四次点击手电筒均正确切换模拟 LED，按钮振动次数依次为 `0 → 1 → 1 → 0`。该轮通过 `SALAMI_PHOSH_SLIDER_UI_PASS` 后虚拟机正常关机。 [修正后的图形回归](../build/hardware-peripherals-20261205/hall-trial/qemu-phosh-slider-ist8801-profile.log)

### 12 月 6 日 SSC 光感与旋转的桌面接口

- 在 ARM64 QEMU 的 USB 外置根上，用 libssc 上游模拟器注册 QRTR 服务 `400`。传感器代理和 libssc 使用先前验签的 Debian ARM64 候选，运行库来自 Ubuntu 配套构建。实际 udev 在模拟的 `fastrpc-adsp` 节点应用候选包原规则，代理有光感声明且无加速度计。加上 `81-salami-ssc-accelerometer.rules` 后，代理枚举两项传感器。候选规则留在试验配置中，正式镜像与真机仍未采用。 [候选规则](../config/81-salami-ssc-accelerometer.rules) · [代理包与运行库](../build/hardware-peripherals-20261205/ssc-desktop-path.log) · [QEMU 回归](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-dbus.log)
- 首轮在刚看到传感器声明时发起 Claim，遇到一次超时。等待枚举和打开完成后，用同一个 D-Bus 客户端持有两个传感器的 Claim。核对 `PropertiesChanged` 和属性读回，四个稳定样本依次为 `normal`、`left-up`、`bottom-up`、`right-up`，光感读数为 `8 → 240 → 8 → 120 lux`。在 x86-64 WSL 直接编译原版 Phosh 0.54.0 的亮度曲线和单元测试。前 3 组照度输入得到 `0.25 → 0.55 → 0.25` 的相对亮度，单元测试通过。真机仍需验证 service `400` 的冷启动时序、手电开关后的实际照度、面板亮度变化和物理方向。 [D-Bus 样本与信号验证](../build/hardware-peripherals-20261205/ssc-desktop-trial/verify-ssc.py) · [Phosh 亮度曲线测试](../build/hardware-peripherals-20261205/ssc-desktop-trial/phosh-brightness.log)

### 12 月 6 日 Phosh 自动亮度与四向旋转

- ARM64 QEMU 从 `phosh-peripherals-20261205T155157Z` 的 Ubuntu USB 根副本启动，运行 `phosh-adsp-numeric-ssh-20261204T145126Z` 的 `7.3.5-salami-phosh-adsp`。模拟 SSC 经 QRTR 服务 `400` 提供光感和加速度。实际 udev 标记了 `ssc-light` 与 `ssc-accel`，候选 `iio-sensor-proxy` 由 systemd 在系统总线上运行。Phosh 0.54.0 使用 `seat0` 的普通登录会话和发行版 polkit。首轮桌面设置读回失败，测试会话改用 dconf 的默认目录后，读回自动亮度开启、方向锁定关闭。 [测试入口](../build/hardware-peripherals-20261205/torch-trial/verify-ui-qemu.sh) · [首轮串口日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-phosh-sensors-dconf-path.log)
- 加速度依次模拟竖屏、左横屏、倒竖屏、右横屏、回到竖屏。Phosh 的显示接口读回 Phoc 输出变换 `0 → 1 → 2 → 3 → 0`，合成器实际捕获到横屏 `960×480` 和竖屏 `480×960`。在快速设置点击手电筒，模拟 LED 先写到 `15`，再回到 `0`。按 LED 状态向 SSC 注入 `8 → 240 → 8 lux`，Phosh 通过 logind 将模拟背光的 `actual_brightness` 从 `26` 提到 `55`，关灯后恢复到 `26`，刻度上限为 `100`。PHB110 在 `PHB110_15.0.0.831(CN01)` 底包上的服务发布、实体方向、背光和手电实际照度仍待验证。 [图形回归日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-phosh-sensors.log) · [桌面校验脚本](../build/hardware-peripherals-20261205/ssc-desktop-trial/verify-phosh-sensors.py)

### 12 月 6 日 SSC 代理首次申请回归

- 模拟 SSC 把首个发现回复延迟 5 秒。ARM64 QEMU 中，原版代理已发布 D-Bus 名称，两个可用性属性仍为 `false`。原版应答了此时的 `ClaimAccelerometer`，但传感器枚举完成后方向仍为 `undefined`。同一客户端释放后重新申请，才收到 `normal`。 [原版复现日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-early-stock.log)
- 从 Debian 签名软件源取得 `iio-sensor-proxy 3.9-1` 源码并构建 ARM64 候选。补丁在 GIO 请求公布 D-Bus 名称前完成传感器初始化及接口注册。在相同 QEMU 延迟下，候选首次公开时两项可用性均为 `true`，首次申请即收到方向和照度数据，四种方向与四组照度回归通过。没有匹配传感器的测试中，候选正常退出，监控期间未取得服务名。 [启动顺序补丁](../patches/salami-ssc-proxy-startup.patch) · [候选校验](../build/hardware-peripherals-20261205/ssc-desktop-trial/startup-candidate/SHA256SUMS) · [首次申请日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-early-candidate.log) · [无传感器日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-candidate-empty.log)
- 在另一轮 QEMU 测试中，第一条 `ClaimAccelerometer` 直接触发私有 D-Bus 的服务激活。该请求在约 7.5 秒后返回，客户端随即读到 `normal`，并继续接收四种方向与照度变化。候选二进制和 udev 规则用于隔离回归，PHB110 冷启动后的 SSC 服务上线、Phosh 登录以及屏幕输出仍待实测。 [D-Bus 激活日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-candidate-activated.log)

### 12 月 6 日 SSC 桌面候选包

- 从已验签的 Debian ARM64 `iio-sensor-proxy 3.9-1` 打包 `3.9-1+salami1`，装入已通过首次申请回归的代理二进制与 Salami 加速度计 udev 规则，原包的 systemd 单元及 D-Bus 策略随包提供。配套 `libssc2 0.4.4-2.1` 沿用原包。代理包 SHA-256 为 `9e98c688f9072b8429aeb146edda1603fe6f4869ad1bf556c5d1ea7a55f0f2d8`。Ubuntu Resolute 的签名仓库当前提供 `iio-sensor-proxy 3.8-1`，SSC 后端的试验用此独立候选包。 [打包入口](../scripts/package-salami-ssc-proxy.sh) · [WSL 产物位置](../build/hardware-peripherals-20261205/ssc-desktop-trial/desktop-proxy-output-path.txt) · [Ubuntu 软件包](https://packages.ubuntu.com/resolute/iio-sensor-proxy)
- 在已知 Ubuntu 26.04.1 根文件系统的隔离副本上，以 ARM64 用户态安装两包，验证 APT 依赖、实际链接的 `libssc.so.2`、D-Bus 策略、FastRPC 的 udev 触发和新增加速度计标签。随后移除两包，新增规则及代理二进制均清理，`dpkg --audit` 通过。PHB110 的 FastRPC 文件服务仍需与 COS15 私有传感器载荷配套验收。 [隔离副本安装与移除日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/desktop-proxy-package-install.log)

### 12 月 6 日 SSC 光感单订阅的手电对照

- 旧采样每阶段重开光感，点亮窗口可能先于新的传感器订阅就绪。新探针先记录三轴样本，再等待同一个 `ssccli` 光感客户端返回有效 lux，随后用最低档点亮手电两秒，完整保留关灯后的五秒事件窗口。照度没有新事件时保留初始样本，并单独记录缺少对比结果。脚本模拟验证了延迟首样本、格式错误的行、三阶段采样、已亮手电和收到 SIGTERM 后的关灯恢复。 [采样源码](../scripts/initramfs/ssc-sampling.sh) · [脚本回归](../build/hardware-peripherals-20261205/ssc-pulse-shell-fixture.log) · [libssc 样本刷新记录](https://sources.debian.org/src/libssc/0.4.4-2/CHANGELOG.md)
- 用已校验的 `probe-adsp-ssc-measurement-f0dde104-20261205T182901Z` 及其原样设备树重封装 `probe-ssc-pulse-20261205T213835Z`，供项目 `22811` 的 PHB110 在 `PHB110_15.0.0.831(CN01)` 底包上临时启动。Android v4 启动头、附加 DTB、AVB 摘要和 SHA-256 校验通过，启动镜像 SHA-256 为 `497b2c9a0d2a2353f6340baab2138df300f4033ab4748187493a9f2af4648f37`。原样镜像在通用 QEMU 跳过 Salami 取证，同名 USB 测试盘摘要一致，`/init` 开始后 `180.04` 秒正常重启。镜像含本机原厂传感器配置，保存于受控 WSL 目录，真机报告经维护 HTTP 端点的 `/ssc.txt` 读取。 [本机镜像位置](../build/hardware-peripherals-20261205/ssc-pulse-output-path.txt) · [封装记录](../build/hardware-peripherals-20261205/ssc-pulse-package.log) · [镜像回退回归](../build/hardware-peripherals-20261205/ssc-pulse-verification.log)

- ARM64 QEMU 用已验签的真实 `ssccli` 与 QRTR 服务 400 模拟器跑同一采样逻辑。记录三轴 `(0, -9.81, 0) m/s²` 和 `12 → 230 → 12 lux`，光感客户端只启动一次。关灯后的第一个模拟事件仍是 `230 lux`，保留完整恢复窗口后读到 `12 lux`。真机仍待确认服务 400 冷启动、实体手电对前置光感的影响和 Phosh 的亮度与方向。 [ARM64 SSC 模拟协议回归](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-pulse.log)

### 12 月 6 日光感探针遇到手电故障

- 低档脉冲前、点亮期间和关灯后检查 `flash_fault`。点灯前已有故障时保留初始照度并跳过脉冲。脉冲期间读到故障，立即关灯或在采样窗结束时关灯，并把本次照度对照标为无效。离线夹具覆盖预存温度故障、点亮期间出现温度故障，以及收到终止信号时关灯。 [采样脚本](../scripts/initramfs/ssc-sampling.sh) · [故障夹具](../build/hardware-peripherals-20261205/check-ssc-evidence-fixture.py)
- ARM64 QEMU 用真实 `ssccli` 对接模拟 QRTR 服务 400。两轮均有加速度读数，全程只启动一次光感订阅。正常轮收到了 `12 → 230 → 12 lux`。故障轮在模拟灯点亮后注入 `controller-over-temperature`，探针将亮度恢复为 0，保留初始 `12 lux`，并把该轮照度对照判为无效。首轮 QRTR 模拟器启动等待超时，放宽夹具等待时间后通过。 [ARM64 SSC 正常日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-pulse.log) · [故障日志](../build/hardware-peripherals-20261205/ssc-desktop-trial/qemu-ssc-pulse-fault.log)
- 封装了 `probe-ssc-torch-fault-20261206T023214Z`。复用 PHB110 `PHB110_15.0.0.831(CN01)` 的 SSC 平台识别探针基线和同一板级 DTB，镜像通过 Android v4、附加 DTB、AVB 及 SHA-256 校验。镜像 SHA-256 为 `3ca791aef7f6ee2ef002d7309747aa952f1526e9c1fe9516b290ead16b7a0b44`。QEMU 从镜像核对了更新版采样脚本及原厂注册表清单的摘要。 [WSL 镜像位置](../build/hardware-peripherals-20261205/ssc-torch-fault-output-path.txt) · [镜像内脚本回读](../build/hardware-peripherals-20261205/ssc-torch-fault-evidence/qemu-module-abi.log)
- 原样 RAM 镜像在 QEMU 跳过 Salami 专属采样，经过 `180.80` 秒自动重启，同名 USB 测试盘摘要一致。并行构建时两次加速时钟验证超时，改用默认 QEMU 时钟通过。旧版 SSC 平台镜像也重新用默认时钟验证，`180.69` 秒重启。板上 SSC 服务、实体灯与前置光感变化仍待真机验收。 [新版重启日志](../build/hardware-peripherals-20261205/ssc-torch-fault-evidence/qemu-ram-watchdog.log) · [旧版复验](../build/hardware-peripherals-20261205/ssc-platform-evidence/qemu-ram-watchdog.log)

### 12 月 6 日 SSC 原厂注册表清单

- 只读核对 `PHB110_15.0.0.831(CN01)` 的已校验 Vendor 和 ODM，确认 `sscrpcd sensorspd` 在 `early_hal` 启动，`sns_reg_config` 指定 `file=input=json.lst`。上一版 RAM 探针的打包只复制了 `.json`，漏掉这份 1971 字节的清单。新的打包入口保留原厂清单的完整字节，并沿用原先的 Vendor、ODM 配置合并顺序。探针在附着 FastRPC 前检查清单并把 SHA-256 写入报告。 [原厂配置核对](../build/hardware-peripherals-20261205/ssc-stock-startup-audit.log) · [配置打包](../scripts/stage-salami-ssc-config.py) · [探针检查](../scripts/initramfs/ssc-evidence.sh)
- ARM64 QEMU 用户态使用相同提交 `40e5041` 的 HexagonRPC 实际文件系统代码。`/vendor/etc/sensors/config/json.lst` 和 `/system/vendor/etc/sensors/config/json.lst` 在旧载荷均返回 `ENOENT`，在新载荷均读回与原厂副本一致的 1971 字节。脚本模拟也确认缺清单时会在附着 FastRPC 前报告并退出；已有的光感单订阅和中断关灯检查继续通过。 [文件服务对照](../build/hardware-peripherals-20261205/ssc-registry-vfs.log) · [脚本回归](../build/hardware-peripherals-20261205/ssc-registry-shell-fixture.log) · [固定文件服务来源](https://github.com/linux-msm/hexagonrpc/pull/27)
- 新临时镜像 `probe-ssc-registry-20261205T223429Z` 复用已校验的 SSC 内核配置和 PHB110 DTB，Android v4 启动头及 AVB 校验通过。启动镜像 SHA-256 为 `37a0945c3ef654a2805c1a575485d17d16347405f9accdb30f00d8df6a60ae9b`。ARM64 QEMU 启动后从镜像内通过原厂清单摘要校验，原样镜像在通用虚拟机跳过硬件探针，USB 同名测试盘摘要一致，`/init` 启动后 `180.04` 秒重启。PHB110 仍需验证 ADSP 是否读取清单、QRTR 服务 400 能否发布，以及原始加速度和最低档手电开关前后的 lux。 [本机镜像位置](../build/hardware-peripherals-20261205/ssc-registry-output-path.txt) · [封装与校验](../build/hardware-peripherals-20261205/ssc-registry-build-and-verify.log) · [镜像内清单复核](../build/hardware-peripherals-20261205/ssc-registry-evidence/qemu-module-abi.log) · [回退路径](#这台-phb110-的回退路径)

### 12 月 6 日 SSC 平台识别

- 上一版 RAM 探针固定向 DSP 提供 `hw_platform=QRD`，并在字段缺失时填入 `0`。已校验的 PHB110 项目 `22811` 原厂 DTBO 的九条记录均带 `Kalama MTP` 标签。同底包的通用光感和 ICM4x6xx 条目允许 MTP、QRD 两类，另有只匹配 QRD 的光感和加速度条目。此差异会改变传感器配置的匹配范围。原厂设备树标签用于交叉核对，真机调试报告须记录 SMEM 的实际平台值。 [原厂 DTBO 摘要](../build/hardware-peripherals-20261205/stock-peripheral-map.txt) · [原厂注册表入口](../build/hardware-peripherals-20261205/ssc-stock-startup-audit.log)
- 新探针在 FastRPC 附着前，从只读挂载的 `qcom_socinfo` 读取 Qualcomm SMEM 中的平台、子类型和版本。按 Android 字段格式生成 RAM 文件服务使用的 `soc0` 副本，只接收已知的 MTP、QRD 平台及子类型。主机模拟覆盖 MTP、QRD、字段缺失、数字格式错误、未知平台和未知子类型，也复验了单光感订阅与中断后关灯恢复。ARM64 QEMU 用户态用固定版 HexagonFS 逐字节读回六个平台字段，旧有的两条 `json.lst` 路径也通过复测。 [探针代码](../scripts/initramfs/ssc-evidence.sh) · [脚本回归](../build/hardware-peripherals-20261205/ssc-platform-shell-fixture.log) · [ARM64 文件服务回归](../build/hardware-peripherals-20261205/ssc-platform-vfs.log) · [Qualcomm Android 字段格式](https://android.googlesource.com/kernel/msm/%2B/15cf51a0f2ebde6529357685543e0b4170fb3b5c/drivers/soc/qcom/socinfo.c)
- 候选 `probe-ssc-platform-20261206T012711Z` 复用已校验的 PHB110 `PHB110_15.0.0.831(CN01)` SSC 内核配置和 DTB。`boot-ssc-platform.img` 的 SHA-256 为 `6b1de766de65c87f34b3e82df3ceed3b3ddb88bae1faf4ac650016abbb555b83`，Android v4 封装与 AVB 校验通过。ARM64 QEMU 在镜像内核上验证脚本和原厂清单摘要、只读挂载 debugfs 以及 `ssccli` 的 ARM64 入口。原样镜像在通用机器跳过 Salami 硬件采样，在 `/init` 后 `180.04` 秒重启，同名 USB 测试盘的 SHA-256 前后一致。旧的注册表探针继续供对照。真机待核对平台值、QRTR 服务 400、三轴加速度和最低档手电开关前后的实际照度。 [本机镜像位置](../build/hardware-peripherals-20261205/ssc-platform-output-path.txt) · [构建](../build/hardware-peripherals-20261205/ssc-platform-package.log) · [QEMU](../build/hardware-peripherals-20261205/ssc-platform-qemu.log)

## 镜像校验

| 文件 | SHA-256 |
| --- | --- |
| 自编 `boot-ramprobe.img` | `82f9dda7691b3463fe1fffdcbaf635e379895a6aa9c0ef87babf914599541710` |
| 上游 `v0.68-7.3.5/boot.img` | `83384e6eb80c5f3c2768271167b9c0c881c5910ed9e4682f5dd70fc08cc473d6` |
| 自编 `boot-phosh-usb.img` | `d88816171e31f95a07aa672a2ef8b4ce8f8b409e01e7dadcf5852aff0f21899f` |
| 自编 Phosh `rootfs.tar.xz` | `c8760fc0ba3937c82019e4199605eab1dc61327f8e519e6be2caab67394660f4` |

构建镜像和完整日志由本地构建目录保存。可用 `scripts/verify-phosh.sh` 复现 ARM64 用户空间与虚拟 USB 根文件系统启动验证。它接收 `scripts/build.sh phosh` 的输出目录和一个已存在的日志目录。需要以 root 运行，并安装 `qemu-system-arm`、`fdisk` 和 `e2fsprogs`。在 x86-64 上运行时，还需启用构建所需的 ARM64 用户态模拟。

## 12 月 3 日下午复验

- 真机回退基线。北京时间 14:45 从 `PHB110_15.0.0.831(CN01)` 的 A 槽进入已解锁的 Bootloader。核对上表的探针 SHA-256 后临时启动 `probe-f0dde104-20261202T123559Z`。USB NCM 返回构建编号和 Linux `7.3.5-salami-probe` 日志。探针超时后自动重启，14:49 通过 ADB 确认原 A 槽启动完成，`sys.boot_completed=1`。本机日志位于 `build/ramprobe-recheck-20261203T064530Z/`。
- ADSP 静态校验。两种新构建的 initramfs 均含 61 个与 OTA 提取清单一致的文件。按内核 MDT 加载器的规则核对了 54 个 ADSP 分段和 1 个 ADSP DTB 分段的长度。ADSP 的可重定位范围为 `0x4880000` 字节，与 Salami 设备树的保留区域大小相符。ADSP DTB 使用的 `0x20b8` 字节也在相应保留区域内。
- QEMU 外置根过滤复验。用原 Phosh 构建运行扩展后的验证脚本，同名 VirtIO 分区被跳过，缺少系统标记的 USB ext4 分区被拒绝。后者的测试盘 SHA-256 一致。有效 USB 盘切根成功，WSL QEMU 8.2.2 的这次运行在 `systemd-udev-trigger.service` 阶段超时。同一旧构建在 Windows QEMU 11.1 达到 `graphical.target`。两次日志分别位于 `build/verify-phosh-baseline-20261203T070610Z/` 和 `build/verify-phosh-baseline-win-qemu/`。
- ADSP 探针复验。补齐 DRM AUX HPD 桥的内置 KMS 依赖后，从正常入口重建 `probe-adsp-f0dde104-20261203T072203Z`。镜像通过 AVB 封装校验，SHA-256 为 `44e642bd40d0a86a16c852dfcd5446b9c1ca646f0c2a891276b9120312b15462`。QEMU 识别虚拟 USB 盘，从内核第 41.49 秒运行 initramfs，于第 43.39 秒启动 RAM 日志采集，第 222.66 秒正常重启。镜像和串口日志位于 `build/probe-adsp-20261203T072121Z/`。手机上的 ADSP、VBUS 和 UCSI 行为需现场验收。
- ADSP Phosh 构建 `phosh-adsp-f0dde104-20261203T072205Z`。内核和模块包在新输出目录构建。rootfs 阶段复用同轮预先完成的签名 Ubuntu 基底，继续运行原打包脚本。Ubuntu 为 26.04.1 LTS ARM64，Phosh 和 Phoc 为 0.54.0，Phrog 为 0.50.0。initramfs 与 rootfs 中的 ADSP 文件均通过清单校验。ALSA 拓扑仍有原构建的三处路由警告，拓扑二进制与原构建一致，音频待实机验收。
- ADSP Phosh 的 QEMU 验收。运行 `scripts/verify-phosh.sh`，同名非 USB 分区被跳过，缺标记的 USB 分区被拒绝且 SHA-256 保持一致，有效 USB 根切换后到达 `salami-phosh login:`。用同一 rootfs 在 Windows QEMU 11.1 另跑一次，切根后到达 `graphical.target`。日志分别位于 `build/phosh-adsp-20261203T072121Z/` 和 `build/verify-phosh-adsp-win-qemu-20261203T072121Z/`。真实 OTG 供电、外置根和 Phrog 登录仍待现场验收。

| 新 Phosh 构建产物 | SHA-256 |
| --- | --- |
| `boot-phosh-usb.img` | `62b8dce5b64e2ca3e58722b116424d1bfa3abab65140bad6214d30882fdfdb06` |
| `linux-image-7.3.5-salami-phosh-adsp.deb` | `68dd9897c9dd511486c8c4492fd088f6eba70a5237b99d888b991ac1585748c3` |
| `rootfs.tar.xz` | `991213c37ece774a7a32078e69e9a7844e30e4d967b289c36ab1d2d2408ad91d` |

Windows 工作区保留两张启动镜像和校验日志。新 Phosh 构建的完整产物位于 `SalamiBuild-Ubuntu` 的 `/opt/salami-build/phosh-adsp-20261203T072121Z/artifacts/`。本地登录凭据保存在同一 WSL 环境的 `/opt/salami-build/credentials/phosh-adsp-20261203T072121Z.password`。

## ColorOS 16 兼容性复验

- 2026-12-03 16:27，在 PHB110 的 `PHB110_15.0.0.831(CN01)` A 槽上再次用 `fastboot boot` 启动面向 ColorOS 16 的上游 `v0.68-7.3.5` 原版维护镜像。构建编号为 `salami-wireless-040`，内核为 `7.3.5-salami068`，镜像 SHA-256 与上表一致。USB NCM 端点可读，`ufshcd-qcom` 和 `dwc3-qcom` 已绑定，六个 UFS 逻辑盘均报告只读。维护环境的模块清单为空，ADSP、UCSI、GPU、面板、触控、无线及音频仍待对应的真机验证。探针超时回到 Fastboot，普通重启后于 16:31 确认原 A 槽 Android 开机完成。日志位于 `build/cos16-upstream-compat-20261203T082725Z/`。
- 从厂商 CDN 按范围读取 `PHB110_16.0.5.1301(CN01)` 全量 OTA。该机的 `local_OTA.x509.pem` 验证了 payload 元数据签名，提取过程中校验了操作数据和重建的 `modem.img`。ColorOS 16 的 `modem.img` SHA-256 为 `d6d71eaa7d151523f72caddf82e407616b1d072807a93984f49c7d42a7e16b27`。
- 两个版本的 ADSP 文件清单均有 61 项，13 项字节相同，48 项有变化，其中 ADSP 45 项、ADSP DTB 3 项。两套固件的可加载分段数量与文件长度校验均通过，ADSP 可重定位范围为 `0x4880000`，ADSP DTB 的页对齐范围为 `0x3000`，均在 Salami 设备树的保留区内。该结果验证了静态布局，ColorOS 15 底包对 ColorOS 16 ADSP 的认证、启动以及 PMIC GLINK、UCSI、OTG 仍待现场以完整固件组验证。比对记录位于 `build/cos16-ota-lookup/ADSP-comparison.txt`。
- ColorOS 16 对照探针 `probe-adsp-f0dde104-20261203T085032Z` 已从正常构建入口生成。两套探针使用相同的内核来源和配置，initramfs 路径和固件随构建选项变化。新镜像的 SHA-256 为 `d8bde4d40e57a671d06c040a90e037fa30650c2858363cb3e3119f457301558d`，AVB 封装和 61 个固件文件的校验均通过。QEMU 于第 12.87 秒运行 initramfs，第 13.78 秒枚举虚拟 USB 盘，第 193.08 秒正常重启。新镜像和日志位于 `build/probe-adsp-cos16-20261203T084956Z/`。首次实机启动、ADSP 认证以及 OTG 供电和认盘待现场复验。
- 晚间重新构建了含诊断盘日志功能的 ColorOS 16 对照探针 `probe-adsp-f0dde104-20261203T124845Z`。逐项核对新版 ColorOS 15、16 探针的内核配置、源码提交、普通 initramfs 文件的内容和权限，均一致。两轮可以使用同一条线和同一块诊断盘。记录位于 `build/probe-firmware-pair-20261203T124813Z/comparison.txt`，ColorOS 16 对照镜像位于 `build/probe-adsp-cos16-20261203T124813Z/`。
- 从已打包的 Phosh 根文件系统确认了内屏面板、图形、触控、Wi-Fi、蓝牙、音频和充电驱动的文件，以及 Phrog 和 Phosh 程序。清单位于 `build/phosh-adsp-20261203T072121Z/hardware-module-audit.txt`。现场测试顺序见 [下一轮临时启动](firmware.md#下一轮临时启动)。

## USB 实时日志复验

- 2026-12-03 17:19，用已校验的上游 `v0.68-7.3.5` 维护镜像在同一 PHB110 上执行 `fastboot boot`。通过 USB NCM 读取构建编号，并在 Linux 已运行 29.37、81.09 和 135.75 秒时，分别通过维护端口读取实时 `dmesg` 和 USB 状态。三次采样中电脑侧链路均在线，控制器保持外设模式，内核日志内容一致。六个 UFS 逻辑盘在每次采样时均报告只读。
- 启动早期出现既有的 `disp_cc_mdss_mdp_clk status stuck at 'on'` 显示时钟警告，多个 PMIC 温度探测仍在等待驱动，RAM 环境的实时时钟读数落在 1970 年。此次测试从 RAM 运行，`linux_root not usable` 是预期的回退提示。17:22 确认手机从原 A 槽回到 `PHB110_15.0.0.831(CN01)`，`sys.boot_completed=1`。日志位于 `build/usb-live-log-20261203T091901Z/`。手机给 U 盘供电和认盘仍待现场验收。

## USB 命令与硬件状态

- 2026-12-03 17:33，再次用已校验的上游 `v0.68-7.3.5` 维护镜像临时启动同一台 PHB110。初次较长的采样命令只取得部分结果。拆开命令复验后，通过 USB 在 Linux 运行 30.35、79.04、133.82 秒时回收了完整采样，三份内核日志内容一致。手机两次执行固定文本的 SHA-256 校验，回传值均与电脑一致。
- 八个 CPU 核心在线，三组 Qualcomm 调频接口可读，两次采样中有两组频率变化。三个温区读到 35.2–36.7 °C。六个 UFS 逻辑盘状态为 `running`，均报告只读。电源键及其他板载按键已注册，按键事件待现场验证。两次 RTC 时间相差约 103 秒，日期仍显示 1970 年。本轮完整采样位于 `build/usb-hardware-split-20261203T093328Z/`。17:37 确认设备从原 A 槽回到 `PHB110_15.0.0.831(CN01)` 并完成开机。
- 同轮用带 ColorOS 15 ADSP 的探针在 QEMU 通过虚拟 USB 盘运行时插入、拔出和重新枚举测试，定时重启通过。串口日志位于 `build/qemu-adsp-usb-hotplug-20261203T093030Z/`。真机 OTG、屏幕、触控、无线、音频和电池状态继续按现场流程验收。
- 北京时间 20:34，从原 A 槽的 ColorOS 15 临时启动上游 `v0.68-7.3.5`。用 USB 调试端口回收三份实时样本。三组 CPU 各选一个核心，其深度空闲计数分别从 512、343、177 增到 892、673、418。每次都读到 37 个温区，总范围为 29.8–33.6 °C，八个 SPMI 电源管理设备已绑定，硬件随机数接口每次读到 32 字节。USB 保持在线，六个 UFS 逻辑盘报告只读。20:38 确认原 A 槽 ColorOS 完成开机。日志位于 `build/usb-platform-readonly-20261203T123449Z/`。

## USB 双向传输和存储只读复验

- 2026-12-03 17:41，从 `PHB110_15.0.0.831(CN01)` 的 A 槽临时启动已校验的 `v0.68-7.3.5` 维护镜像。PC 通过 USB 维护端口发送 192 字节到手机 RAM，再通过 USB 下载，SHA-256 与原数据一致。手机在 RAM 生成的 1 MiB 文件也经 USB 下载并通过校验。通过同一条线可远程运行命令和抓取 Linux 内核日志。
- 六个 UFS 逻辑盘报告只读，十二个主、备 GPT 表头的签名均可读。八个 CPU 核心在线，手机完成 32 MiB 数据的 SHA-256 计算，和 PC 的结果一致。三个已读温区在 36.0–36.7 °C，USB 链路保持在线。测试使用 RAM，17:45 确认手机从原 A 槽回到 ColorOS 并完成开机。日志位于 `build/usb-module-functional-20261203T094135Z/`。
- 17:56 再次临时启动同一维护镜像。确认 `super` 位于只读 UFS 后，仅读取其开头 64 KiB 的分区布局，通过 USB 下载并校验。Phosh 随包的导入器能校验该布局，找到 708,861,952 字节的单段 `vendor_a`。18:00 确认原 A 槽 Android 开机完成。日志位于 `build/stock-super-layout-20261203T095657Z/`。
- 18:58 通过 Android ADB 复查设备仍运行原 A 槽的 `PHB110_15.0.0.831(CN01)`，`sys.boot_completed=1`。复查日志为同目录的 `android-final-check.txt`。

## 完整系统的虚拟驱动复验

- 使用 `phosh-adsp-f0dde104-20261203T072205Z` 的内核和根文件系统，QEMU 从测试用 USB 盘切根，加载了 Qualcomm 图形、三星面板、Synaptics 触控、ath12k、蓝牙串口、充电管理和三项音频驱动。虚拟网络驱动绑定成功，蓝牙内核接口可打开，Phoc 的软件渲染会话返回了显示输出和 Wayland 接口，虚拟机正常重启。首轮虚拟键盘和平板未收到输入事件。日志位于 `build/phosh-virtual-module-check-20261203T094903Z/`。
- 第二轮显式加载 USB HID 驱动后，QEMU 注入的按键与绝对坐标都被 Ubuntu 的输入接口收到，虚拟机正常重启。该轮音频软件播放和 Phoc 检查超时，两个环节另有独立的通过记录。输入复验日志位于 `build/phosh-virtual-module-check-20261203T103947Z/`。
- 用该构建的 ARM64 ALSA 库往软件 PCM 送入 1,600 帧，调用和写入通过。音频拓扑可解码，三处构建警告所指的名字仍出现在生成的路由里。根文件系统包含 WCN7850 的主固件、辅助固件和对应一加匹配号的 Wi-Fi 板级配置；该匹配号使用参考设备的通用校准数据。手机的 Wi-Fi 连接、外放和录音仍待实测。
- 核对原 Phosh 内核配置后发现缺少 EROFS 支持。系统导入图形固件时会只读挂载 Android `vendor_a` 的 EROFS 文件系统。构建器已为 Phosh 增加 EROFS 模块并检查压缩支持。已从同一版本的厂商 OTA 验签、重建 `vendor.img`，SHA-256 为 `eede3145b9b93a55cb5fe529a4e907501310fe00f5c72e0a975e85eec4904595`。其 EROFS 使用 LZ4 压缩，确认存在导入程序所需的 `a740_zap.mbn` 和 `vpu30_4v.mbn`。记录位于 `build/host/PHB110-15.0.0.831-vendor-test/`。
- 18:50 用新内核包 `aa9848978609fc1961346103619dd132c9bebd72b9b7069d9c87751145ad0935` 与上轮已校验的 Ubuntu 用户空间运行 QEMU。只读的虚拟 `super` 盘使用这台 PHB110 的真实分区布局和已验签的 ColorOS 15 `vendor.img`。运行随系统打包的导入程序后，两份图形固件与原始镜像的 SHA-256 一致，临时映射与挂载均已移除。这轮同时验证了九项驱动加载、ALSA 软件 PCM 和蓝牙内核接口。日志位于 `build/phosh-virtual-module-check-20261203T104832Z-osnh3wz8/`。真机 GPU 加速和视频解码仍待验收。
- 同轮的虚拟 Phoc 会话中，Stevia 软键盘能通过会话服务执行显示和隐藏，两次状态回读取值正确。独立的 Wayland 客户端复测在三秒内未收到接口清单，首轮 Phoc 检查有通过记录。虚拟机正常重启。
- 18:57 从正常构建入口重打了 `phosh-adsp-f0dde104-20261203T095825Z`。封装、产物 SHA-256、ADSP 清单和设备树路径通过校验。正式根文件系统已安装对应内核的 EROFS 模块。Windows 的验证记录和临时启动镜像位于 `build/phosh-adsp-20261203T095749Z/`，完整产物位于 WSL 的 `/opt/salami-build/phosh-adsp-20261203T095749Z/artifacts/`。
- 新构建通过 `scripts/verify-phosh.sh`。QEMU 跳过了同名的非 USB 分区，拒绝了缺少系统标记的 USB 分区且校验值保持一致。有效外置根切换后进入 `graphical.target`。
- 同一构建的完整启动在 Windows QEMU 中通过九项驱动加载、ALSA 软件播放、蓝牙内核接口、Phoc Wayland 接口和 Stevia 软键盘显示及隐藏操作，随后正常重启。该轮自动固件导入服务等待虚拟 `super` 设备超时。虚拟机日志位于 `build/phosh-virtual-module-check-20261203T105707Z-utu0aii9/`。
- 用正式发布的根文件系统另跑 QEMU 专用验收入口。按真机布局接入只读 `super`，直接执行正式导入程序，两份固件的 SHA-256 均通过，临时映射和挂载均已卸载。Phoc、软键盘、软件音频也通过，虚拟机正常重启。日志位于 `build/phosh-virtual-module-check-20261203T110256Z-l9p64d3q/`。
- 19:12 用 WSL 本地磁盘重新运行完整启动。系统识别了虚拟 `super`，自动导入服务成功取出两份固件并通过 SHA-256。九项驱动加载、虚拟网络、软件音频、蓝牙内核接口、Phoc 和软键盘也通过，虚拟机正常重启。日志位于 `build/phosh-virtual-module-check-20261203T110846Z-ddrruwaa/`。首次真机启动仍需记录 `super` 的识别顺序和服务结果。

| EROFS 修复构建产物 | SHA-256 |
| --- | --- |
| `boot-phosh-usb.img` | `c154c47c11f933a3e7a8b59be12e9910683836c090a7599a1e9cb4dac685275d` |
| `linux-image-7.3.5-salami-phosh-adsp.deb` | `aa9848978609fc1961346103619dd132c9bebd72b9b7069d9c87751145ad0935` |
| `rootfs.tar.xz` | `ecf9e72fea2e7f4a656555de8d78d253cc3ebcd2a3db504ddd6053dcd0ad9c81` |

## 音频录放和双指触控复验

- 用已校验的上机 Ubuntu 根文件系统和配套内核启动 QEMU。通过镜像已有的 ALSA 回环设备，播放并录回 48 kHz 的双声道数据，12,000 帧逐字节一致。外放和麦克风的实机路径待验。
- 同一次启动中，用仅供虚拟机测试的触屏模块注入两个触点。Ubuntu 将设备识别为触屏，libinput 分别收到两个触点按下、移动、抬起的事件，位置与输入相差至多一个像素。虚拟机正常重启。日志位于 `build/phosh-virtual-module-check-20261203T131418Z-td1_wiwc/`。[触控事件接口](https://wayland.freedesktop.org/libinput/doc/latest/api/group__event__touch.html)
- 已打包的音频拓扑二进制可解码。三个编译警告指向的播放和收音端点可在对应内核的音频端点定义里找到，板级设备树也连接了相应接口。静态核对还需在真机确认声卡注册和实际出声、录音。记录位于 `build/audio-routes-20261203T131300Z/`。
- 同一台 PHB110 的 ColorOS 15 报告 1440×3216 和 1080×2412，每种分辨率均有 60、90、120 Hz。Linux 面板驱动声明 1440×3216 下的相同三档刷新率，镜像将面板与触屏的启动刷新率都设为 120 Hz。真机进入 Phosh 后先用默认档检查点亮、单指和双指，再检查其他刷新率。

## 图形和视频业务复验

- 用低功耗蓝牙候选 `phosh-adsp-f0dde104-20261203T133228Z` 的配套内核和根文件系统运行 QEMU。EGL 软件渲染的 64 个像素均与参考颜色一致，Vulkan 软件设备初始化成功。镜像里的 Adreno Vulkan 驱动库也通过了加载和接口协商。实机需要确认 Adreno 渲染器和 Phoc 的实际渲染方式。
- 同次虚拟机中，GStreamer 生成并解码了一段 128×96 的 VP9 短片，读到 12 帧，最差一帧的平均像素误差为 0.114/255。短片、压缩文件 SHA-256 和软件解码后的 I420 SHA-256 位于 `build/phosh-virtual-module-check-20261203T141406Z-z62cvo_n/`。现有栈注册了 VP9 编解码和 WebM 容器处理，缺少 `avdec_h264` 及 `h264parse`。镜像已打包 Iris 驱动和 V4L2 插件，实机验收须确认真实解码节点及可用格式。[GStreamer V4L2 插件](https://gstreamer.freedesktop.org/documentation/video4linux2/index.html) · [H.264 软件解码组件](https://gstreamer.freedesktop.org/documentation/libav/avdec_h264.html)
- 测试目录的 `graphics-check.py` 提供真机入口。进入 Phosh 会话后，`python3 graphics-check.py egl-adreno` 核对 Mesa 报出的渲染器并回读像素。`python3 graphics-check.py iris iris-vp9-test.webm expected-vp9-i420.sha256` 要求找到 `qcom-iris-decoder`，显式用其 V4L2 解码器处理短片并对比帧哈希。无 Iris 设备时，脚本已验证会明确失败。真机画面和硬解输出待测。

## 挂起唤醒和 USB 供电状态

- 使用上机候选的配套内核和外置根文件系统，在 QEMU 中由 systemd 连续两次进入 `s2idle`，分别在 12.9 秒和 12.8 秒后由虚拟时钟唤醒。两次都记录了虚拟 USB 控制器报错后重新初始化，随后系统恢复到同一次启动和同一 USB 根盘，醒来后能读回睡前写到盘上的文件并正常重启。虚拟时钟模块只加在测试副本中。真机的电源键唤醒、醒后外置盘和屏幕触控及待机耗电仍待验。日志位于 `build/phosh-virtual-module-check-20261203T142101Z-v8ev4f9w/`。[内核睡眠状态说明](https://docs.kernel.org/admin-guide/pm/sleep-states.html)
- 在另一份 QEMU 副本中，用模拟电池与 USB 电源依次输入 68% 放电、70% 充电、100% 充满、拔线后 99% 放电。Ubuntu 的 UPower 为电池和桌面电池指示接口都返回了相应的电量与状态，也正确更新了外部 USB 电源是否在线。首次模拟充电时仍使用负电流，Ubuntu 保持放电状态。修正模拟电流方向后四个场景全部通过，并正常重启。日志位于 `build/phosh-virtual-module-check-20261203T143011Z-juzuo6tl/`。[UPower 桌面电池指示接口](https://upower.freedesktop.org/docs/UPower.html)
- 20:38 已确认真机从维护 Linux 回到原 A 槽 ColorOS。22:20 在该系统中读取电池状态，电脑的 USB 连接正在供电，电量为 100%，电池温度为 27.8 °C。Android 报告的 900 mA 和 5 V 是该接口的上限字段。真机在 Linux 下的充电和拔插仍待验。记录位于 `build/power-readiness-20261203T142100Z/android-usb-power.txt`。

## 复验内置盘保护和外置盘日志

- 在同一次 QEMU 启动中接入可写的模拟内置盘和真实外置根镜像，两盘均使用 `salami_phosh_usb` GPT 分区名。旧构建正确选中了 USB 盘，模拟内置盘仍报告可写。新构建在切根前锁定了已发现的非 USB 磁盘，另外给晚到的板载 UFS 逻辑盘增加了只读规则。新镜像通过标准外置根检查，模拟内置盘的测试前后 SHA-256 一致。
- 用带只读保护的内核连续启动两次。两个启动中，模拟内置盘均报告只读，USB 根盘仍可写。第二次启动能读到第一次的测试标记和内核启动消息，关机后从测试镜像以 `ro,noload` 读取也通过。`switch_root` 提示只在串口日志出现。日志位于 `build/qemu-otg-journal-20261203T115714Z-vxfzg2au/`。
- 另起的虚拟厂商盘以可写方式接入。新镜像在切根前将它设为只读，进入完整系统后自动导入两份原厂图形固件并校验通过。九项驱动加载、软件音频、蓝牙接口、Phoc 和软键盘通过，虚拟机正常重启。日志位于 `build/phosh-virtual-module-check-20261203T120528Z-uwp8k8d8/`。
- 20:06 再次通过 USB 核对 PHB110 的原 A 槽仍运行 `PHB110_15.0.0.831(CN01)`，`sys.boot_completed=1`。记录位于 `build/qemu-otg-journal-20261203T115714Z-vxfzg2au/android-state-after-offline-work.txt`。

## USB 断开后重连的模拟检查

- 虚拟 USB 控制器首次连接能从探针用的 HTTP 服务读回文件。销毁并重新创建控制器后，NCM 在重新注册网络接口时返回 `-2`。提前释放旧功能、用脚本重建功能以及取消测试用网络命名空间后仍能复现。保留现有探针行为，现场换插前先回收一份日志，再验证接回 PC 后能否继续读取。带首次 HTTP 结果和单独链路复验的日志分别位于 `build/qemu-ncm-reconnect-20261203T113258Z-egc_3e60/` 和 `build/qemu-ncm-reconnect-20261203T120054Z-zu1f3o36/`。
- Windows 的日志采集脚本已通过本机模拟。测试依次提供错误的构建编号、正常日志、USB 请求中断和恢复后的日志。脚本拒绝错误编号，两次连接分别保存，恢复后的 `host` 和 `source` 事件出现在 `latest`。现场入口见 [原厂 ADSP 固件准备](firmware.md#构建和验收)。
- 20:53 另用虚拟 USB 控制器软断开再连接，保留已注册的 USB 网卡和配置。首次 HTTP 日志可读，接回后在 USB 描述符读取阶段返回 `-71`，电脑侧接口未恢复。该测试发生在虚拟控制器，手机保留同一 USB 角色时的拔插行为仍需现场验证。日志位于 `build/qemu-ncm-reconnect-20261203T125345Z-nkwk9zzd/`。

## RAM 探针写入外置诊断盘

- 用包含 ColorOS 15 ADSP 的探针 `probe-adsp-f0dde104-20261203T123144Z` 跑 QEMU。虚拟机同时接入有标记的同名内置盘、缺少标记的同名 USB 盘，以及具备标记的 USB 盘。探针给第三块盘保存构建编号、内核消息和 USB 枚举事件，卸载后用 QMP 拔盘，随后在计时结束时正常重启。前两块测试盘的整盘 SHA-256 在测试前后相同。
- 关机后检查诊断盘 ext4 并离线读取文件，构建编号与启动镜像一致，USB 状态里包含对应分区。日志位于 `build/qemu-probe-usb-export-20261203T124155Z/`。该探针和已校验的 40 MiB 空白诊断盘镜像位于 `build/probe-adsp-20261203T123112Z/`。诊断盘镜像仍需写入待核对的实际外置介质并做真机验证。

## 外置 Ubuntu 的 USB 有线调试

- QEMU 的同一个虚拟 USB 集线器接外置根盘和网卡，分区 `salami_phosh_usb` 从集线器下的 `1-1.1` 路径被识别，并成功进入外置 Ubuntu。实机测试时，集线器和网卡需要一起接在手机上，电脑通过网线连接网卡，外置盘继续留在手机一侧。[QEMU USB 设备说明](https://www.qemu.org/docs/master/system/devices/usb.html)
- 第二个端口 `1-1.2` 的网卡绑定了 `cdc_ether`，但 Ubuntu 随包的 NetworkManager 配置将有线网卡标记为不管理。`nmcli device set … managed yes` 也无法覆盖这条规则。对应记录位于 `build/phosh-virtual-module-check-20261203T152446Z-mle_er2x/`。[NetworkManager 管理规则说明](https://networkmanager.dev/docs/api/latest/NetworkManager.conf.html)
- 只在测试副本本次启动中为该网卡加例外后，电脑通过 USB 网卡完成 SSH 公钥认证，并执行命令读回启动 ID 和根盘 `/dev/sda1`。首次读取系统日志返回错误，记录位于 `build/phosh-virtual-module-check-20261203T152913Z-tv9n363b/`。
- 从原槽 ColorOS 15 通过 ADB 只读查询，手机报告 USB-C 支持双角色。当前接在电脑上时，手机处于 USB 外设模式。此检查保留了现有接线和开机状态。
- 23:37 完成复验。通过 USB 网卡和 SSH 读到了开机时的内核日志，执行命令，下载 1 MiB、上传 128 KiB，两份数据均通过 SHA-256。实时跟踪系统日志也收到了新生成的标记。此次系统日志缺少早期切根消息，开机记录从内核缓冲区另存后经 SSH 取回。单独拔掉虚拟网卡时 SSH 中断，外置根和文件保持在线。接回后重连，启动 ID、根盘和此前上传的文件均一致。虚拟机正常重启。SSH 软件包、临时密钥和有线网络设置用于独立的虚拟机副本。日志位于 `build/phosh-virtual-module-check-20261203T153426Z-c2zxf17q/`，手机上的集线器、网卡和日志通道还需实测。

## 蓝牙和蜂窝固件盘点

- 上机镜像已包含 WCN7850 ROM 20 对应的 `hmtbtfw20.tlv` 和三份 `hmtnv20` 配置，文件以 `.zst` 压缩，内核已启用该格式的固件解压。真机仍需确认蓝牙 ROM 版本、选中的板型配置和配对结果。
- 从已验签的 ColorOS 15 OTA 提取的 `modem.img` 再次通过 SHA-256。按 Linux 加载器的分段规则核对了蜂窝固件的 27 个分段、蜂窝设备树的 1 个分段、IPA 的 3 个分段，以及 CDSP 组的 14 个分段。上机的 Phosh 镜像还需要接入对应固件、`rmtfs` 和 ModemManager 才能验收蜂窝数据。参考脚本把 `modem*` 和 `ipa_fws*` 放在 ADSP 缺失时才执行的分支，现有镜像预装了 ADSP，接入蜂窝时需要独立检查这一组。离线盘点位于 `build/radio-readiness-20261203/stock-firmware-and-packaging.txt`。
- 在本机单独保存上述五组 ColorOS 15 蜂窝固件及源校验值。对照实际编译出的 Salami 设备树，五个固件请求全部对应到文件。独立测试副本装入这些文件后，原有 ADSP 固件也逐文件通过校验。记录位于 `build/radio-readiness-20261203/staged-cos15-firmware.txt`，副本及清单位于 WSL 的 `/opt/salami-build/radio-userspace-test-20261203T143546Z/`。
- 从 Ubuntu 签名源安装了 ARM64 的 ModemManager `1.25.95-1ubuntu1`、`rmtfs` `1.1.1-2` 和 `qrtr-tools` `1.1-2ubuntu2` 到测试副本。安装没有升级或移除原有软件包。Ubuntu 的 `rmtfs` 二进制含四类常见基带存储路径，缺少上游为一加加入的 OEM 路径。用上游提交 `291e16d` 的存储实现和六份合成文件测试了七种请求。静态 OEM 文件用 `_a` 后缀回退，写入只保留在内存里，重新打开后读到原数据，六份文件的 SHA-256 均一致。测试目录位于 WSL 的 `/opt/salami-build/rmtfs-oem-check-20261203T144610Z/`。测试副本仍使用 Ubuntu 自带包，`rmtfs` 默认启动已关闭。接入补丁和真机蜂窝数据仍待验证。[Ubuntu rmtfs 包](https://packages.ubuntu.com/resolute/rmtfs) · [上游一加 OEM 映射补丁](https://github.com/linux-msm/rmtfs/commit/291e16dbd1f1c2cfc660ea7f77767571185e1a3a)
- 用 `phosh-adsp-f0dde104-20261203T133228Z` 配套内核从 QEMU 的 USB 盘启动测试副本。固件清单通过，显式启动的 ModemManager 能响应 D-Bus 查询，按预期返回空设备列表。QRTR 本地查询通过，`ipa` 与 `rmnet` 模块加载后能创建 MTU 1496 的模拟 `rmnet` 接口，随后正常重启。实验使用虚拟网卡创建接口。真实基带启动、SIM 识别和数据收发待验。日志位于 `build/phosh-virtual-module-check-20261203T145237Z-g739ppmt/`。[Ubuntu ModemManager 包](https://packages.ubuntu.com/resolute/arm64/modemmanager)
- 从已校验的上游提交 `291e16d` 构建了独立的 ARM64 `rmtfs` 包 `1.1.1-2+salami1`。构建依赖来自 Ubuntu 签名源，版本与测试副本的现有运行库匹配。服务配置等 `/var/lib/rmtfs` 中六份副本齐全才启动，使用 `-r -o /var/lib/rmtfs -s`，基带写入由 `rmtfs` 保存在内存。软件包、来源和 SHA-256 在 `build/rmtfs-companion-20261203T145900Z/`。上机准备的 Phosh 镜像仍使用先前已校验的构建。[上游一加 OEM 映射补丁](https://github.com/linux-msm/rmtfs/commit/291e16dbd1f1c2cfc660ea7f77767571185e1a3a)
- 从 QEMU 的 USB 盘进入 Ubuntu，用虚拟共享内存和本地 QRTR 客户端复验。Ubuntu 原包拒绝了三个一加 OEM 请求。安装 `1.1.1-2+salami1` 后，软件包和服务配置通过校验，三个请求均能从两份合成文件读取对应内容。模拟写入后能从共享内存读回新数据，两份原文件的 SHA-256 保持一致。虚拟机正常重启。此轮在虚拟机中直接启动 `rmtfs`，真机服务负责的基带处理器启动仍待验。日志位于 `build/phosh-virtual-module-check-20261203T150620Z-869dvauc/`。
- 22:49 在原 A 槽 ColorOS 15 下，通过 ADB 读到两卡槽均报告 `ABSENT`，系统也没有报告已建立的数据连接。真机测试蜂窝数据时需先确认手机识别到可用 SIM。

## 无线连接的用户空间复验

- 在隔离的 QEMU 中用两个虚拟无线接口分别运行热点和待测 Ubuntu 的 NetworkManager。WPA2 密钥协商完成，Ubuntu 从另一个网络命名空间的热点下载了指定内容并逐字节核对。虚拟机随后正常重启。原始日志位于 `build/phosh-virtual-module-check-20261203T132423Z-8z6o2pe9/`。真机 WCN7850 初始化、扫描和连接仍待验。[内核 Wi-Fi 模拟测试文档](https://wireless.docs.kernel.org/en/latest/en/users/drivers/mac80211_hwsim.html)
- 同一上机版 Ubuntu 用两个虚拟经典蓝牙控制器验证了发现、配对和数据回显。BlueZ 在两端都报告 `Paired`，L2CAP 回显通过，同轮 Wi-Fi 加密连接与数据校验再次通过。日志位于 `build/phosh-virtual-module-check-20261203T134647Z-ujmtr199/`。真机还需验证控制器固件加载及外设实际配对。[Ubuntu BlueZ 测试工具清单](https://packages.ubuntu.com/en/resolute-updates/arm64/bluez-test-tools/filelist)
- 同一台 PHB110 在 ColorOS 15 下报告 `WLAN.HMT.1.0`，待测 Ubuntu 的 ath12k 固件二进制中可读到 `WLAN.HMT.1.1`。现有 Linux 镜像的板级匹配号对应一加的参考配置，首次 Linux 启动要记录实际固件版本、加载结果及稳定性。已筛选的安卓版本和 Linux 固件记录均位于 `build/wireless-readiness-20261203T132400Z/`。
- 较早已准备好的 Phosh 内核支持经典蓝牙，`CONFIG_BT_LE` 关闭。Phosh 构建入口已增加 `CONFIG_BT_LE=y` 并在打包前校验该值。新候选 `phosh-adsp-f0dde104-20261203T133228Z` 的 Ubuntu 软件包版本与上机版一致，配置增加 `BT_LE` 和随它启用的 `BT_LE_L2CAP_ECRED`。配置差异位于 `build/wireless-readiness-20261203T132400Z/ble-candidate-config-delta.txt`，启动包和校验清单位于 `build/phosh-adsp-ro-20261203T133154Z/`。
- 在新候选的 QEMU 副本中，两台模拟低功耗蓝牙设备完成广播发现与配对，两端均报告 `Paired`。同轮 Wi-Fi 加密连接、数据校验和虚拟机重启也通过。仅虚拟控制器测试使用了额外的模拟模块与其用户态加密接口。日志位于 `build/phosh-virtual-module-check-20261203T135753Z-pud5qkun/`，真机低功耗蓝牙待验。

## 已准备的上机测试盘

- 只读保护构建编号为 `phosh-adsp-f0dde104-20261203T112118Z`。本地准备盘基于 `phosh-adsp-ro-ready-20261203T121030Z` 的根文件系统，软件包版本与 18:57 已验证的 Ubuntu 构建一致。配套的 `boot-phosh-usb.img` 可在 Windows 的 `build/phosh-adsp-ro-20261203T112029Z/` 找到。
- 6 GiB 测试盘镜像保存在 WSL 的 `/opt/salami-build/phosh-adsp-ro-ready-20261203T121030Z/otg-media/salami-phosh-otg.img`。QEMU 用临时写入层从它进入了 `salami-phosh login:`，启动前后原镜像 SHA-256 一致。Windows 的日志和校验值位于 `build/otg-media-phosh-adsp-ro-ready-20261203T121030Z/`。20:15 电脑的磁盘清单只显示内置 NVMe，准备工作均在本地镜像文件内完成。
- 20:24 复查手机仍在原 A 槽运行 ColorOS 15，USB 供电，电量 100%。记录位于 `build/radio-readiness-20261203/android-readiness.txt`。同轮复查上机测试盘镜像的 SHA-256 通过。
- 将该 Ubuntu 测试盘与已校验的外置诊断分区合并为一份约 6.06 GiB 的镜像。第一个分区是 `salami_phosh_usb`，第二个分区是 `salami_probe_logs`，两个分区的内容分别与来源镜像一致。合并镜像及 SHA-256 清单位于 WSL 的 `/opt/salami-build/combined-otg-20261203T125000Z/`，镜像名为 `salami-phosh-and-logs-otg.img`。
- ColorOS 15 和 ColorOS 16 RAM 探针分别在 QEMU 的合并盘副本上识别两个分区，把日志保存到第二个分区并正常重启。离线读到各自的构建编号，Ubuntu 分区的 SHA-256 均与运行前一致。日志分别位于 `build/qemu-probe-usb-export-20261203T125146Z/` 和 `build/qemu-probe-usb-export-20261203T130100Z/`。
- 使用完整 Ubuntu 的配套内核从同一合并盘切到第一个分区，达到 `graphical.target`。运行前后诊断分区的 SHA-256 一致。最初的两核虚拟机在设备扫描后超时，单核复验达到图形启动目标，最终校验记录位于 `build/qemu-combined-phosh-graphical-20261203T130300Z/`。图形登录仍需实机验收。
- 22:05 完成含低功耗蓝牙候选的合并盘复验。候选的外置根测试到达串口登录，并通过同名非 USB 分区和缺标记 USB 分区的拒绝检查。合并盘再次从第一个分区启动，达到图形启动目标，第二个诊断分区通过前后校验。候选配套启动包位于 `build/phosh-adsp-ro-20261203T133154Z/boot-phosh-usb.img`，合并盘和校验清单位于 WSL 的 `/opt/salami-build/combined-otg-ble-20261203T140125Z/`，镜像名为 `salami-phosh-and-logs-otg.img`。完整记录位于 `build/qemu-combined-phosh-ble-20261203T140245Z/`。

| 准备上机的配套文件 | SHA-256 |
| --- | --- |
| `boot-phosh-usb.img` | `de661fcaa91988d7d63ab81375e80e0ae67b5d5e656bba6b715069e7994567bf` |
| `rootfs.tar.xz` | `20d7d45f2321805150e2b021189dedf4d6b10296c907f371840e4c4655c94235` |
| `salami-phosh-otg.img` | `da7ca9b718218018eea497e53cc4f73d75499791d19865a315ef63e055f4d842` |

### 本机已核对的探针和外置盘组合

12 月 4 日用只读 loop 设备重新检查了现有合并盘。整盘通过清单校验，两个 GPT 分区名正确，诊断分区标记与探针匹配。盘上内核包为版本 `1`，盘内 `boot.img-7.3.5-salami-phosh-adsp` 与表中 `phosh-adsp-f0dde104-20261203T133228Z` 的启动包字节一致。现有合并盘用于 RAM 探针的认盘取证和旧版外置根切换复现。Phrog 登录验收须使用补齐 Ubuntu `login` 软件包后重建的配套产物。内核包 `1+salami20261203T154544Z` 的历史虚拟机验收见[内核更新和回退记录](#外置-ubuntu-的内核更新和回退)。

| 现场步骤 | 配套文件 | SHA-256 |
| --- | --- | --- |
| ColorOS 15 ADSP、OTG 供电和认盘 | `build/probe-adsp-20261203T123112Z/boot-ramprobe.img` | `dbeb187189ebbe497ef404cf3a326f631f31674dbd2b4ff9a7effd02b6c9ea0a` |
| 无线初始化 | `build/probe-radio-qemu-20261204/boot-ramprobe.img` | `e9d49f9078782b6aa872558950558e3a43ee1542ab243545a20cd912225ea1b1` |
| 旧版 Phosh 外置根切换 | `build/phosh-adsp-ro-20261203T133154Z/boot-phosh-usb.img` | `9e2809d5c30ce85f4ed2ff8b5509ed9a7db5b7c4eb5929e52703914197e60375` |
| 旧版 Phosh 根和诊断日志 | WSL `/opt/salami-build/combined-otg-ble-20261203T140125Z/salami-phosh-and-logs-otg.img` | `c1c8fd3b60ce706df8ef9e3eb168cc046c08829c5dbd485075ee1d760d1492c1` |
| 修复登录依赖的 Phosh 启动包 | `build/phosh-adsp-ro-login-aligned-20261203T174108Z/boot-phosh-usb.img` | `d911348583e4bcb87af6b3662e36b6fe2f92c730511f7722384285785bc76032` |
| 与修复版启动包配套的合并盘 | WSL `/opt/salami-build/phosh-adsp-ro-login-aligned-20261203T174108Z/combined-otg/salami-phosh-and-logs-otg.img` | `ac8f92596626ce51b95e5cad57b89eba6d0138a4ed8c10ce036cf178fc03c091` |

装盘前核对实体 USB 介质，再复查所选镜像的校验值。此次源盘和启动包的核对记录见 `build/temporary-boot-pairing-20261204.txt`。

## 外置 Ubuntu 的内核更新和回退

- `phosh-adsp-f0dde104-20261203T112118Z` 与 `phosh-adsp-f0dde104-20261203T133228Z` 打包的启动镜像和蓝牙模块不同，Debian 内核包名及版本都相同。QEMU 实测 `dpkg --skip-same-version --install` 会跳过第二份包。构建入口改用 `1+salami<UTC 构建时间>`，并把包版本写入来源清单。已验证旧版 `1` 排在新版本之前，两个跨日版本也能正确比较。[dpkg 的同版本跳过选项](https://manpages.debian.org/trixie/dpkg/dpkg.1.en.html)
- 12 月 4 日 00:11，用这两套历史包在同一块虚拟 USB 盘上跑通显式安装、换用配套启动镜像、重新安装旧包和再次启动。三次均校验了正在运行的内核配置、盘上的启动包和蓝牙模块。三次启动 ID 各异，外置盘的 ext4 UUID、测试用户文件的 SHA-256 和权限始终一致。同名模拟内置盘一直只读，整盘 SHA-256 在测试前后相同。首次回退安装因并行编译占用 CPU 超时，调整调度和超时后复验通过。日志位于 `build/qemu-kernel-rollback-20261203T155115Z-wrkhf8n5/`。
- 12 月 4 日 00:34 完成带新包版本 `1+salami20261203T154544Z` 的验收。正常构建的产物通过 SHA-256，Ubuntu 用户空间软件包版本与上一套 Phosh 构建一致。标准 QEMU 验证拒绝同名内置盘和缺少标记的 USB 分区，从有效外置根启动到 `graphical.target`。另用同一虚拟 USB 盘离线安装真正的新版包，`dpkg --skip-same-version` 接受了更新，随后用新版镜像启动。将外置盘回退到版本 `1` 后再次用旧版镜像启动，用户文件和模拟内置盘的 SHA-256 一致。标准验证记录和配套启动包、内核包位于 `build/phosh-adsp-ro-20261203T154444Z/`，更新和回退日志位于 `build/qemu-kernel-rollback-20261203T162754Z-og9t7eon/`。

## 12 月 4 日维护镜像硬件复查

- 北京时间 00:42，在已解锁的 PHB110 `22811` 上核对 `PHB110_15.0.0.831(CN01)`、A 槽和已知镜像 SHA-256。通过 Bootloader Fastboot 临时启动上游 `v0.68-7.3.5`，NCM 返回构建 `salami-wireless-040` 和内核 `7.3.5-salami068`。运行第 31.01 秒和第 133.95 秒取得平台采样，六个 UFS LUN 均为只读。内核日志显示 `pmic_pwrkey`、`pmic_resin` 和 `gpio-keys` 已注册。按键实际事件仍待现场采样。
- 中间一条汇总命令未收完整，随后用短命令成功取得设备注册状态。维护镜像有三个输入设备，DRM 未出现卡节点，LED 和远程处理器类为空，未注册声卡、Wi-Fi PHY、蓝牙 HCI 或 WWAN 设备。Phosh 构建 `phosh-adsp-f0dde104-20261203T154544Z` 的配套根文件系统已核对闪光灯、马达、USB 声卡、exFAT、NTFS3 和电池管理模块文件。硬件绑定要用对应的临时镜像验收。
- 00:46，探针超时回 Fastboot 后普通重启，已确认同一台手机从原 A 槽启动同版本 ColorOS，`sys.boot_completed=1`。日志位于 `build/temporary-hardware-audit-20261203T164252Z/`，包括失败采样、短命令复验和 Android 回退记录。

## 12 月 4 日 USB 外置文件系统和声卡复验

- 使用 `phosh-adsp-f0dde104-20261203T154544Z` 的内核和配套模块，校验发布产物后在 QEMU 接入三个虚拟 USB 盘。内核从 GPT 标为 `salami_phosh_usb` 的 ext4 测试根切根。在另外两块盘上分别用 `exfat` 和 `ntfs3` 内核驱动创建文件，卸载后以只读重新挂载并读回相同内容。两项都通过，虚拟机正常重启。串口里 NTFS3 的通过标记紧接着内核消息，首次宿主脚本的整行匹配未通过，复核串口并修正为按标记匹配。日志位于 `build/qemu-otg-filesystems-20261204/`。真机 USB-C 供电和同类外设仍待上机验证。
- 复跑时给同一个虚拟 xHCI 控制器另接 USB Audio 设备。两种文件系统再次通过，`snd-usb-audio` 绑定后注册了 `QEMU USB Audio` 声卡和 `/dev/snd/pcmC0D0p`，虚拟机正常重启。记录位于 `build/qemu-otg-audio-20261204/`。真机 USB 声卡需接入实际设备，再确认播放和录音。

## 12 月 4 日无线 RAM 探针验证

- 从同机型 Phosh 构建复用无线固件和 Salami 板级文件，回读 initramfs 暂存目录核对九项 SHA-256。内核解析后的配置保留了无线探针所需的 14 项内置设置。蓝牙上电检查程序已交叉编译为 ARM64 静态程序，生成的 initramfs 清单含该程序、无线采样脚本和构建标记。
- 固定内核的 Salami 设备树定义了 WCN7850 的 Wi-Fi 和蓝牙共用供电，以及 UART14 上的蓝牙控制器。探针对应适配到设备树标注的 Wi-Fi PCI 设备 `0x1107` 和内核蓝牙串口驱动 `hci_uart_qca`。
- 用合成 sysfs 数据分别检查了无设备、只有 PCI 枚举、Wi-Fi 已绑定且蓝牙上电失败、Wi-Fi 网卡注册且蓝牙上电通过四个日志分支。真实芯片枚举、固件响应和控制器上电待首次真机无线探针测试。构建用法见[无线 RAM 探针](firmware.md#无线-ram-探针)。
- 无线探针 `probe-adsp-radio-f0dde104-20261203T163630Z` 通过产物和 AVB 校验。`boot-ramprobe.img` 的 SHA-256 为 `e9d49f9078782b6aa872558950558e3a43ee1542ab243545a20cd912225ea1b1`。完整产物位于 WSL 的 `/opt/salami-build/probe-adsp-radio-second/artifacts/`。
- QEMU 用该构建的内核，于第 29.82 秒枚举虚拟 USB 盘，第 31.00 秒运行 initramfs，第 31.59 秒启动无线采样，第 113.01 秒报告虚拟机内没有 WCN7850 和蓝牙控制器，第 211.28 秒定时重启。镜像、构建清单、固件校验和串口记录位于 `build/probe-radio-qemu-20261204/`。Windows 采集器通过本地 HTTP 回环测试，首次连接及最新快照中的 `radio-state.txt` 均与测试源文件 SHA-256 一致。

## 12 月 4 日无图形登录的外置根取证复验

- 用 `phosh-adsp-f0dde104-20261203T154544Z` 的已校验内核和根文件系统，在 QEMU 的 USB 测试盘副本上屏蔽图形登录服务，并以无网卡配置启动两次。两次都成功切换到 USB 根、刷新持久 journal，并正常关机。现有内核固定命令行，首次尝试的 QEMU 屏蔽参数未生效，复验将服务屏蔽写入测试盘副本。离线读取时也移除了宿主 `journalctl` 不支持的显示选项。
- 将同一张虚拟 USB 盘以 `ro,noload` 挂载。离线采集器按指定的旧启动 ID 和默认的最新启动分别导出了内核及服务日志。两份报告的启动标记各自匹配，记录的盘上启动包 SHA-256 与 Phosh 发布镜像一致。错误启动 ID 和可写挂载均被拒绝。采集前后虚拟 USB 盘的 SHA-256 一致。证据见 `build/qemu-otg-headless-journal-20261203T171750Z-nuxhjxd2/`。

## 12 月 4 日 Phrog 登录依赖复验

- QEMU 使用 `phosh-adsp-f0dde104-20261203T154544Z` 从 USB 切根并到达 `graphical.target`。关机后读取持久 journal，`greetd` 和 `greetd-greeter` 引用的 `login` PAM 配置缺失，greetd 启动 greeter 时发生 `pam_start: ABORT`，随后达到重试上限。另以只读方式确认旧合并盘有相同缺项。故障日志在 `build/qemu-phrog-login-20261203T173024Z-6_batdsi/offline/services.txt`，盘上配置核对在 `build/temporary-boot-pam-20261204.txt`。
- Phosh 软件包清单显式安装 Ubuntu 签名源的 `login`，正常构建在打包前检查 `/etc/pam.d/login`，标准 QEMU 验证也检查该文件。已验证源中 ARM64 软件包 `login` 包含该文件。初次构建目录为 WSL 的 `/opt/salami-build/phosh-adsp-ro-login-20261203T174108Z/`。[Ubuntu login 文件清单](https://packages.ubuntu.com/resolute/arm64/login/filelist)
- 在旧根文件系统的隔离 ARM64 副本中补入签名源的 `login`，用 `pamtester` 验证 `greetd` 对一次错误测试 PIN 的拒绝、对正确测试 PIN 的接受，以及 `greetd-greeter` 对 `_greetd` 的帐户检查。三项均通过，记录在 `build/phrog-pam-test-20261204.txt`。并行编译时的图形复验在虚拟机系统启动阶段超时，日志在 `build/qemu-phrog-login-20261203T174133Z-vj97jv4v/boot.txt`。
- 新候选复用了先前由 Ubuntu 签名源准备的干净基础系统。包清单核对显示，缓存中唯一未安装的要求项是 `login`。在副本中校验并安装了 ARM64 `login` `1:4.16.0-2+really2.41.3-3ubuntu2.4`，PAM 文件、`dpkg --audit` 和 APT 依赖检查通过后，将该副本接入正常构建。记录见 `build/host/phosh-login-base-cache-20261204.log`。
- 正常构建产物 `phosh-adsp-f0dde104-20261203T174144Z` 通过 SHA-256、AVB 和标准 QEMU 外置根测试。软件包清单显示，基础缓存的 `libtiff6` 低于上一个候选。用 Ubuntu 签名源的软件包恢复到 `4.7.0-3ubuntu5.2` 后，检查新版 `packages.tsv` 只有这一条变化，复用同一启动镜像与内核包。对齐后的产物已通过 SHA-256，目录为 WSL 的 `/opt/salami-build/phosh-adsp-ro-login-aligned-20261203T174108Z/artifacts/`，记录见 `build/host/phosh-adsp-ro-login-aligned-20261203T174108Z.log`。
- 对齐后的根文件系统通过重新打包和标准 QEMU 测试。系统拒绝同名的非 USB 分区、缺标记的 USB 分区，从有效的 USB 根达到 `graphical.target`。合并前的测试盘通过启动前后的整盘校验。合并后 GPT 校验通过，两个分区的 SHA-256 分别与来源一致。记录见 `build/verify-phosh-adsp-ro-login-aligned-20261203T174108Z/`、`build/otg-media-phosh-adsp-ro-login-aligned-20261203T174108Z/` 和 WSL 合并盘旁的 `partition-checks.txt`。
- 新合并盘副本也通过 QEMU 启动实测。内核识别 `sda1` 和 `sda2`，从第一个分区切根并达到图形启动目标。第二个诊断分区和原始整盘镜像在测试前后校验一致。证据在 `build/qemu-combined-phosh-login-20261204/`。
- QEMU 从对齐版构建的隔离副本切换到 USB 根。保留发行版的 `greetd`、Phrog 和 Phosh 会话，用 Phoc 的 headless/Pixman 后端启动。看到 Phrog 密码界面后，经虚拟键盘输入测试 PIN。PAM 接受登录，`loginctl` 显示 `salami` 的 `seat0` 用户会话，Phoc 与 Phosh 均运行，截图显示 Phosh 应用列表。虚拟机正常关机，随后从只读挂载的副本中核对 PAM 的会话日志。启动日志、登录前后状态和截图 `phrog-password.png`、`screen-salami.png` 位于 `build/qemu-phrog-login-20261203T184940Z-afxw4lkw/`。手机内屏、触控和 Adreno 加速仍待真机实测。

## 12 月 4 日 ColorOS 15 ADSP 与 OTG 首轮真机验收

- 北京时间 18:58，在项目号 22811 的国行 PHB110 上，从 `PHB110_15.0.0.831(CN01)` 原 A 槽进入已解锁的 Bootloader Fastboot。核对 SHA-256 后执行 `fastboot boot`，临时启动 `probe-adsp-f0dde104-20261203T123144Z`。电脑通过 USB NCM 取到匹配的构建编号和 Linux `7.3.5-salami-probe-adsp` 日志。ADSP 进入 `running`，PMIC GLINK 的 `PMIC_RTR_ADSP_APPS` 和 Type-C 端口出现。
- 换接 Lenovo SX7 32G 外置盘后，探针在内核第 18.33 秒报告 USB 数据角色为 `host`、供电角色为 `source`，xHCI 注册两个根总线。第 75 秒切回电脑线后，USB NCM 恢复，取回换插前后的日志。内核消息和块设备记录均未显示外置盘枚举。随后只读回取 U 盘的 36 MiB 诊断分区，SHA-256 与刷写后首次校验的空诊断分区一致。
- 探针退出后，19:01:39 通过 ADB 确认原 A 槽 ColorOS 完成开机，`sys.boot_completed=1`。本轮日志位于 `build/field-probe-cos15-20261204T105545Z/`，包括 `capture/latest/usb-events.txt`、`capture/latest/dmesg.txt`、`diagnostic-partition.sha256` 和 `android-return.txt`。供电角色已得到验证，实际口端供电和 U 盘枚举仍需检查。Phosh 外置根等待完成认盘验证。
- 在同一 A 槽 ColorOS 上用同一个转接头和 U 盘对照。现场在约 7–8 秒内看到手机识别 U 盘。Android 的 `UsbHostManager` 在报告 `source/host` 约 0.75 秒后枚举 USB 大容量存储设备（VID:PID `17ef:38ac`）。`vold` 随后报告文件系统不受支持。本机记录为 `android-otg-log.txt`。因此同一套外设在原厂内核下可完成 USB 枚举，首轮探针停在主控制器注册与 USB 设备枚举之间。
- 19:06 用同一已校验的 RAM 探针复测。现场先接空的 OTG 转接头，再插 U 盘，之后接回电脑线。NCM 恢复，但本轮没有记录到主机模式切换、xHCI 根总线创建或 U 盘枚举。第 49.90 秒 Qualcomm DWC3 驱动报告 `port-1 HS-PHY not in L2`。源码确认该消息出自 USB 控制器进入低功耗的路径，随后驱动仍会关闭时钟。这条警告提供了排查方向，尚未建立它和枚举失败的因果关系。19:09:47 确认原 A 槽 ColorOS 完成开机。复测日志见 `build/field-probe-cos15-20261204T105545Z/hotplug-retry/`，真机 Phosh 外置根尚未启动。

## 12 月 4 日 USB 运行时电源管理对照探针

- 用正常的 `scripts/build.sh probe` 入口生成 `probe-adsp-usb-keep-awake-f0dde104-20261204T111614Z`，沿用 PHB110 ColorOS 15 `PHB110_15.0.0.831(CN01)` 的 61 个 ADSP 文件。对比同底包的上一版探针，设备树二进制和固件一致。内核配置差异限于版本、initramfs 路径和只用于已关闭的内核示例的编译器链接能力标记。现有 initramfs 的无线诊断分支因该辅助程序未打包而不执行。
- 新探针只将 Salami DWC3 控制器的 `power/control` 设为 `on`。模拟 sysfs 检查覆盖成功读回、控制器仍挂起和写入失败。USB 取证同时记录运行状态、累计挂起时间和设备枚举。启动镜像已通过 AVB 和 SHA-256 校验，SHA-256 为 `28cb9f1a75d916354b0b2875b725d8f3638f2cac426a443672e98c7896aa3e53`。产物与对照记录位于 `build/probe-adsp-usb-keep-awake-20261204T111533Z/`。
- QEMU 用实际写盘镜像的副本验证 USB 热插入。未标记 USB 盘和模拟内置盘的整盘哈希保持一致。合并盘的诊断分区收到了带构建编号和 `complete` 标记的日志，文件系统检查通过，Ubuntu 分区哈希保持一致。虚拟机于第 1.46 秒运行 initramfs，第 181.58 秒重启。日志位于 `build/qemu-probe-usb-export-20261204T112739Z/`。QEMU 的虚拟板跳过 Salami DWC3 设置，真机还需核对 `control=on`、`runtime_status=active` 和 U 盘枚举。

### DWC3 保持唤醒的真机复测

- 北京时间 19:43，在国行 PHB110（项目号 22811、`PHB110_15.0.0.831(CN01)`、Bootloader 已解锁、A 槽）校验镜像后，通过 `fastboot boot` 临时启动 `probe-adsp-usb-keep-awake-f0dde104-20261204T111614Z`。ADSP 进入运行状态。内核第 1.22 秒记录 DWC3 从 `control=auto status=active` 切换为 `control=on status=active`。换接前后读到的 `runtime_suspended_time` 均为 0。
- 用同一 Lenovo U 盘和 OTG 转接头，带盘一次接上，约 30 秒后接回电脑线。Windows 记录 NCM 断开和恢复相隔约 33 秒。回收日志中未见切到 `host/source`、xHCI 注册或 U 盘枚举，也未再出现 `HS-PHY not in L2` 警告。保持 DWC3 唤醒未恢复这轮认盘，后续需对照 PMIC GLINK 的 UCSI 通知、连接器状态和角色切换。Ubuntu 外置启动等待认盘通过。
- 19:46:25 通过 ADB 确认原 A 槽 ColorOS 开机完成，`sys.boot_completed=1`。U 盘接回电脑后只读核对 36 MiB 诊断分区，SHA-256 与刷写后首次校验的空诊断分区一致，无本轮落盘记录。本机证据位于 `build/field-probe-usb-keep-awake-20261204T114240Z/`，包括 `capture/latest/usb-events.txt`、`capture/latest/dmesg.txt`、`capture/timeline.tsv`、`diagnostic-partition.sha256` 和 `android-return.txt`。

## 12 月 4 日 UCSI 日志探针

- 通过正常构建入口生成 `probe-adsp-ucsi-log-f0dde104-20261204T123413Z`。沿用同底包的 61 个 ADSP 固件文件、设备树和内核配置。日志补丁记录 PMIC GLINK 通知和 CCI、连接变化是否待处理、UCSI 连接器状态、USB 角色请求结果和 DWC3 主机初始化结果。探针使用默认运行时电源策略。启动镜像的 AVB 和 SHA-256 校验通过，SHA-256 为 `6c9643a2ade2fa7d3c95714f14bd0ec4ce130e26f82b2dfba71dd93d6e74971d`。产物及校验记录位于 `build/probe-adsp-ucsi-log-20261204T123331Z/`。
- QEMU 用实际写盘镜像的副本验证。未标记 USB 盘与模拟内置盘的哈希保持一致。合并盘识别两个分区，诊断日志带匹配的构建编号和 `complete` 标记，Ubuntu 分区哈希保持一致。第 181.43 秒自动重启。虚拟机验证了通用 USB 取证路径，PMIC GLINK 的真实通知由手机复测。QEMU 日志位于 `build/qemu-probe-usb-export-20261204T124510Z/`。
- 北京时间 20:49，在同一 PHB110（项目号 22811、`PHB110_15.0.0.831(CN01)`、Bootloader 已解锁、A 槽）用 `fastboot boot` 临时启动此探针。保持电脑线连接时，第 4.09 秒记录到 GLINK UCSI 开始注册，第 5.11 秒记录到连接器的 `source=0`、`partner=1` 及成功的 `request=device`。NCM 稳定连接至探针超时，期间电脑侧的检查仍能看到 Lenovo U 盘。本轮采集的是电脑线连接基线，现场 OTG 换插待补测。20:52:53 通过 ADB 确认原 A 槽 ColorOS 正常开机，证据在 `build/field-probe-adsp-ucsi-log-20261204T124906Z/`。
- 21:19，在同一 PHB110 的 ColorOS 15 A 槽复用已核对 SHA-256 的同一镜像。带 Lenovo U 盘的 OTG 转接头插入后，第 20.46 秒收到 PMIC GLINK 通知及连接器 1 的 CCI。UCSI 读到 `connected=1 source=1 partner=2 flags=0x01`，USB 主机请求和 DWC3 主机初始化均返回 0。xHCI 注册两个根总线。第 44.11 秒拔出转接头前未见外接 USB 设备或块设备枚举。换回电脑线后 NCM 恢复。21:22:43 通过 ADB 确认原 A 槽 ColorOS 正常开机。日志在 `build/field-probe-adsp-ucsi-log-20261204T131900Z/`。这轮结果验证了角色切换，物理端口的 VBUS 和 U 盘枚举仍待验证。
- 对照 `oneplus11-mainline-linux` 的 SM8550 补丁，UCSI 负责角色切换，`qcom_battmgr` 订阅一加 OTG 通知，并通过 PMIC GLINK 设置 OTG VBUS。参考包从内置 `linux_root` 启动，供电驱动可随后从根文件系统加载。当前 RAM 探针和 Phosh 的 `CONFIG_BATTERY_QCOM_BATTMGR` 均为 `m`，核对 initramfs 清单均无该模块，Phosh 的内核包中有 `qcom_battmgr.ko`。另一份 `salami-mainline` 参考配置将该驱动内置。用临时 Kbuild 目录将探针配置的该项改为 `y`，配置复算只有这一项变化，并成功编译 ARM64 驱动对象。记录在 `battmgr-built-in-check.txt`。这个结果支持在下一版 RAM 探针中验证供电驱动提前运行，ColorOS 15 上的 VBUS 请求和认盘效果仍需实测。

## 12 月 4 日 OTG VBUS 对照探针

- 用正常构建入口生成 `probe-adsp-ucsi-log-otg-vbus-f0dde104-20261204T133109Z`，保留上一版 UCSI 日志。设备树和 61 个 ColorOS 15 ADSP 文件一致，initramfs 的差异为构建编号。内核功能配置只将 `CONFIG_BATTERY_QCOM_BATTMGR` 从 `m` 改为 `y`。内置驱动清单和内核日志字符串核对通过。日志覆盖 SM8550 驱动绑定、电源通知订阅、AP 控制、OTG 启停通知和 VBUS 请求结果。
- `boot-ramprobe.img` 的 SHA-256 为 `57a48dc132fe59a8d8a624416065aa086aa7dfb7c5ed44b87a6e08d60d67f74f`，通过镜像与 AVB 校验。产物和配置对照位于 `build/probe-adsp-ucsi-log-otg-vbus-20261204T133030Z/`。物理 VBUS、U 盘枚举和真机回退待同一转接头、同一 U 盘和原插入方向的复测。
- QEMU 用实际写盘镜像的副本完成 USB 热插入和拔出。未标记 USB 盘、模拟内置盘和合并盘的 Ubuntu 分区校验一致。诊断分区收到匹配构建编号及 `complete` 标记的日志，文件系统检查通过，虚拟机于第 181.46 秒重启。日志位于 `build/qemu-probe-usb-export-20261204T134212Z/`。模拟板验证通用识盘和取证流程，SM8550 PMIC GLINK 的 VBUS 请求需要真机确认。
- 北京时间 21:52，在同一 PHB110 的 ColorOS 15 原 A 槽临时启动该探针。内核第 0.12 秒绑定 SM8550 电池管理驱动，第 4.03 秒电源通知订阅及 AP 控制均返回 0。带同一 Lenovo U 盘的转接头按原方向接入，第 31.89 秒 VBUS 开启请求返回 0，第 32.43 秒枚举高速 USB 设备，第 34.09 秒识别块设备 `sda` 和两个 GPT 分区，第 39.09 秒写完诊断日志并卸载。拔出时 VBUS 关闭请求返回 0。21:55:29 通过 ADB 确认原 A 槽 ColorOS 正常开机。真机日志和 U 盘读取记录位于 `build/field-probe-otg-vbus-20261204T135144Z/`。
- U 盘回读确认 `salami-probe.ay9bBb` 有 `complete`、匹配的构建编号和两个 GPT 分区名，诊断文件系统检查通过。原 Ubuntu 分区的 SHA-256 与初次刷写后的回读值一致。

## 12 月 4 日配套 Phosh 外置启动镜像

- 在 ADSP 版 Phosh 中内置 `qcom_battmgr`，使供电驱动能在挂载外置根前工作。从正常 `scripts/build.sh phosh` 入口构建 `phosh-adsp-f0dde104-20261204T135559Z`，使用同一份 ColorOS 15 ADSP 固件和 26.04.1 ARM64 软件包，内核包为 `1+salami20261204T135559Z`。SHA-256、AVB、内置驱动和配套根校验通过。启动包 `boot-phosh-usb.img` 的 SHA-256 为 `3007f185207107324bdcd19767e52b3231afb99bfbc0c29f7e6116394700f709`。记录和启动包在 `build/phosh-adsp-otg-vbus-20261204T135517Z/`。
- 标准 QEMU 验证拒绝同名非 USB 分区及缺少系统标记的 USB 分区，验证 UFS 保护分支，使用有效 USB 盘切根并到达串口登录。另一轮用实体 U 盘的系统分区副本安装新内核包，核对账户和家目录文件校验值，确认仅内核包版本变化。该副本与实际诊断分区组成 QEMU 测试盘，识别 `sda1`、`sda2`，切到 `salami_phosh_usb` 并到达 `graphical.target`。候选变更约 288 MiB，已复核变更数据重建后的 SHA-256。
- 更新同一 Lenovo SX7 32G U 盘上的 Ubuntu 分区并从实体盘读回，SHA-256 为 `e9503a6a90592e34d1baf3af1c41587ad2fa51428be1bfe592b5be4a25c42204`，与 QEMU 验证的系统分区一致。诊断分区和主备 GPT 分别通过写入前后的逐项校验，见 `build/field-probe-otg-vbus-20261204T135144Z/usb-root-update.log`。
- 北京时间 22:34，在同一台 PHB110 的 ColorOS 15 原 A 槽执行 `fastboot boot`，启动包传输和启动请求成功。现场人员按原方向接入同一 OTG U 盘，随后观察到 Linux 启动画面和密码输入界面。Fastboot 及设备核对记录位于 `build/field-phosh-otg-vbus-20261204T143334Z/`。
- 从外置盘副本以 `ro,noload` 读取本次 journal。第 10.44 秒枚举 USB 盘，第 12.39 秒识别两个分区，第 13.08 秒切到 `/dev/sda1 (salami_phosh_usb)`。盘内启动包与 Fastboot 镜像的 SHA-256 一致。第 264.55 秒 `greetd` 为 `salami` 打开用户会话，现场人员看到 Phosh 桌面。NetworkManager 在第 310.37 秒完成 Wi-Fi 连接并取得 DHCP IPv4。此次构建的软件包清单无 SSH 服务端，同网段电脑测试 TCP 22 超时。
- 日志显示 Adreno 在第 43.08 秒初始化失败，固件导入服务在第 48.60 秒完成，Phoc 实际使用 llvmpipe/Pixman。硬件图形加速待验。第 668.00 秒 logind 开始正常关机。北京时间 22:48:27 通过 ADB 核对同一 PHB110 的 `ro.boot.slot_suffix=_a`、`PHB110_15.0.0.831(CN01)` 和 `sys.boot_completed=1`。日志在上述现场目录的 `offline/`，原厂回退记录为 `android-return.txt`。

## 12 月 4 日数字密码和 SSH 镜像

- 通过正常 Phosh 入口构建 `phosh-adsp-f0dde104-20261204T145934Z`，内置 Ubuntu ARM64 `openssh-server` 版本 `1:10.2p1-2ubuntu3.8`。本机 `salami` 使用 8 位数字密码。启用 SSH 服务并预置电脑公钥，设备首次启动时生成主机密钥。交付镜像保存在 `build/phosh-adsp-numeric-ssh-20261204T145126Z/artifacts/`，凭据留在本机受限目录。
- 启动包、内核包和根文件系统通过 SHA-256 校验，Windows 副本复核通过。AVB 校验通过，DTB、早期内核功能配置和 ADSP 固件与已上机的上一版一致。启动包的 SHA-256 为 `45f2432d952f9431e08e655e77950050ddb495b5c81f1bdbc7b5351097eea900`。
- 标准 QEMU 验证拒绝同名非 USB 分区及无发行标记的 USB 分区，保护模拟内置盘，并从有效 USB 分区切根进入串口登录。图形测试用镜像实际配置的数字密码启动 `salami` 的 Phosh 会话。虚拟机生成 SSH 主机密钥，电脑用配套私钥登录成功，服务端仅提供公钥认证。图形和 SSH 记录在该构建目录的 `qemu-auth-verified.txt`，外置根回归记录为 `qemu-boot-verified.txt`。此版真机启动和局域网 SSH 待验。
- 用同一 Lenovo SX7 32G 的上一轮正常关机快照作为回退基线，将新包解出为配套 ext4 分区。检查文件系统、启动包、内核包版本、数字密码哈希和 SSH 公钥。盘上没有可复用的 NetworkManager Wi-Fi 配置。用待写分区和原诊断分区做 QEMU 回归，通过两个 GPT 分区枚举、USB 切根、登录提示及 SSH 服务启动。
- 更新实体 U 盘系统分区后完整读回，SHA-256 为 `360a75aa1de2d62e0bb6a435056e0a32592218b1a9262300350cf93e05ab06b3`。与待写分区一致，原诊断分区和主备 GPT 也各自通过写入前后校验。现场目录为 `build/field-phosh-numeric-ssh-20261204T153734Z/`，读回记录为 `usb-root-update.log`。

## 12 月 5 日真机 SSH 与硬件调试

- 北京时间 12 月 4 日 23:59，复核 PHB110、底包、解锁和原 A 槽后临时加载数字密码和 SSH 镜像。现场按原方向接入同一 OTG U 盘并连接 Wi-Fi。通过电脑密钥登录 `salami`，远端报告 `oneplus,salami`、`/dev/sda1` 外置根、内核包 `1+salami20261204T145934Z` 和运行中的 SSH。六个 UFS 逻辑盘继续报告只读。
- 在 Phosh 屏保激活、背光 `bl_power=4` 时，Wi-Fi 仍连接，SSH 可以新建会话。将交流电和电池模式下的自动挂起从 `suspend` 改为 `nothing`，保留 300 秒熄屏。超过原 900 秒自动挂起时限后，记录仍显示熄屏、Wi-Fi 联通和 SSH。设置和采样在现场目录 `overnight-power-policy.txt` 和 `overnight-connectivity.tsv`。
- 参考设备树的两枚 TFA9873 在地址 `0x34`、`0x35`，系统初始没有声卡，延后探测原因是 `Secondary MI2S Playback: codec dai not found`。从与本机内核同源的驱动单独构建 `snd-soc-tfa987x.ko`，核对架构、vermagic 和 SHA-256 后在真机加载。两枚功放报告修订版 `0x0b73`，注册 `salamisnd` 和播放、收音 PCM，PipeWire 显示内置扬声器和主麦克风。日志位于 `overnight-tfa987x.txt` 和 `overnight-alsa-bluetooth.txt`。
- 图形固件导入完成后，单独重试已分离的 GPU 得到 `ENODEV`。GPU 和 GMU 都使用尚未绑定的 `3da0000.iommu`，该 IOMMU 开机探测返回 `-110`。在外置 Ubuntu 中经平台总线单独重试 GPU IOMMU 后成功绑定，Adreno 创建 `renderD128`。普通用户在熄屏时用 `FD740` 完成 EGL 画面渲染及 64 像素读回，Vulkan 识别 `Turnip Adreno (TM) 740`。现有 Phosh 会话仍需新启动验证渲染器切换。见现场目录 `overnight-gpu-smmu-drivers-probe.txt` 和 `overnight-adreno-render.txt`。
- 暂停期间三次新的 EGL 测试均从 GPU 运行时挂起恢复，像素校验通过，Wi-Fi 连通且面板保持熄屏。隔离的无屏幕 Phoc 会话也通过独立渲染节点选中 Turnip Adreno 740。内屏 DPU 成功导入线性 Adreno DMA-BUF 并创建帧缓冲。将真机验证过的晚探测顺序接到图形登录之前，Phrog 和 Phosh 在渲染节点可读写时选择该节点。
- 用零值 PCM 启动内置扬声器的硬件播放，上下两颗 TFA9873 的 DAPM 端点都由 Off 变为 On。主麦克风 PCM 进入运行态，采样数据当场丢弃。Iris 物理解码器解出 12 帧 VP9，像素 SHA-256 与参考一致。用真机 Iris 硬件编码和解码 12 帧 H.264，解码后最差一帧的平均像素误差为 0.036/255，内屏保持熄灭。日志为 `overnight-iris-h264-roundtrip.txt`。
- WCN7850 完成 UART 固件配置，蓝牙管理接口报告缺少 public address，BlueZ 暂无可用控制器。保存的 ColorOS 属性该项为空。按参考工程加入只在提供原厂地址时运行的 udev 及 systemd 配置，原厂地址待 ColorOS 开启蓝牙后从本机取得。内屏报告 `1440×3216` 的 60、90、120 Hz，面板和 Synaptics 触控均配置 120 Hz。OTG 实测为 USB 主机与供电源，UPower 报电池放电；充电和整机休眠唤醒待现场验证。
- 通过常规 Phosh 构建生成 `phosh-adsp-f0dde104-20261204T162756Z`，加入 TFA987x、GPU 晚探测与图形会话渲染节点选择，沿用当前数字密码和 SSH 公钥。产物在 `build/phosh-adsp-hardware-20261204T162523Z/artifacts/`，启动包 SHA-256 为 `82d824d15ce7147718f0f5b8d38d094dfbb15cdae01ef6d918fd56a60aa0a946`。AVB、产物校验、Windows 副本和 QEMU 外置根切换通过。QEMU 在 Phrog 输入 8 位密码后启动 Phoc/Phosh 会话，SSH 公钥登录成功且密码登录被拒绝，见 `qemu-auth-verified.txt`。新版待真机复验。
- 新版在 QEMU 通过两轮 RTC 定时唤醒。两次唤醒日志均记录虚拟 xHCI 重新初始化，外置 USB 根仍可读。复验结果在构建目录的 `qemu-suspend-verified.txt`，完整日志在 `build/phosh-virtual-module-check-20261204T172102Z-hydfe7k0/qemu-module-serial.txt`。
- 按 Lenovo 测试盘现有的 6,440,353,792 字节系统分区尺寸预制新版 ext4，并核对文件系统、配套启动包、音频模块与登录配置。QEMU 同时枚举系统分区和诊断分区，完成 USB 切根并启动 SSH。校验和日志见构建目录的 `lenovo-root.sha256` 和 `lenovo-stage-verified.txt`。实体盘继续为夜间实测提供根文件系统。

## 12 月 5 日 PHB110 驱动实测与参考项目对照

本轮通过 Wi-Fi SSH 连接前一晚临时启动的同一台 PHB110。实机内核包为 `1+salami20261204T145934Z`，根文件系统在 Lenovo U 盘 `/dev/sda1`。型号、ColorOS 15 底包、解锁状态与原 A 槽取自本次启动前的 Android 和 Fastboot 记录。全程沿用这次启动，六个内置 UFS 逻辑盘均保持只读。此次仅为三段键单独编译了候选模块。

| 项目 | 12 月 5 日取得的真机或原厂证据 | 仍要确认 |
| --- | --- | --- |
| 蜂窝数据、GNSS | 基带离线，IPA 因缺少 `ipa_fws.mdt` 返回 `-2`。当前根盘缺基带固件、ModemManager 和 rmtfs，QRTR 未发现移动数据、网络注册和定位服务。电脑上的本机五组固件已按清单复核，ARM64 软件包已备齐。 | 安排现场回退后首次启动基带，再验证测试 SIM 注册、4G/5G 上网、断线重连及室外定位。蜂窝通话另列后续。 |
| NFC | 同机原厂 A 槽九个 DTBO 条目的项目号 `22811` 均标注 `SN110T`。Linux 已有 NXP NCI 模块，运行中的设备树缺 NFC 节点，未注册控制器。 | 先核对本板供电、复位和中断，再验证控制器注册与实卡读取。 |
| 运动、方向、光线与距离传感器 | 本次 IIO 仅有 PMIC ADC 和两路温度接口。已校验的原厂 persist 备份有多款 IMU、光感和距离器件的配置，实时传感器尚无读数。 | 确认本机实际传感器与数据通道，再验加速度、陀螺仪、指南针、旋转、自动亮度及遮挡。 |
| 三段式静音键 | 原厂 DTBO 同时列出 IST8801 和 MXM1120 两种霍尔器件。运行中的设备树缺对应子节点。已用同内核编译 IST8801 模块并核对架构、版本和设备别名。 | 从 ColorOS 的实际驱动绑定辨认器件，再测试三个档位。候选模块尚未加载到手机。 |
| 蓝牙 | 从本机已校验的 ColorOS 备份取得原厂地址，以 `0600` 存到外置根。WCN7850 注册为 BlueZ 控制器、成功上电，实际发现 4 个设备，随后停止扫描。外置根的地址初始化服务运行成功。 | 冷启动自动注册、指定 BLE 或经典外设配对、键鼠输入、耳机播放和重连。 |
| GPU、视频 | FD740 完成 610 次离屏渲染读回，采到 220 和 680 MHz，空闲后恢复运行时挂起。Iris 新增 12 帧 HEVC 编解码回环（最差帧平均像素误差 0.0454/255）与 12 帧 AV1 硬解（像素哈希与电脑软解一致）。 | 默认内屏 Phrog/Phosh 冷启动的渲染器、播放器与远程桌面加速。临时加载 Ubuntu 解析插件后，普通 H.264/HEVC 样片通过，AV1 WebM 自动播放漏首帧（11/12），显式指定该样片的码流格式后为 12/12。 |
| 音频 | 在双功放静音播放、主麦克风采集通过后，单独切换 Mic2，硬件 PCM 以 48 kHz、S16_LE 运行。结束时恢复 Mic1。 | 现场听上下扬声器、分别回放两路麦克风，核对声道和音质。 |
| 显示、输入、闪光灯、振动 | 触屏提供十个多点槽位，驱动声明电源及音量键。闪光灯亮度短时从 0 切至 1 后回读并归零，马达成功接收并释放零幅度效果。 | 实际多指、按键、双击唤醒、手套模式、60/90/120 Hz 切换、亮度和 HBM，以及肉眼观察和非零振动手感。 |
| 充电、USB、休眠 | USB 主机给根盘供电，链路协商为 480 Mbit/s。RTC 与系统校时一致，清醒状态下闹钟触发并清除。收尾时整机挂起成功及失败计数均为 0。 | 需在场换接原装充电器或扩展坞，验证充电方向、SUPERVOOC、限充和外设。另测整机挂起及唤醒后根盘和 Wi-Fi 恢复。 |
| CPU、温控、Wi-Fi | 短负载下三个 CPU 策略分别升至 2.016、2.803、2.957 GHz，系统枚举 47 个热区。Wi-Fi 在 5 GHz 实际承载 SSH，扫描缓存也含 2.4 GHz 热点。 | 验证性能档、温控降频、持续负载和功耗。换至 2.4 GHz 热点后验证关联及重连。 |
| 摄像头、屏下指纹 | 本次仅见 Iris 编解码器的两个视频节点，尚无摄像头出图和指纹录入证据。同机型主参考将两项标为未支持。 | 按项目范围列为后续适配。 |

各项可复核的原始输出在本机 `build/field-hardware-20261205T0004Z/`。蜂窝和原厂资料对应 `root-check.log`、`detail.log`、`radio-staging.log`、`stock-detail.log`、`sensor-registry.log` 和 `hall-build.log`。蓝牙、音视频对应 `bluetooth.log`、`bt-install.log`、`mic2-profile.log`、`hevc.log`、`av1-tu.log`、`media-trace.log` 和 `isolate-live.log`。调频、电源及收尾见 `power-input-audio.log`、`gpu-net.log`、`wake-wifi.log` 和 `final-health.log`。

对照采用仓库固定版本。同机型主参考 `f0dde104` 报告移动数据、蓝牙外设、快充和内屏桌面加速可用，音频为部分支持。另一套 Salami 补丁 `ffcc6079` 提供霍尔驱动、NFC 设备树和 IPA 修改。Ubuntu 打包项目 `d52d8c6c` 提供 Android 15 固件及 ALSA 配置。一加 10 Pro 的 NFC、传感器、GNSS 和相机记录仅供选择测试方法。[一加 11 硬件支持表](../references/oneplus11-mainline-linux/README.md#硬件支持) · [Salami 补丁目录](../references/salami-mainline/patches/) · [Ubuntu 移植说明](../references/ubuntu-oneplus-salami/README.md) · [一加 10 Pro 实测记录](../references/oneplus-negroni-arch-linux/docs/status.md)

## 下一轮真机验收

### 参考项目的硬件支持和临时启动入口

范围来自固定版本的[参考项目硬件支持表](../references/oneplus11-mainline-linux/README.md#硬件支持)。本机验收目标为 PHB110 `22811`、`PHB110_15.0.0.831(CN01)`。RAM 镜像用 `fastboot boot`，适合分开验证驱动初始化。涉及图形会话、系统服务和实际业务时，使用同样通过 `fastboot boot` 启动的 Phosh 外置根。首次试启动每种新镜像时安排现场回退。

| 参考项目功能 | 临时启动入口 | 本机证据与通过条件 |
| --- | --- | --- |
| UFS 与存储 | 已验证的维护镜像 | 已实测六个 UFS LUN 可读取且为只读、主备 GPT 表头可读取。写入、TRIM 和文件系统读写测试使用外置盘。 |
| 内屏、亮度、HBM | Phosh 外置根 | 真机显示 Phrog 和 Phosh，并枚举三档 DRM 模式。实际切换刷新率、低亮度及 HBM 待现场回归。 |
| Synaptics 触控 | Phosh 外置根 | 真机触屏登录及联网通过，触控和面板配置同为 120 Hz。切刷新率时的同步、多点、息屏双击与手套模式待现场。 |
| Adreno GPU 与桌面 | Phosh 外置根 | 真机 GPU 晚探测、EGL 像素、Vulkan 和隔离 Phoc 已通过。用新包冷启动验证默认 Phrog 和 Phosh 的硬件渲染。 |
| 电源键、音量键 | 维护镜像或 Phosh 外置根 | 维护镜像已注册按键。现场逐键按下和松开，核对 Linux 输入事件，再验证会话行为。 |
| 三段式静音键 | 确认原厂绑定后单独安排 RAM 验证 | IST8801 候选模块已单独编译。确定本板使用的霍尔器件后读取三个实际位置及切换事件。 |
| Wi-Fi | Phosh 外置根 | 真机取得 DHCP IPv4，电脑通过 SSH 执行命令并传输文件。熄屏状态下的新连接和持续采样通过。 |
| 蜂窝数据 | Phosh 外置根 | 已在 QEMU 验证部分 QRTR、ModemManager 和远程文件服务。真机先确认固件和基带启动，再用测试 SIM 验证 APN、注册和数据传输。 |
| 蓝牙 | Phosh 外置根 | 已用本机原厂地址注册、上电并扫描。待测冷启动、配对、HID 和音频。 |
| USB-C 双角色与外设 | 维护镜像、ADSP RAM 探针和 Phosh | 真机已验证电脑 NCM 和 OTG 供电、U 盘切根。扩展坞、键鼠、网卡及外置声卡待验证。 |
| Iris3 视频编解码 | Phosh 外置根 | H.264、HEVC 硬件编解码，VP9、AV1 硬解通过。跟进 AV1 WebM 首帧与应用内加速。 |
| 扬声器与麦克风 | Phosh 外置根 | 真机双功放和两路麦克风的硬件路径通过，待现场听测声道、音质及收音。 |
| 电池、充电和 SUPERVOOC | ADSP RAM 探针或 Phosh 外置根 | 真机读取电池数据并验证 OTG 为供电源；原装充电器下功率和温度待现场验收。 |
| CPU/GPU 调频与温控 | 维护镜像和 Phosh 外置根 | 三组 CPU 和 GPU 在短负载下实测变频，热区可读。待验性能档、持续负载和温控降频。 |
| 闪光灯、马达 | Phosh 外置根 | LED 低档亮度指令与零幅度振动效果通过，待现场观察光线和短脉冲。 |
| 摄像头、屏下指纹 | 驱动适配后单独安排临时验收 | 参考实现标为未支持，沿用项目的后续验收安排。 |

### 已有证据和现场检查

| 模块 | 已有证据 | 现场要确认 |
| --- | --- | --- |
| USB 连电脑 | 真机 RAM Linux 可以双向传文件、执行命令和抓日志。外置 Ubuntu 在 QEMU 中通过 USB 网卡跑通 SSH 和实时日志 | 新探针的 PC 链路，完整 Ubuntu 通过实际集线器和网卡调试 |
| USB 供电、外置根 | RAM 探针识别 OTG 盘两个分区。PHB110 已从该盘切根并启动 Ubuntu，正常关机后回到原 A 槽 | 复验交付镜像的外置根和回退 |
| 内屏、GPU、触控和登录 | 真机完成触屏登录，Adreno 的 EGL、Vulkan 与隔离 Phoc 通过 | 实体内屏上的默认硬件渲染、亮度、刷新率和软键盘完整回归 |
| Wi-Fi、蓝牙 | 熄屏下通过 Wi-Fi SSH 传输，WCN7850 已能发现周边设备 | 验证指定外设的配对、输入或音频，以及重连 |
| 音频、充电 | 上下功放和两路麦克风硬件 PCM 通过，外置盘供电角色正确 | 现场听测外放和收音、原装充电器充电 |
| 电源键、时钟、休眠 | 按键已注册，本轮真机 RTC 日期正确，清醒闹钟通过。QEMU 两次唤醒后均恢复 USB 根盘 | 实际按键、整机睡眠唤醒和醒后外置盘 |
| 蜂窝数据 | ColorOS 15 五组固件通过校验。QEMU 验证了 ModemManager 查询、QRTR 和模拟网卡创建 | 识别 SIM、连接运营商并传输数据 |
| 内核更新和回退 | QEMU 在同一外置盘上通过旧版、新版、旧版三次启动，用户文件校验一致 | 在实机更换配套启动包和内核模块，回退已验证构建 |

首次进入真机 Phosh 后，保存 `journalctl -b -k` 和 `journalctl -b -u salami-import-gpu-firmware.service`。核对 `/dev/disk/by-partlabel/super` 是否及时出现，以及服务是否取到了两份图形固件。

测 Wi-Fi 和蓝牙时保存 `journalctl -b -u NetworkManager.service -u bluetooth.service`，并在内核日志中核对 `ath12k` 和 `Bluetooth` 报出的芯片、固件及初始化结果。

手机关机后，在 Linux 电脑上核对外置盘的 `salami_phosh_usb` 分区，再以 ext4 `ro,noload` 挂载。用 [离线日志采集脚本](../scripts/collect-phosh-journal.sh) 读取盘上最新一次启动的内核和服务日志。

```sh
sudo bash scripts/collect-phosh-journal.sh /mnt/salami-phosh build/field-phosh-latest
```

输出带有启动列表 `boots.txt`、本次收集的 `boot-id.txt`，以及外置根内启动包的 `boot-images.sha256`，后者可与上机前校验的 Fastboot 镜像对照。复查旧的一轮时，把 `boots.txt` 中对应的 32 位启动 ID 作为第三个参数，另选输出目录。日志留在本机。外置盘上尚无持久 journal 时，先用 RAM 探针和外置诊断分区的记录检查早期启动。

## 12 月 5 日 COS15 内刷前复核

通过已有 SSH 主机密钥与客户端公钥登录正在运行的外置 Ubuntu。实时设备树为 `oneplus,salami`，内核为 `7.3.5-salami-phosh-adsp`，内核包为 `1+salami20261204T145934Z`。手机根盘里的 boot 镜像、本机 Fastboot 使用的副本和发布清单的 SHA-256 一致。此次启动前的 Android/Fastboot 记录为 PHB110、项目号 22811、`PHB110_15.0.0.831(CN01)`、已解锁、A 槽。主线 Linux 启动参数未导出这些 Android 槽位字段。本轮检查沿用同一开机实例。

| 项目 | 本轮实测 | 验收范围 |
| --- | --- | --- |
| 内屏 | 唤醒前内屏连接、背光关闭。现场点亮后 `card0-DSI-1` 为 `connected/enabled`，背光 `bl_power=0`，Phoc 会话报告 1440×3216 的 60/90/120 Hz 模式。现场确认画面和操作正常。 | 当前 USB 构建的亮屏与显示。各档刷新率尚未逐档切换。 |
| 触控 | 内核识别 Synaptics S3908，udev 标记为触屏，现场确认滑动有响应。两次采样间驱动中断总数从 7338 升到 7783。较早的 115 秒输入采样期间屏幕持续关闭，捕获事件为零。 | 单指现场交互已有结果。这里的中断数不能换算为手势数，多指及边缘尚待验。 |
| Wi-Fi 与 SSH | 电脑新建 SSH 会话，回程路由经 `wlp1s0`，驱动为 `ath12k_wifi7_pci`。经同一新连接发送并读回 1 MiB 随机数据，长度与 SHA-256 一致。SSH 已设开机启动，无线连接设为自动连接、所有用户可用。 | 当前外置根已可远程调试，包括熄屏状态。新根盘的自动重连和首次登录前 SSH 需单验。 |
| 内置盘与原厂备份 | 当前根盘为 USB ext4 `/dev/sda1`。六个 UFS LUN（本次为 `sdb`–`sdg`）只读，原始备份时则枚举为 `sda`–`sdf`。按 UFS LUN、分区名和尺寸核对，10 个启动镜像、12 段 GPT 与现机逐字节哈希一致。九个校准/NV/板级镜像中六个相同，其余三项已追加当日加密备份。 | 六套 GPT 已在内存稀疏盘恢复并复核。Android 个人文件需另备份。[备份内容与解包](../backups/README.md) |

本机只读复核输出在 `build/cos15-migration-audit-20261205/` 的 `live.txt`、`display-wifi.txt`、`live-partition-check.txt`、`backup-check.txt` 和 `delta-verified.txt`。现场基线的启动哈希为 `45f2432d952f9431e08e655e77950050ddb495b5c81f1bdbc7b5351097eea900`。后续 `1+salami20261204T162756Z` 为单独候选，其 QEMU 结果不能代替此次实机结论。

从建档电脑的仓库根目录接入当前会话可使用下列命令。手机的图形登录密码与 SSH 公钥分别使用。重装根盘或 DHCP 改变地址时，先在现场核实地址与 SSH 主机指纹。

```powershell
$field = 'build/field-phosh-numeric-ssh-20261204T153734Z'
$key = 'build/phosh-adsp-numeric-ssh-20261204T145126Z/client/ssh_ed25519'
$phoneIP = Read-Host '手机当前的局域网 IP'
ssh -F "$field/ssh-client-config" -i $key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$field/ssh-known-hosts" "salami@$phoneIP"
```

## 12 月 5 日内置根选盘模拟

从实机基线 `phosh-adsp-f0dde104-20261204T145934Z` 的 Kbuild 对象另行链接 QEMU 专用 Image。基线同时启用 `CONFIG_CMDLINE_FORCE` 和 `CONFIG_INITRAMFS_FORCE`，本次将测试选择器编入独立内核。选择器仅接受 QEMU 虚拟板，在虚拟 VirtIO 块设备上检查盘身份、4096 字节逻辑扇区、GPT 分区名和 PARTUUID，随后以 ext4 `ro,noload` 检查系统标记。测试数据使用已校验的实机 Ubuntu 分区副本，全部虚拟盘通过 QEMU 快照层接入。

| 虚拟磁盘条件 | 结果 |
| --- | --- |
| 分区名正确，PARTUUID 错误 | 拒绝切根并关机。 |
| USB 盘带相同分区名和 PARTUUID | 拒绝切根并关机。 |
| 目标盘、分区名、PARTUUID 正确，缺专用根标记 | 只读检查后拒绝切根并关机。 |
| 有效 VirtIO 根与同名、同 PARTUUID 的 USB 盘同时接入 | 按总线和盘身份选中 `/dev/vda1`，成功切根，Ubuntu 26.04.1 到达串口登录提示。 |

首次启动时 OpenSSH 服务已运行，根盘自带的 NetworkManager 策略只自动管理无线和蜂窝接口，虚拟有线网卡未能承载 SSH。在隔离副本中为测试网卡预置自动连接，给首次 SSH 会话预留足够时间后，在无人图形登录的情况下，用原配套客户端密钥经回环转发连入 Ubuntu。远端确认根为 ext4 `/dev/vda1`，盘身份和 PARTUUID 匹配，内核包为 `1+salami20261204T145934Z`。这次使用虚拟以太网，真机内置根的 Wi-Fi 首次联网仍待验。复跑结束后原始实机 ext4 快照的 SHA-256 与原读回记录一致。

另解析初始备份中的主 GPT，核对分区项 CRC32。原厂布局中没有 `linux_root` 或 `linux_home`。含 `userdata` 的 LUN 在 GPT 首末可用 LBA 之间没有未分配扇区。`userdata` 占 489,791,553,536 字节，Android 文件系统内的可用空间也属于这个分区。本次选盘试验用的是合成 GPT。真机阶段还需改用 Salami UFS 控制器和 LUN 的判定，并验证原厂分区写保护。日志和测试代码在 `build/cos15-qemu-internal-20261205/`。

### 同机原厂 GPT 副本分区与回退演练

使用 PHB110 的 12 份已校验 GPT 捕获，在电脑私有临时目录重建六个等容量的稀疏虚拟盘，逻辑扇区均为 4096 字节。普通分区内容用稀疏空区和模拟数据代替。下表为此次虚拟盘方案，LBA 含首尾，64 GiB 是演练选用的容量。

| 所在盘及分区 | 原厂 LBA | 模拟改表后 LBA |
| --- | --- | --- |
| `userdata` 所在 LUN 的第 1–13 项 | 原厂范围 | 全部分区项的原始字节相同 |
| 第 14 项 `userdata` | 4,234,843–123,812,858 | 4,234,843–107,035,391 |
| 第 15 项 `linux_root` | 空表项 | 107,035,392–123,812,607，64 GiB，1 MiB 对齐 |
| 尾部可用范围 | 属于 `userdata` | 剩余 251 个未分配扇区 |

先模拟写完备 GPT 即中断，检测到主表仍是原布局、备表是试验布局；用原捕获恢复后，两个区域逐字节相同。正常改表只改变该 LUN 的 LBA 1、2、123812859、123812863，分别属于主备表头和分区项。另在原 `userdata` 范围写入模拟数据以观察覆盖效果。将已验证的 Ubuntu 根快照副本扩为 64 GiB，通过 ext4 检查后写入第 15 分区，写入的分配区间均逐块读回核对。日志在 `build/cos15-stock-layout-drill-20261205/`。

首次验收时 SSH 已登录，测试标记的权限阻止普通用户读取。修正标记后重新从原始捕获建盘并复跑，SSH 确认根为第 15 分区 `/dev/vdf15`、容量 64 GiB。恢复后六个 LUN 的 12 段 GPT 均与原档逐字节相同，保护区域的内容摘要相同。覆盖过的模拟 Android 数据没有随 GPT 恢复。保留写入的 ext4 再启动模拟器，内核正确拒绝原厂布局。独立地，通过真机 ADB 核对同一 PHB110、项目号 22811、COS15 `PHB110_15.0.0.831(CN01)`、已解锁、原 A 槽及 `sys.boot_completed=1`。原厂 Android 报告 `userdata` 为 `/dev/block/sda14`，LUN 0 位于 `1d84000.ufshc`。本轮机主确认跳过空白测试机的个人数据备份。

### 原厂布局上的只读启动候选

将已实测的 7.3.5 同套模块、Salami DTB、COS15 ADSP 和新 initramfs 封装为 Android boot v4 镜像。构建入口是 `scripts/build-ufs-trial.sh`。原厂布局进入 RAM 报告模式。只有与本机演练布局相符的六个 LUN、十二段 GPT、目标分区边界和根标记全部通过，才会以 `ro,noload` 挂载 Ubuntu 下层，并在 512 MiB 的 tmpfs 中保存本次启动的写入。

此次候选编号为 `phb110-cos15-ufs-ro-20261205T020328Z`。用于 Fastboot 的 `boot-ufs-trial.img` 长 201,326,592 字节，SHA-256 为 `ca0ecb89c9618398394a1045ff64aaf42fedefd8288e75a64004973702d3d7dc`。基线内核包提供匹配的模块，试验专用 initramfs 已链接进新启动镜像。Windows 现场副本在 `build/cos15-recovery-and-ufs-20261205/field-ready/`；含 SSH 主机私钥及本机账户的根镜像仅存于构建机的私有目录 `/opt/salami-build/ufs-ro-trial-20261205b/artifacts/`。根镜像压缩包 SHA-256 为 `b611c312ac94847b0645b4f5ec06d1b12b7d1a50c229ab38b2f82c981ba68478`。

| 环境 | 已取得的证据 |
| --- | --- |
| 原厂 Android | ADB 中运行同一段控制器与 SCSI LUN 判断，六个 LUN 分别对应本次的 `sda` 至 `sdf`。原 A 槽开机完成。`/data` 经设备映射挂载为 F2FS，报告 478,310,016 KiB。按演练缩短的 `userdata` 容量为 411,202,196 KiB。 |
| QEMU，原厂和损坏布局 | 原厂六盘进入 RAM 报告模式。混合新旧主备表、目标无 ext4、ext4 缺专用标记三种情况均拒绝切根。 |
| QEMU，有效布局 | 验证封装在 Android 镜像中的实际内核及其附加 DTB；用同一内核和候选系统连续冷启动两次，均能登录。下层第 15 分区只读，普通用户能写入内存上层，重启后标记消失。两次运行前后六个可写虚拟盘的内容摘要相同。 |
| QEMU，首次远程登录 | 两次冷启动都在串口用户登录前，以配套客户端公钥和固定的服务端 Ed25519 指纹通过 SSH 登录。受测根镜像自带调试地址 `192.168.77.2`，每次新启动时上次 SSH 会话写入的标记均不存在。此处由 VirtIO 网卡承载调试网络。 |

真机使用 USB 数据线时，完整 Ubuntu 会尝试建立 NCM 网卡；其专用网络配置会给电脑分配 `192.168.77.10`。现场副本中的 `usb-known-hosts` 用于首次连接时核对指纹。原厂布局的 RAM 模式仅提供 HTTP 报告；使用 SSH 的现场验收安排在内置 Ubuntu 切根后。此候选的有线 SSH、内屏、触控和 Wi-Fi 自动重连均待真机验收。已验证的外置根仍可作为现场对照。电脑回归日志为 `build/cos15-recovery-and-ufs-20261205/field-trial-qa-b.txt`。

复测带早期 UFS PHY 的修订版时保持 PC 数据线直连，在另一个 PowerShell 窗口先启动采集。一次运行用新的输出目录。

```powershell
$ready = 'build/cos15-recovery-and-ufs-20261205/field-ready-ufs-phy'
pwsh -File scripts/capture-probe-logs.ps1 -BuildIdFile "$ready/build-id.txt" -OutputDirectory build/field-ufs-stock-survey-01
```

从 Bootloader 临时启动已校验的候选后，在 `latest/report.txt` 查看 LUN 0 至 5 的磁盘只读与主备匹配记录，最后一行应包含 `STOCK verified six LUNs`。180 秒计时从 initramfs 执行时开始，报告保存在 RAM。若内核在计时开始前卡住，现场按住电源和音量上键约 10 秒强制关机，再从原 A 槽开机。最终用 ADB 确认 `ro.boot.slot_suffix=_a`、`sys.boot_completed=1`。原厂布局上的首次验收项目是六盘只读报告和回到 Android；进入内置 Ubuntu 的验收另需准备专用根分区。

同日从 USB 实测当前原厂 Bootloader，平台为 `kalama`，已解锁，当前为 A 槽。Fastboot 单次下载上限为 768 MiB，候选镜像为 192 MiB。A 槽报告 `successful=yes`、`unbootable=no`。B 槽同时报告 `successful=yes` 和 `unbootable=yes`，恢复计划使用 A 槽。本次只读取 Bootloader 变量并普通重启，核对新 Android 启动 ID、831 底包、原 A 槽与开机完成标记。记录在 `build/field-ufs-stock-survey-01-preflight/`。

### 12 月 5 日真机只读 UFS 试启动

第一轮使用 `phb110-cos15-ufs-ro-20261205T020328Z`。Bootloader 成功传输并启动 192 MiB 镜像。北京时间 12:27，经 USB NCM 读到相同构建编号和 `UFS-TRIAL REJECT incomplete LUN inventory`。候选停留在 RAM，未切根。12:30 由 ADB 证实原 A 槽 COS15 已完成一次新的开机，未使用按键或 Fastboot 回退命令。记录在 `build/field-ufs-stock-survey-20261205T042651Z/`。

检查同一 7.3.5 内核的配置与实际打包清单，发现 SM8550 的 UFS 主控已编入内核，所需的 QMP UFS PHY 驱动为模块，原 initramfs 缺少该模块。USB 根进入完整 Ubuntu 后可以从根文件系统加载驱动。修订版在枚举前加载同一构建的 `phy-qcom-qmp-ufs.ko`，并在 RAM 报告中另附 UFS 控制器日志与磁盘只读状态。

第二轮构建编号为 `phb110-cos15-ufs-ro-20261205T043009Z`，启动镜像 SHA-256 为 `48f0667db0ee0a006b70f733f959d3ab41b8912984025fb6184a935073abf840`，现场副本在 `build/cos15-recovery-and-ufs-20261205/field-ready-ufs-phy/`。从实际 boot 镜像解出内嵌的 initramfs，确认模块与基线构建逐字节一致，原厂与试验布局允许的 GPT 哈希与第一版相同。QEMU 验证了原厂布局识别，以及主备 GPT 冲突、缺 ext4、缺根标记三项拒绝条件。

北京时间 12:33，通过 USB NCM 从真机读到第二轮构建编号。六个 LUN 均位于 `1d84000.ufshc` 控制器，sysfs 全部报告 `ro=1`。六条 `primary+backup matched disk-ro=1` 及结尾 `STOCK verified six LUNs` 确认十二段 GPT 与原厂归档匹配。手机运行的是 RAM 诊断环境，内置 Ubuntu 图形会话和 Wi-Fi 仍待专用根分区阶段验收。完整证据位于 `build/field-ufs-stock-survey-20261205T043318Z/` 的 `capture/latest/`。

12:36:58，ADB 在同一台 PHB110 上读到新的 Android 启动 ID、`PHB110_15.0.0.831(CN01)`、`ro.boot.slot_suffix=_a` 和 `sys.boot_completed=1`。本轮由候选自行超时重启，电脑未发送 Fastboot 回退命令。启动前后的 Android 状态和启动 ID 核对结果在该次目录的 `android-before.txt`、`android-return.txt` 和 `fresh-boot.txt` 中。

修订版配套根镜像在构建机私有目录 `/opt/salami-build/ufs-ro-trial-20261205c/artifacts/`，其 `root-ufs-trial.ext4.zst` 的 SHA-256 为 `760611fa267f52d4a04770fa2a35b7eed4581ea4198b5b1a6129a760d0380eaf`。使用此根镜像的 QEMU 回归已完成两次冷启动，两次均在控制台登录前建立了校验主机密钥的 SSH 连接。第二次开机时上次写入的内存标记已消失，六块虚拟盘的内容摘要与试验前一致。日志在 `build/cos15-recovery-and-ufs-20261205/field-trial-qa-c.txt`。

### 12 月 5 日单系统 userdata 安装

机主选择在原厂 GPT 布局上把整个 `userdata` 用于 Ubuntu，并授权在实机从内置根启动成功后写入 `boot_a`。依据这台 PHB110 的 GPT，`userdata` 是 LUN 0 第 14 分区，4 KiB LBA 4,234,843–123,812,858，共 489,791,553,536 字节。`boot_a` 是 LUN 4 第 13 分区，LBA 108,934–158,085，共 201,326,592 字节。原厂 `boot_a` 备份的 SHA-256 已再次核对，为 `fc6025d2332c0942234e26a634e5a8b0ebc31b5e653dc96b2ffe8c359b5267ee`。

单系统构建入口为 `scripts/build-userdata.sh`。RAM 安装器和常驻系统使用同一构建编号 `phb110-ubuntu-userdata-20261205T050700Z`。两者均沿用已验证的 7.3.5 内核、DTB 和早期 UFS PHY。安装器只接收与此构建哈希匹配的根镜像；常驻镜像检查原厂 GPT、`userdata` 的边界和根标记，再以可写 ext4 切根。上机前在原厂 A 槽复核机型、底包和解锁状态。真机第一次加载 RAM 安装器后，以短载荷测试，收到 `REJECT upload digest`，系统随即按请求返回原 Fastboot。该次没有分区写入。记录在 `build/userdata-install-20261205/safe-restart.txt`。

本次安装器为 `boot-install.img`，SHA-256 为 `1c95ede8ff50bf3c84b2378a581c4d4e602a9ec5ac4aa4707d53daa8fbe5dcea`。在隔离的 ARM64 环境中，以安装器携带的程序和动态库解压全部 6,440,353,792 字节，所得 SHA-256 为 `b3eb6a6344a5bbcef893471c0bae00548fdb51d38d5f122fda5df94e20643d45`。常驻候选 `boot-userdata.img` 的 SHA-256 为 `ef83d9c2b0006dd47daf40f9f62de4f68dc8ce4f1200f9cc0590be4c54dc1d50`。在真机 Fastboot 临时装载修订后的安装器，六个 LUN 的主备 GPT 均与原厂摘要相符。安装器通过 USB NCM 报告已就绪。

QEMU 回归使用这台机的六个原厂 GPT 副本。完整镜像经安装器写入后，仿真客体和宿主分别读取 6,440,353,792 字节，均与原摘要匹配，目标分区以外的内容一致。同一根镜像两次冷启动均经固定主机密钥的 SSH 登录，第二次读到了第一次写入的标记。完整通过记录在 `build/userdata-install-20261205/qa-c-final.txt`。

真机 RAM 安装器收到完整载荷后写入 `/dev/sda14`，同步、刷新块缓存、恢复只读，再读取 6,440,353,792 字节。手机计算的 SHA-256 与原摘要 `b3eb6a63…e20643d45` 完全相符。回到原 A 槽 Fastboot 后，用 `fastboot boot` 临时加载常驻候选，经固定主机密钥的 USB SSH 登录。实机确认根为 UFS LUN 0 的第 14 分区 `/dev/sda14`，ext4 可写，SSH 与图形登录服务均为 active。此时内核为 `7.3.5-salami-phosh-adsp`，原厂 `boot_a` 仍在。证据见 `build/userdata-install-20261205/readback-ok.txt`、`fastboot-temporary-linux.txt` 和 `temporary-root.txt`。

确认临时启动成功后，先将设备上的原厂 `boot_a` 与备份逐字节摘要对照，再写入同一个常驻候选。写后对完整 201,326,592 字节计算 SHA-256，结果为 `ef83d9c2b0006dd47daf40f9f62de4f68dc8ce4f1200f9cc0590be4c54dc1d50`。同期读取的 `boot_b` 和 LUN 4 分区表前后摘要相同。普通重启后，USB SSH 返回新的启动 ID，临时启动阶段写入的用户文件仍在，根为可写 `/dev/sda14`，六个 LUN 的主备 GPT 再次与原档匹配。证据见 `build/userdata-install-20261205/boot-a-readback.txt` 和 `permanent-root.txt`。

在正常启动的 Ubuntu 中在线扩展 ext4，共 119,578,016 个 4096 字节块，正好覆盖 489,791,553,536 字节的原厂分区。清理刷写时暂存的两份镜像后，`df` 报告文件系统可计空间 481,983,242,240 字节，普通用户可用 460,365,647,872 字节。内屏连接器为 connected、enabled，枚举 1440×3216 模式，图形登录服务已启动，触控设备为 Synaptics S3908。Wi-Fi 扫描返回 22 条记录，覆盖 2.4 GHz 和较高信道；本次安装首次开机时没有保存的无线连接。证据见 `build/userdata-install-20261205/capacity-after-staging.txt`、`permanent-devices.txt` 和 `permanent-wifi-scan.txt`。

手机自动熄屏后，有线 SSH 仍能登录。通过图形会话将显示电源模式从 3 切到 0，实机 DRM 报告内屏已启用，当前模式为 1440×3216、120 Hz，背光恢复，Phoc 和 Phrog 正在运行。内刷后的这轮触屏监听没有记录到手指接触；机主对画面和触控的现场确认发生在此前外置系统中。证据见 `build/userdata-install-20261205/permanent-display.txt` 和 `permanent-touch.txt`。

#### 这台 PHB110 的回退路径

若内置 Ubuntu 启动失败，可从 Bootloader 临时加载已验证的维护镜像或外置 Ubuntu 镜像进行诊断。现场保存的外置系统和电脑上的原厂启动备份可以独立使用。从 Fastboot 核对机型平台 `kalama`、原 A 槽和解锁状态后，如需恢复出厂系统，使用本机备份目录 `build/device-backups/PHB110-boot-gpt-20261203T013611Z/boot/boot_a.img`，先核对其完整 192 MiB 摘要与本节记录一致，再恢复到 `boot_a`。由于 Ubuntu 占用原 `userdata`，回到 ColorOS 还需从原厂 Recovery 格式化数据，并会清除 Ubuntu。B 槽被原厂 Bootloader 标记为不可启动。安装后的完整 ColorOS 恢复和 EDL 救援均未经本机演练。

### 12 月 5 日内刷系统 GPU、音频、蓝牙和熄屏联网复验

使用本机 `PHB110` 的内置 Ubuntu `phb110-ubuntu-userdata-20261205T050700Z`、内核 `7.3.5-salami-phosh-adsp` 和 `/dev/sda14` 根分区。原厂底包和 A 槽沿用本次内置安装记录。通过固定主机密钥的 USB SSH 更新 Ubuntu 根文件系统中的驱动模块和服务。读取 `super` 中的原厂 `vendor_a` 时使用只读映射，核对已安装的 Adreno 和 Iris 固件与原厂副本的 SHA-256 一致。原厂音频配置仍可读，蓝牙地址来自同机已校验的 ColorOS 备份。

| 项目 | 当前内刷系统实测 |
| --- | --- |
| GPU | 配置图形登录前重试 GPU IOMMU。实机执行该服务后出现 Adreno 独立渲染节点。普通用户以 Freedreno `FD740` 完成 EGL 像素读回，Turnip Vulkan 初始化通过，GPU 运行时挂起后可再次渲染。用实际会话的渲染节点启动脚本启动独立无屏 Phoc，确认 GLES2 选择 `FD740`。 |
| 扬声器、麦克风 | 功放模块来自正常 Phosh 构建 `1+salami20261204T162756Z`。其模块 ABI、别名和可执行代码与此前按现机内核构建的实机模块一致。两颗 TFA9873 绑定，`salamisnd` 注册。分别向两路扬声器发送短测试音，两颗功放进入工作态，两路麦克风均从硬件 PCM 回录并识别出音调序列。测试结束恢复主麦克风设置。 |
| 蓝牙 | 用同机原厂地址初始化 WCN7850。BlueZ 注册并上电，重启前实际发现 7 个附近设备，随后正常停止扫描。 |
| 熄屏联网 | 故障日志记录桌面策略触发 `suspend (deep)`，NetworkManager 随后停用 Wi‑Fi。登录界面和用户会话在交流电、电池模式下的自动挂起均已关闭，熄屏延迟保留 300 秒。NetworkManager 配置及当前无线连接均关闭省电。会话空闲 906 秒后，背光仍报告 `bl_power=4`，通过 Wi‑Fi 新建 SSH 成功，内核挂起计数保持为 1。 |

本机记录在 `build/userdata-hardware-20261205-fix/`，包括 `stock-vendor.txt`、`module-comparison.txt`、`apply.txt`、`gpu-render.txt`、`phoc-headless.txt`、`audio-stereo.txt`、`bluetooth-live.txt` 及 `screen-off-wifi-15min.txt`。

QEMU 使用内刷根镜像及同机六个 LUN 的 GPT 稀疏副本。隔离客体经固定主机密钥 SSH 两次执行同一安装逻辑，配套 ARM64 功放模块可加载。再次冷启动进入图形登录和 SSH，GPU 准备服务按设备条件跳过，功放模块仍可加载。虚拟 `userdata` 之外的数据摘要一致。日志位于 `build/userdata-hardware-20261205-fix/qemu-regression.txt`，蓝牙配置使用虚拟测试地址。

#### 真机正常重启后验收

北京时间 2026-12-05 15:20，经机主确认，通过固定主机密钥的 USB SSH 执行普通重启。复核启动 ID 已变化，设备仍使用 `phb110-ubuntu-userdata-20261205T050700Z`、`7.3.5-salami-phosh-adsp` 和内置 `/dev/sda14`。以下为这一轮开机的实机观测。

| 验收项 | 结果 |
| --- | --- |
| 内屏 Phosh 与 GPU | GPU 准备服务在 `greetd` 前成功运行，Phrog 的 Phoc 已打开 Adreno 渲染节点。机主登录后，内屏 Phosh 的 Phoc 打开 `/dev/dri/renderD128`，`msm` GPU 引擎时间约 397 ms。内屏 DSI 启用，实际扫描输出为 1440×3216、120 Hz。 |
| 扬声器与双麦 | `salamisnd` 和两颗 TFA9873 开机自动就绪。左右声道分别播放短音，两颗功放均进入工作态。延长录制稳定时间后，Mic1 和 Mic2 均从硬件 PCM 回录到测试音序列，结束后恢复主麦克风配置。 |
| 蓝牙 | 原厂地址初始化由开机服务自动完成，BlueZ 控制器已上电。重启后独立扫描发现 12 个附近设备，扫描正常停止。 |
| 熄屏 Wi-Fi | Wi-Fi 开机自动连接，省电和自动挂起设置保持关闭。内屏背光为 `bl_power=4` 时，两次新建固定主机密钥的 Wi-Fi SSH，双次 128 KiB 数据摘要校验通过。恢复熄屏后又新建一次 Wi-Fi SSH，挂起计数为 0。 |

这一轮由机主完成 Phrog 登录。复用了先前通过 Phrog 登录验证的 ARM64 `wtype`，真机 Phoc 接受了临时虚拟键盘的无按键测试。工具支持通过标准输入接收文本，便于后续在 SSH 可用时按原登录流程代输。

日志在 `build/userdata-hardware-20261205-fix/`，包括 `user-approved-reboot.txt`、`post-reboot-services.txt`、`post-reboot-phosh.txt`、`post-reboot-panel-gpu.txt`、`post-reboot-audio-retry.txt`、`post-reboot-bluetooth.txt`、`post-reboot-screen-off-wifi.txt` 及 `login-tool-smoke.txt`。

### 12 月 5 日内刷 Ubuntu 蜂窝数据复验

同一国行 PHB110 继续使用 `PHB110_15.0.0.831(CN01)` 底包和 A 槽。当前系统为 `phb110-ubuntu-userdata-20261205T050700Z`，内核 `7.3.5-salami-phosh-adsp`，根为 `/dev/sda14`。通过固定主机密钥的 USB SSH 操作，在原厂只读 `modem_a` 上将 40 个 `modem`、`modem_dtb`、IPA 文件和 445 个 `modem_pr` 文件逐个与已验签的 COS15 OTA 核对。基带校准的动态分区使用本机实际标签 `oplusdycnvbk`。六份原厂 EFS 和 OEM NV 副本存于 Ubuntu 的 root 私有目录，rmtfs 只使用 `/run` 中的第二份可写副本。

基础基带固件和 IPA 可启动。缺少 `modem_pr` 和 `tqftpserv` 时，基带约 11 秒后触发 `rf_nr5g_instance.c:510` 射频断言。补齐同底包文件并先启动 `tqftpserv` 后，基带持续运行，QRTR 发布 SIM、网络接入和数据服务。实体 SIM 在槽 1，QMI 等到 USIM 应用可用后建立主会话，再让基带进入 online。ModemManager 注册到本地运营商。开机配置使用 [运行脚本](../scripts/salami-cellular-runtime.py) 和 [systemd 覆盖配置](../config/salami-cellular-runtime.conf)。参考方案和实现见 [上游 rmtfs 的 OEM 映射](https://github.com/linux-msm/rmtfs/commit/291e16dbd1f1c2cfc660ea7f77767571185e1a3a) 与 [tqftpserv 文件映射](https://github.com/linux-msm/tqftpserv/blob/master/README.md#file-paths)。

| 验收项 | 真机结果 |
| --- | --- |
| SIM 和 4G LTE | 主 USIM 就绪并附着分组数据。NetworkManager 按运营商数据库配置 APN，QMAP MTU 为 1496。绑定 `qmapmux0.0` 的外网 HTTPS 探测返回 204，蜂窝接口收发计数均增加。测试期间 Wi-Fi 和 USB SSH 保持可用。 |
| 断线重连 | 关闭 WWAN 后确认承载消失，重新开启后 NetworkManager 用约 34 秒自动恢复，再次通过蜂窝 HTTPS 探测。只重启基带和 ModemManager 后，开机脚本用新建 NV 工作副本自动选择 SIM，约 28 秒恢复 LTE 和实际 HTTPS。启动服务已启用。 |
| 5G NR | 自动模式曾报告 NR 注册。限时排除 LTE 的测试读到 NR 射频接口，44 秒内没有取得数据承载。随后恢复原有的 5G 优先自动模式，再次通过 LTE HTTPS。当前 LTE 小区报告 NSA 不可用和 DCNR 限制，5G 数据仍待实测通过。 |

最后复核基带、校准分区均保持只读，Ubuntu 中的 EFS 基线副本在复验前后相同。日志在 `build/userdata-cos15-mobile-20261205/`，包括 `stage-mobile.txt`、`stage-mobile-tftp.txt`、`select-sim.txt`、`mobile-connect.txt`、`mobile-reconnect.txt`、`mobile-nr-test.txt`、`mobile-service-restart-retry.txt` 和 `mobile-final.txt`。

#### 5G 注册与数据承载排查

同一 PHB110、COS15 底包、内刷 Ubuntu 构建和电信 SIM。维持原有的 LTE、USB SSH 和自动选网。ModemManager 与基带 DSD 均报告当前数据承载为 LTE。射频信息为 LTE B8，NR 信号指标为空。NAS 同时报告 `5G NSA Available: no`、`DCNR Restriction: yes`、`5G SA Status: none`。`DCNR Restriction` 指向当前 LTE 附着下的 NR 双连接限制，单凭该标志无法区分订阅限制和运营商网络配置。[ETSI TS 24.301](https://www.etsi.org/deliver/etsi_ts/124300_124399/124301/15.05.00_60/ts_124301v150500p.pdf#page=110)

- 基带活跃软件配置为 `OPLUS_hVoLTE_OPNMKT_CT`，与服务网络中国电信 `46011` 一致。当前 QMI `Disabled modes: none`，允许 LTE/NR 并优先 5G，SA/NSA 偏好频段均包含 n78。离线检查了已验签的 COS15 Android vendor 启动配置、QCRIL 数据库和本机原厂 persist 备份中的相关目录。曾被请求的 `rf_static_631_00_00.mbn` 在 COS15 modem、vendor 和离线对照的 COS16 modem 镜像均未找到。
- 对照参考项目的 [基带恢复逻辑](../references/oneplus11-mainline-linux/rootfs/salami-device/usr/lib/salami/salami-ctl)。该逻辑在服务卡住时切换基带电源状态并重连，已有 IP 的连接视为健康。前轮 WWAN 开关和基带单独重启均已恢复 LTE。当前保留可用承载和 5G 优先的自动模式。
- 65 秒 NR 增量扫描未返回可供判定的 NR 网络结果。另做 60 秒被动观测，未读到同时满足已注册、DSD 承载为 NR、活跃 NR 频段的连接。两轮前后通过绑定蜂窝 `qmapmux0.0` 的 HTTPS 确认 LTE 正常。当前缺同卡同地点的独立 5G 数据对照。复测可用 [verify-cellular.py](../scripts/verify-cellular.py) 在传输前后读取制式并核对蜂窝接口收发计数。

日志位于 `build/userdata-cos15-mobile-20261205/`，包括 `nr-diagnostics.txt`、`nr-carrier-profile.txt`、`nr-cos15-stock-rf-search.txt`、`nr-oem-tftp-comparison.txt`、`nr-stock-android-config.txt`、`nr-incremental-scan.txt` 和 `nr-confirm-traffic.txt`。

## 12 月 5 日仓库整理回归

以已保存的 COS15 ADSP Phosh 构建 `1+salami20261204T162756Z` 重跑 [verify-phosh.sh](../scripts/verify-phosh.sh)。ARM64 用户空间和内核包匹配，ADSP 文件摘要通过。QEMU 拒绝同名非 USB 根及缺少镜像标记的 USB 分区，接纳符合条件的 USB 根并到达登录提示。无标记 USB 盘在被拒绝后摘要不变，与有效根并存的非 USB 盘在提交启动测试前后摘要不变。日志位于 `build/repository-validation-20261205-khFKTH/`。

重新通过 Shell、Python、PowerShell 和 ARM64 C 语法检查，以及初始和增量加密归档的 SHA-256 校验。蜂窝复测脚本使用模拟样本验证 LTE、SA、NSA、非首选 DSD 条目、活跃频段缺失、传输期间承载切换和退出状态。该轮为仓库回归，真机蜂窝证据仍以此前 LTE 和 NR 排查为准。

## 12 月 5 日通话与短信排查

真机为 PHB110，沿用 `PHB110_15.0.0.831(CN01)`、已解锁 A 槽基线及电信主卡。在运行中的 `phb110-ubuntu-userdata-20261205T050700Z`（内核 `7.3.5-salami-phosh-adsp`、内置 ext4 根）经固定主机密钥的 USB SSH 执行。前序实机曾尝试呼出电信客服号，基带在接通前返回 QMI 错误 `48 InvalidArgument`。本轮核实在用的 Android `super`、`modem_a` 与 NV 校准分区均为只读，并离线校验已验签的 COS15 Vendor 镜像。原厂备份的 ODM VINTF 含 `IRadioVoice`、`IRadioMessaging` 和 Qualcomm IMS Radio 接口，Vendor 镜像含 QCRIL 与 IMS Data Channel 清单。原厂混音配置提供听筒、免提和麦克风通话路由。

| 验证项 | 实际观测 |
| --- | --- |
| Phosh 应用 | 已安装 Ubuntu 签名源的 GNOME Calls `49.1.1-1ubuntu1`、Chatty `0.8.9-2`、callaudiod `0.1.99-1`、81voltd `1.1.0-1` 及依赖。既有软件包无需升级或移除。 |
| 呼叫及短信对象 | ModemManager 提供 Voice、Messaging 接口。通过 D-Bus 创建呼叫对象和中文短信草稿并回读，再删除测试对象。运营商接通与对端送达待验收。 |
| IMS | `PrivateNetwork=yes` 的临时进程创建 QRTR socket 返回 `EAFNOSUPPORT`。覆盖为 `no` 后，81voltd 成功发布 QRTR 服务 770。重新附着后 LTE 恢复，基带仍未建立 IMS 承载或报告网络语音和短信可用。配置开关以续测时按更正后的字段解析读出的结果为准。 |
| 基带重新初始化 | 在 RAM NV 副本上测试 IMS 启用请求，基带确认请求，IMSA 仍未注册。保持 QRTR 服务 770 可见并单独重启 MPSS，从只读基线重建 NV 工作副本。约 29 秒恢复 `ctnet`，80 秒观测窗口内未见 IMS 承载或 81voltd 连接请求。实测服务在收尾时停止，校准分区只读且本机 NV 基线摘要一致。 |
| 独立 IMS 承载 | NAS 报告 `IMS voice support: yes`。手动申请独立的 IPv6 IMS 承载返回 `prefix-unavailable`，双栈超时。使用基带里的 `IMS` WDS 配置时返回 `pdn-ipv4-call-disallowed`，包含指定 IPv6 的对照。试验承载逐一删除，`ctnet` 保持连接，绑定蜂窝接口的 HTTPS 返回 204 且收发计数增加。 |
| 语音音频 | 实机 ALSA 只有普通的 `MultiMedia1/2/3`。本地 Salami 通话 UCM 所需的 `MultiMedia5/6`、板级语音图及双向语音待验证。 |

本轮日志在 `build/telephony-20261205/`，包括 `preflight.txt`、`cos15-vendor.txt`、`qrtr-namespace.txt`、`local-mm-objects.txt`、`ims-radio-reattach.txt`、`ims-mpss-test.txt`、`temporary-ims-bearer.txt`、`temporary-ims-ipv4v6.txt`、`temporary-ims-carrier-ipv6.txt`、`verify-installed.txt` 和 `lte-egress-final.txt`。诊断入口见 [COS15 通话与短信](cellular.md#通话与短信)。

### Phosh 构建与 QEMU 回归

通过常规 `scripts/build.sh phosh` 入口生成外置候选 `phosh-adsp-f0dde104-20261205T085747Z`。启动镜像、配套内核包、rootfs、源码记录和软件包清单均通过 SHA-256 复核。构建产物保存在 WSL，目录见 `build/telephony-20261205/wsl-build-dir.txt`，构建清单副本在同级 `artifact-metadata/`。

`scripts/verify-phosh.sh` 通过 ARM64 软件包、IMS 查询入口、服务链接和 COS15 ADSP 校验。QEMU 拒绝了同名非 USB 分区和缺少标记的 USB 分区，从符合条件的 USB 分区切换根并到达 `salami-phosh login:`。拒绝后的 USB 测试盘和与有效根并存的非 USB 测试盘均通过摘要复验。串口日志在 `build/telephony-20261205/qemu/`。真机证据来自上表记录的内置 Ubuntu 构建。

## 12 月 5 日 IMS 和通话音频续测

继续使用 PHB110、COS15 `PHB110_15.0.0.831(CN01)` 基线及内置 `phb110-ubuntu-userdata-20261205T050700Z`，经 USB SSH 操作。主卡在中国电信 LTE 注册，普通数据承载为 `ctnet`。NetworkManager 的 IPv6 方法为 `auto`，内核 IPv6 开启，该承载本轮只有 IPv4。IMS 呼叫偏好为蜂窝优先，IMS APN 为 `ims`，VoLTE 和短信策略位均已开启。IMSA 报告 `unregistered`，错误码为 `0`，语音服务状态未报告。QMI 返回可解析的 ESN、MEID，IMEI 不可用。现有结果还无法确定 IMEI 字段与 IMS 未注册之间的因果关系。`check-ims --settings --policy` 的开发版已在真机回读策略和状态。[IMS 核查日志](../build/voice-20261205/ims-verified-policy.txt)

更正 IMSS Get Services Enabled 的响应字段解析后，真机 IMS 总开关、VoLTE 和短信开关均报告 `enabled`，此前的“注册开关未报告值”来自读取了错误字段。IMSA 仍报告 `unregistered`，语音和短信可用状态均未报告。[更正后真机读取](../build/voice-20261205/ims-corrected-settings.txt) · [IMSS 响应字段](https://github.com/voorz/wwan-go/blob/v0.2.9/qcom/ims_settings.go)

ModemManager 提供 4G 优先，未列出仅 LTE。用 4G 优先模式做重新驻网对照，确认 81voltd 事先公布 QRTR 服务 770。`ctnet` 重新连接，IMS 仍未注册，日志未见 IMS 连接请求。已恢复原先的 5G 优先模式和 LTE 数据承载。[4G 优先对照](../build/voice-20261205/ims-lte-preferred.txt)

同一实机的 QMI PDC 确认 `OPLUS_hVoLTE_OPNMKT_CT` 已激活，与本地一加 10 Pro 电信 VoLTE 参考所用运营商配置同名。NAS 报告 `voice-centric`、`ps-preferred`，IPA 的嵌入式端点 1 使用 `raw-ip` 和双向 `qmapv5`。另建独立 `ctnet` IPv6 对照承载，基带返回 `pdn-ipv6-call-disallowed`，原 `qmapmux0.0` 承载保持连接，试验承载已删除。此前独立 IMS IPv6 承载的报错为 `prefix-unavailable`，接续应查 IMS 承载的前缀分配及基带触发 DCM 的条件。[运营商配置与 IPA](../build/voice-20261205/ims-carrier-config.txt) · [NAS 语音偏好](../build/voice-20261205/ims-nas-voice-preference.txt) · [IPv6 对照](../build/voice-20261205/ctnet-ipv6-control.txt)

用临时 `rmnet` mux 2 直接绑定 IPA 端点 1，经同一 QRTR 客户端指定 IPv6 和嵌入式呼叫类型。指定 3GPP IMS 配置 2 和直接指定 `ims` APN 均返回 WDS `CallFailed`，详细原因 `(9, 1)` 为 `IPv6 prefix-unavailable`。读到配置 2 允许双栈，通过 PCO 请求 P-CSCF，DHCP 请求关闭且 `IMCN` 开启。打开临时接口的 IPv6 路由发现后，在一次 12.8 秒的申请窗口发出 3 个 Router Solicitation，收到 0 个 Router Advertisement。两轮均删除临时接口并保留原数据承载。现有观测还无法判定前缀缺失源于基带处理还是运营商侧。[直接 WDS 试验](../build/voice-20261205/wds-ims-direct.txt) · [路由发现试验](../build/voice-20261205/wds-ims-ra.txt) · [libqmi 详细原因定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/libqmi-glib/qmi-enums-wds.h)

DSD 查询默认和 IMS APN 类型均返回 `InformationUnavailable`。在原厂分区只读、基带使用 RAM NV 副本且 81voltd 已发布服务 770 时，临时用 libqmi 的 `Set APN Type` 请求指定 IMS 类型，基带返回 `NotSupported`，日志未见 DCM 连接请求。收尾已核实 DSD 角色与试验前一致、原厂设备节点仍只读、NV 基线摘要一致。绑定原蜂窝承载的 HTTPS 返回 204 且收发计数增长。[DSD 实机试验](../build/voice-20261205/ims-dsd-trial.txt) · [真机 LTE 复验](../build/voice-20261205/lte-after-dsd-trial.txt)

只读分析已验签 COS15 Vendor 的 `libqcrilDataModule.so` 和 `libqmiservices.so`。原厂 QCRIL 的 `sendApnInfoQmi` 调用 DSD 消息 `0x32`，libqmi 的 `Set APN Type` 使用 `0x51`。原厂消息表确认 `0x32` 的必需 TLV 包含 APN 类型和长度编码的 APN 字符串，实机从 libqmi 查询报文核对 IMS 类型为 `1`。[原厂函数](../build/voice-20261205/stock-dsd-apn-disassembly.txt) · [原厂消息表](../build/voice-20261205/stock-dsd-idl.txt) · [libqmi DSD 消息](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-dsd.json)

用原厂 `0x32` 在真机的 RAM 工作配置中写入 IMS APN 类型。DSD 接受请求并回读 `ims`，LTE 重新附着后仍能回读。两段观测均显示 IMS 未注册，81voltd 未收到 DCM 连接请求。按已验证流程单独重启 MPSS，重新生成 RAM NV，原 DSD 角色和 LTE 承载恢复，原厂分区只读状态及 NV 基线摘要复核通过。[原厂 DSD 消息实测](../build/voice-20261205/ims-dsd-stock-trial.txt)

再做一次启动顺序对照。LTE 已可用时先写入并回读 IMS APN 映射，随后才发布 DCM 服务 770。45 秒观测内 IMS 仍未注册，日志未见 DCM 连接请求。已再次恢复原 DSD 角色和 NV 工作配置，绑定 `qmapmux0.0` 的 HTTPS 复测返回 204。[启动顺序对照](../build/voice-20261205/ims-dsd-map-first.txt) · [真机 LTE 复验](../build/voice-20261205/lte-after-dsd-map-first.txt)

原厂 QCRIL 分别以 DSD `0x27` 和 WDS `0xAF` 绑定订阅，主卡值为 1。真机新建客户端时分别回读默认绑定值 0 和 255，两项都接受显式主卡绑定并回读 1。显式绑定后，DSD 未报告 IMS APN，WDS 仍能读到原有 IMS 配置。用已绑定主卡的 WDS 客户端在独立 mux 上重试 IPv6，基带仍返回 `(9, 1)`，发出 3 个 Router Solicitation 且未收到 Router Advertisement。用同一客户端完成 DSD 主卡绑定及原厂 `0x32` 写入，映射回读为 `ims`，发布服务 770 后 IMS 仍未注册。已经撤销临时接口并恢复基带工作配置，原厂只读保护与 NV 基线摘要复核通过。[主卡绑定](../build/voice-20261205/ims-bound-subscription.txt) · [主卡 WDS 对照](../build/voice-20261205/wds-ims-primary.txt) · [主卡 DSD 对照](../build/voice-20261205/ims-dsd-primary.txt)

按已验签 COS15 的 IMSA 消息表复核基带内部状态。主卡的 IMS 数据会话未建立，三个注册阻止掩码均为 0，3GPP PDN 限流表为空。IMS WDS 配置仍开启并请求 P-CSCF，当前 LTE 默认附着 APN 为 `ctnet`。原厂 `setIsDataEnabled` 通过 DSD `0x34` 通知基带，真机通过同组的 `0x35` 读到主卡移动数据已启用，与 NetworkManager 的 `WwanEnabled=true` 一致。本轮没有改写数据开关。原厂 imsdaemon 的 DCM 库使用服务 770、版本 1，通过默认实例发布，与 81voltd 一致。[IMSA 原厂消息表](../build/voice-20261205/stock-imsa-idl.txt) · [真机 IMS 数据会话与移动数据状态](../build/voice-20261205/ims-dsd-data-setting.txt) · [原厂 DCM 消息表](../build/voice-20261205/stock-dcm-idl.txt)

在同一台真机从 `/run` 启动带 QRTR 追踪的 81voltd，先回读主卡 IMS APN 映射，再发布 DCM 服务。基带节点 0 在服务发布后发出 `0x0023`、`0x002e`、`0x0034`，双向追踪确认 81voltd 对三条请求均返回 QMI 成功。原厂 `lib-imscommon.so` 分别将它们分派给本地链路地址、应用状态订阅与 RCS 服务掩码处理函数。原厂对这些请求同样返回成功，之后维护对应的应用状态。这次基带上报的 RCS 服务掩码为 0。LTE 重新附着后，追踪窗口仍未见 `0x0020` 承载激活请求，IMSA 继续报告 IMS 会话未建立、语音未注册。停止追踪服务并单独重启 MPSS 后，原 DSD 角色、只读 NV 基线和 LTE 恢复，绑定 `qmapmux0.0` 的 HTTPS 返回 204 且收发计数增长。[真机 DCM 双向追踪](../build/voice-20261205/ims-dcm-trace-tx.txt) · [原厂处理函数](../build/voice-20261205/stock-dcm-link-app-state.txt) · [真机 LTE 复验](../build/voice-20261205/lte-after-dcm-trace.txt)

直接读取基带 DMS `Get IDs` 的原始响应。请求成功，响应有 ESN、MEID 和软件版本字段，IMEI 字段 `0x11` 缺失。诊断只记录字段编号和长度，未保存设备标识。已从手机证书验签的同版 831 OTA 重建 ODM 并核对分区摘要，确认含有原厂 `subsys_daemon` 和 `libqti-radio-service.so`，可用于检查设备识别初始化流程。IMEI 缺失与 IMS 注册失败的因果关系待实机验证。[DMS 真机字段检查](../build/voice-20261205/dms-identity-shape.txt) · [libqmi DMS 消息定义](https://github.com/linux-mobile-broadband/libqmi/blob/main/data/qmi-service-dms.json) · [ODM 校验](../build/voice-20261205/stock-odm-extraction.txt)

原厂 ODM 启动 `qti-modem-daemon`。其 `ModemConfig` 用原厂公钥校验板卡数据，读取成功后设置 Android 的 `vendor.gsm.serial` 属性。另一路原厂 RIL 通过 DMS `0x7d` 订阅身份通知，含加密 IMEI 处理函数。Ubuntu 真机通过临时 QRTR 客户端复现订阅，收到成功应答和 `0x7e` 通知。可选明文字段有 15 位十进制数字，Luhn 校验未通过。普通查询缺少 IMEI 字段只能确认该接口未返回此项，无法据此判断基带是否缺少原厂身份数据。试验只记录元数据。[原厂 ODM 初始化](../build/voice-20261205/stock-odm-modem-config-route.txt) · [原厂 DMS 消息表](../build/voice-20261205/stock-dms-imei-idl.txt) · [真机 DMS 通知](../build/voice-20261205/dms-identity-indication-shape.txt)

在独立 QMAP 接口上补做单栈 IMS IPv4 对照。两个 WDS 客户端均明确绑定主卡，并回读绑定成功。使用存储配置 2 时基带立即返回内部原因 `(2, 208)`（该 PDN 不允许 IPv4）。使用显式 `ims` APN 时约 12 秒后返回 3GPP 原因 `(6, 38)`（网络失败）。结合此前 IPv6 的 `(9, 1)`，在该设备、卡和当前服务网络组合下，两种地址族均未建立测试承载。结果尚不能区分运营商侧服务状态与 Ubuntu 的请求链路。临时接口已删除。收尾检查确认 IMS 未注册，绑定原 `ctnet` 承载的 HTTPS 返回 204，收发计数均增长。[真机 IMS IPv4 对照](../build/voice-20261205/wds-ims-primary-ipv4.txt) · [QMI 内部原因](https://www.freedesktop.org/software/libqmi/libqmi-glib/latest/enum.WdsVerboseCallEndReasonInternal.html) · [QMI 3GPP 原因](https://www.freedesktop.org/software/libqmi/libqmi-glib/latest/enum.WdsVerboseCallEndReason3gpp.html) · [真机收尾复验](../build/voice-20261205/lte-after-ims-ipv4.txt)

在 IPA 父接口和独立测试接口同时记录包类型计数。原 `ctnet` 的 mux 1 可在父接口看到 IPv4 收发，绑定该接口的 HTTPS 返回 204。随后在父接口观察到 mux 2 的 3 个 IPv6 Router Solicitation，未观察到该 mux 的下行 QMAP 帧。两处采样的 socket 丢包计数均为 0。基带再次返回 `(9, 1)`，测试接口已删除。这个窗口内，Router Advertisement 未到达 Linux rmnet 解复用之前的采样点。在同机按原厂 DSD 消息表读取 `0x24` 的分 APN 网络，默认客户端和绑定主卡的客户端均报告 `ims` 对应 LTE。该字段反映可用接入系统，IMS 数据会话依旧未建立。[IPA 父接口实机采样](../build/voice-20261205/wds-ims-qmap-trace-retry.txt) · [内核 QMAP 帧解析](https://github.com/torvalds/linux/blob/master/drivers/net/ethernet/qualcomm/rmnet/rmnet_map_data.c) · [真机 DSD 分 APN 对照](../build/voice-20261205/dsd-per-apn-systems.txt)

在同一 WDS 客户端等待 `ims` IPv6 激活结果时多次读取分组会话状态和地址设置。各次读取均为 `disconnected` 和 QMI 错误 `15 OutOfCall`，最终激活仍返回 `(9, 1)`。本轮未观测到临时 IMS 地址或 P-CSCF 分配。普通 LTE 的对照中，基带拒绝同时创建第二个 `ctnet` IPv4 会话，理由为 `call-already-present`。[IMS 请求期间的基带状态](../build/voice-20261205/wds-ims-pending-v6.txt) · [并行普通 LTE 对照](../build/voice-20261205/ctnet-second-mux.txt)

短时断开原 `ctnet` 并保留一个 mux 1 占位接口，测试 NetworkManager 是否将普通 LTE 移到 mux 2。ModemManager 继续申请 mux 1，内核返回 `EBUSY`，因此本轮没有验证 mux 2 的普通 LTE 下行。删除占位接口后首次重连返回失败，随后重新进入 `home`，`ctnet` 回到 mux 1。已通过 USB 复核原接口 HTTPS 返回 204、收发计数增加、备用计时器停止、占位接口和恢复脚本均已清理。IMS 仍未注册。[普通 LTE 迁移试验](../build/voice-20261205/ctnet-mux-switch.txt) · [真机恢复与收尾](../build/voice-20261205/ctnet-mux-verify-final.txt)

随后在同一台 PHB110、同一套 Ubuntu 和电信主卡上完成了 mux 2 普通数据的真机对照。经 USB SSH 启动恢复计时器，短时断开普通 LTE，再将独立 WDS 客户端显式绑定主订阅及 IPA mux 2。`ctnet` IPv4 申请成功，临时接口收到 IPv4 设置。限定目标主机路由和绑定该接口的 HTTPS 返回 204，接口收发计数均增长。随后关闭临时承载，原 NetworkManager 配置回到 mux 1，两次 HTTPS 复验通过，USB SSH、rmtfs 进程及 NV 基线保持一致。IMS 仍未注册，IMS PDP 未建立。这项对照确立了 mux 2 的普通 LTE IPv4 收发能力，IMS 地址分配及 IPv6 仍需独立验证。[真机 mux 2 对照](../build/voice-20261205/ctnet-raw-mux-live.txt) · [WDS 地址字段](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-wds.json)

只读交叉核对原厂 DSI 的 APN 类型写入和 WDS `Start Network` 消息表。请求 TLV `0x38` 为 APN 类型枚举，`0x3e` 为 64 位 APN 类型掩码，IMS 位值为 `2`。原厂 IMS 的 DSI 包装还设置 `app_type=1`，目前在 Android Netmgr 路由请求结构中找到该值。真机随后保留普通 LTE，经主订阅和 IPA mux 2 分别请求 `ims` IPv6，第二次额外填写该掩码。两次各约 12.4 秒后都返回 QMI `CallFailed`，详细原因为 `(9, 1)`，即 IPv6 前缀不可用。每次均有 3 个 Router Solicitation 发出，未收到 Router Advertisement。临时接口已清理，另行复核原 LTE 的 HTTPS 返回 204，原厂 NV 基线一致。上述对照尚无法定位 IMS 前缀缺失的环节。[原厂 DSI 参数](../build/voice-20261205/stock-dsi-apn-strings.txt) · [原厂 WDS 消息表](../build/voice-20261205/stock-wds-start-idl.txt) · [IMS 掩码定义](https://www.freedesktop.org/software/libqmi/libqmi-glib/1.38.0/flags.WdsApnTypeMask.html) · [真机掩码对照](../build/voice-20261205/wds-ims-apn-mask-live.txt)

本地 Salami 参考项目的拓扑提供 `MultiMedia5 Playback` 和 `MultiMedia6 Capture`，以及 `SECONDARY_MI2S_RX` 和 `TX_CODEC_DMA_TX_3` 路由。两个 VCPM 发送校准文件均与 Salami 驱动里的大小及 SHA-256 匹配。现用基线的原生语音实现选择 Aston，Salami 当前只枚举普通播放和录音。用现用 7.3.5 配置在隔离目录编译 Salami 候选，QEMU 通过原内核加载了 `snd-q6apm`、`q6apm-dai`、`q6apm-lpass-dais` 和 `q6usb` 四个模块。实机 DSP 通话图、真拨号接通和双向听音待验证。[Salami 驱动基线](https://github.com/degdag/sm8550-mainline/commit/b212094b5676fc959d087a964b5a6807c01af6ff) · [QEMU 模块加载日志](../build/voice-20261205/module-qemu.log)

同一内核在隔离的 QEMU USB 根上通过三次启动的音频回滚测试。第一次安装候选并启用定时器，第二次核对候选模块索引和定时器状态，定时器自动恢复原文件并重启，第三次验证固件摘要、权限和模块路径恢复。QEMU 用覆盖配置把等待从 8 分钟缩短为 60 秒，并跳过仅适用于真机的型号、分区及通话检查。候选待现场确认后上机。收尾时真机绑定蜂窝接口的 HTTPS 返回 204，收发计数增加。[QEMU 启动验证](../build/voice-20261205/rollback-qemu-1.log) · [回滚触发](../build/voice-20261205/rollback-qemu-2.log) · [恢复验证](../build/voice-20261205/rollback-qemu-3.log) · [真机 LTE 复验](../build/voice-20261205/lte-after-ipv6-control.txt)

真机现用构建没有 `amixer`。用 Ubuntu Resolute 签名索引核对 `alsa-utils` ARM64 安装包，在 RAM 解包后验证能在声卡 `salamisnd` 保存混音器状态并读到全部 12 个既有麦克风路由控制项。音频探针现从同一卡的 `MultiMedia5 Playback` 和 `MultiMedia6 Capture` 自动定位设备，离线检查通过。已把 `alsa-utils` 加入后续 Phosh 构建清单，并留存校验过的工具包供内置构建试机时临时使用。通话音频候选和 ALSA 工具包未永久安装到真机，语音 PCM 及通话仍待实机验收。[ALSA 工具与实机控制项](../build/voice-20261205/audio-probe-tools.txt)

试验音频探针可跟随 ModemManager 的通话状态，检测到唯一已接通通话后准备播放和录音 PCM。通话退出活动状态时关闭 PCM 并恢复混音器。离线模拟通过了等待接通、呼叫对象删除、打开第二路失败时恢复、以及空闲超时的对照。试机入口在已有候选成功启动后将校验过的 ALSA 工具解包到 RAM，通过同一探针运行，实机仍需现场验证。[ModemManager 通话属性](https://www.freedesktop.org/software/ModemManager/api/latest/gdbus-org.freedesktop.ModemManager1.Modem.Voice.html)

真机当前 `snd_q6apm` 被 `q6prm`、`q6apm_dai` 和 `q6apm_lpass_dais` 引用，`salamisnd` 仍由 `snd-sc8280xp` 使用。隔离 QEMU 用原内核将四个候选模块与 `q6prm`、`snd_soc_sc8280xp` 一起加载通过。另备候选开机后可独立运行的 8 秒 `Loopback1` 本机回环入口，使用同一对 hostless PCM 和同一套恢复逻辑。模拟通过了正常回环、已有通话时退出、回环中来电时关闭 PCM 并恢复混音器。现场暂不方便启动候选，实机仅做只读依赖检查。[真机音频依赖](../build/voice-20261205/audio-live-dependencies.txt) · [QEMU 模块兼容性](../build/voice-20261205/module-consumers-qemu.log) · [回环与恢复模拟](../build/voice-20261205/audio-follow-loopback-simulation.txt)

真机的 QMI VOICE 支持拨号、接听、挂断及查询通话列表，实机查询成功且没有活动呼叫。原厂 `libqcrilNrVoiceModule.so` 的 IMS 拨号路径为 QMI `Dial Call` 填写通话类型、音视频属性。当前上游 ModemManager 的同一请求只填写号码。现有结果确立了两条请求路径存在差异，无法证明该差异导致早先的 `InvalidArgument`，IMS 注册及接通对照仍待验证。[真机 VOICE 能力](../build/voice-20261205/voice-read-only-preflight.txt) · [原厂拨号参数](../build/voice-20261205/stock-ims-dial-path.txt) · [ModemManager QMI 拨号入口](https://github.com/linux-mobile-broadband/ModemManager/blob/main/src/mm-call-qmi.c)

同一台 PHB110 的 DMS 默认订阅为 1，临时客户端显式绑定订阅 1 后仍读到主订阅 IMS 能力启用、次订阅禁用。USIM 服务表未声明 APN 控制列表及两项与 IMS 有关的可选卡端服务，这些字段无法判断运营商侧 VoLTE 开通状态。在真机保留 LTE 承载时短时关开 IMS 总开关并读回原值。之后 48 秒内，基带仍只发出 DCM 链路地址、应用状态订阅和 RCS 配置请求，未发出承载激活请求。IMSA 仍未注册且没有 IMS PDP 会话。恢复计时器已撤销，原厂分区保持只读，NV 基线校验一致，蜂窝接口 HTTPS 返回 204。[DMS 能力实测](../build/voice-20261205/dms-ims-capabilities.txt) · [IMS 开关与 DCM 实测](../build/voice-20261205/ims-service-edge.txt) · [USIM 服务及 LTE 复验](../build/voice-20261205/uim-ims-card-control.txt) · [USIM 服务表规范](https://www.etsi.org/deliver/etsi_TS/131100_131199/131102/18.06.02_60/ts_131102v180602p.pdf)

真机 UIM 报告物理槽 1 有卡并映射逻辑槽 1，物理槽 2 无卡但也处于活动状态并映射逻辑槽 2。ModemManager `1.25.95-1ubuntu1` 把空槽 2 发布为 `PrimarySimSlot`，其 `Modem.Sim` 指向同一张槽 1 实体卡的另一个对象。Ubuntu 签名源对应版本的代码在加载卡槽及切换卡槽时都取最后一个活动槽。用真机映射离线复现了错误，候选在两个入口统一取最小的非零活动逻辑槽号，回归涵盖物理槽反序、仅一个活动槽、多个活动槽以及缺少映射。候选按逻辑映射选择，也涵盖空槽被选为主槽的情形。Resolute AMD64 隔离环境有独立伪终端时，完整候选编译通过，上游 34 项测试全部通过。候选未部署，实机主卡属性与 IMS 注册均待复验。[UIM 槽状态](../build/voice-20261205/uim-sim-slot-mapping.txt) · [D-Bus 实测](../build/voice-20261205/uim-sim-dbus-check.txt) · [Ubuntu 源码版本](https://packages.ubuntu.com/resolute/modemmanager) · [候选补丁](../build/voice-20261205/modemmanager-qmi-primary-slot.patch) · [离线 C 回归](../build/voice-20261205/modemmanager-qmi-primary-slot-test.txt) · [上游测试](../build/voice-20261205/modemmanager-native-test.txt)

ARM64 候选经独立 sysroot 交叉编译，QEMU 用户态成功运行版本入口并核对产物摘要。本轮只从真机 `/run` 执行同一候选的 `--version`，随后清理临时文件。原 ModemManager 服务进程继续运行，实机读数仍为 IMS 未注册，未报告语音服务。收尾核对原厂分区只读，`ctnet` LTE 承载 HTTPS 204。[ARM64 构建](../build/voice-20261205/modemmanager-arm64-build.txt) · [产物校验](../build/voice-20261205/modemmanager-salami-arm64/SHA256SUMS) · [真机版本入口](../build/voice-20261205/modemmanager-arm64-entry.txt) · [IMS 与 LTE 复验](../build/voice-20261205/voice-post-slot-review.txt)

同一台 PHB110 的 `phb110-ubuntu-userdata-20261205T050700Z` 再以 RAM 中的 systemd 覆盖做了主槽 A/B 对照。先让隔离 ARM64 QEMU 通过超时撤掉覆盖、恢复原进程和停止临时 DCM 的测试，再经真机 USB SSH 应用同一回退入口。原版与候选都启动了 81voltd 的 QRTR 服务 770。候选生效后 `PrimarySimSlot` 变为 1，`Modem.Sim` 与 `SimSlots` 的槽 1 对象一致，绑定 LTE 的 HTTPS 返回 204。间隔约 7 秒的四次查询均见 IMS 未注册、未报告语音服务、IMS PDP 未建立。主槽错报已经实机复现和验证修正，这个修正未恢复 IMS。撤销覆盖后原守护进程与原主槽读数恢复，LTE HTTPS 再次返回 204，USB SSH、rmtfs、原厂分区只读状态及 NV 基线均通过复核。手机未重启，通话接通与双向音频待验收。[QEMU 超时回退](../build/voice-20261205/modemmanager-slot-restore-qemu.log) · [真机 A/B 对照](../build/voice-20261205/modemmanager-slot-live-trial.txt) · [systemd 临时计时器](https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html#--on-active=)

随后只读检查本次 Ubuntu 会话的基带诊断入口。系统未暴露 DIAG 字符设备、DIAG RPMsg 端点或当前已发布的 QRTR DIAG 服务 4097。现有记录来自 QMI 状态查询，缺少可区分基带未申请 IMS PDN 与运营商拒绝请求的空口信令证据。[真机诊断入口检查](../build/voice-20261205/diag-transport-inventory.txt) · [DIAG QRTR 服务定义](https://github.com/linux-msm/diag/blob/master/router/peripheral-qrtr.c)

按同版验签 Vendor 核对原厂 DCM 启动路径。`onClientConnect` 设置 `vendor.ims.DATA_DAEMON_STATUS`，Vendor init 配置随之重启 `ims-dataservice-daemon` 和 `ims_rtp_daemon`。后者在 AP 发布独立的 QMI IMS RTP 服务 40，版本 1。原厂 DCM `0x002e` 处理函数另设置 `vendor.ims.ENABLE_HELPER` 并发出常规 QMI 成功响应。RTP 消息表将 `0x0020` 定义为初始化请求，原厂处理入口把请求交给数据路径层，并有独立的应答及完成通知。[原厂 DCM 客户端回调](../build/voice-20261205/stock-dcm-event-connect.txt) · [原厂 RTP 服务表](../build/voice-20261205/stock-rtp-service-idl.txt) · [初始化消息和处理入口](../build/voice-20261205/stock-rtp-0x20.txt)

在同一台 PHB110 Ubuntu 临时发布 RTP 40，并保持原 `ctnet` LTE 承载和 81voltd DCM 770。真机基带在 IMS 未注册时确实向 AP 发来一个 RTP `0x0020` 初始化请求。先用 `NotSupported` 对照捕获标量字段，再做限定于该请求形态的初始化应答，分配测试应用句柄并返回按原厂 IDL 编码的完成通知。34 秒试验内未收到后续 RTP 请求或 DCM `0x0020` 激活请求。IMSA 仍未注册，IMS PDP 未建立，连接的 IMS 承载为 0。这次只验证初始化交互，未接入 RTP 媒体处理，基带是否接收并接受了完成通知仍待确认。结束后两个临时 QRTR 服务均已撤除，ModemManager 进程、原厂分区只读保护和 NV 基线通过核对，LTE HTTPS 返回 204。[RTP 请求字段实测](../build/voice-20261205/rtp-init-fields-live.txt) · [RTP 初始化完成通知对照](../build/voice-20261205/rtp-init-ack-live.txt)

真机在 DCM `0x0023` 给出 IPv6 链路本地地址和端口 9099。原厂 `BringUpLinkLocal` 为这条主机与基带的本地链路创建 UDP 套接字。按原厂 DSI 参数对应的 WDS 扩展技术 `0x8888` 在 QMAP mux 2 临时启动无 APN 名的 IPv6 会话，取得链路本地地址及网关 `/64`。同次查询确认 DCM 对端与 WDS 本地地址及网关均不同。用 WDS 分配的源地址和临时接口向 DCM 对端发送一次 ICMPv6 Echo，接口发送计数增加 4，接收计数为 0。这只能说明该次回显无回复，UDP 9099 是否可达仍待验证。两轮临时会话均未触发 DCM `0x0020`，IMSA 保持未注册，IMS PDP 未建立。清理后原 ModemManager 进程、原厂分区只读保护和 NV 基线通过核对，`ctnet` LTE HTTPS 再次返回 204。[DCM 对端字段](../build/voice-20261205/dcm-link-local-live.txt) · [原厂套接字参数](../build/voice-20261205/stock-modem-local-socket.txt) · [WDS 本地会话](../build/voice-20261205/wds-modem-linklocal-live.txt) · [对端核对与回显](../build/voice-20261205/wds-local-peer-live.txt)

原厂 DCM `0x0024` 的发送点位于 `onIpAddressChange`。它读取 `ImsPdpInfo` 中的地址有效标记及地址族，再向对应的 DCM 客户端发送地址变更通知。本轮探针只应答了实际收到的 `0x0023`、`0x002e`、`0x0034`，未发送 `0x0024`。本地 WDS 地址与原厂 `ImsPdpInfo` 事件之间的对应关系仍待确认。[原厂地址变更通知](../build/voice-20261205/stock-dcm-local-indication-0x24.txt)

继续核对原厂 DSI 地址事件。`PdnInfoImp::handleDsiEvents` 成功读取新地址并发现 IPv6 地址变化后，调用 `notifyIpAddressChange`，后者逐个调用该 PDP 已关联客户端的监听器。DCM 的 `onIpAddressChange` 是其中一个监听器。原厂本地链路还有 `ImsIpcReqHandler::onServiceStatusChange` 到 `handleLinklocalEvent` 的独立路径。目前未见原厂仅凭接收 `0x0023` 就发送 `0x0024` 的证据。[DSI 调用点](../build/voice-20261205/stock-pdn-notify-xrefs.txt) · [IPv6 地址变化检查](../build/voice-20261205/stock-ims-handle-dsi-events.txt) · [PDP 监听器分发](../build/voice-20261205/stock-ims-notify-ip-change.txt)

从同版 Vendor 的 Netmgr 确认原厂在激活前以 WDS `0xfff2` 查询路由，DSI 填写的查询选择值为 1。真机经绑定主订阅的临时 WDS 客户端查询，`ims` IPv6 请求在有无 IMS 类型掩码时均成功，扩展技术 `0x8888` 的基带本地 IPv6 查询也成功。三项均返回 10 字节路由描述，均缺少原厂 Netmgr 解析为已有链路实例或 mux 的 `0x10`、`0x13`。它们还返回了 5 字节的 `0x11`，字段含义待核对。`ctnet` IPv4 的显式 APN 查询返回 `InterfaceNotFound`，同时现有 `ctnet` 承载 HTTPS 正常。试验仅读取路由，未启动承载。结束后 IMS 仍未注册，原 ModemManager 进程、只读 NV 基线和绑定 LTE 的 HTTPS 均通过复核。[原厂路由请求和响应解析](../build/voice-20261205/stock-netmgrd-route-lookup.txt) · [真机路由查询](../build/voice-20261205/wds-route-lookup-live.txt) · [libqmi 错误码](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/libqmi-glib/qmi-errors.h#L264)

原厂 DSI、Netmgr 和 WDS IDL 将按 APN 名称激活的 `0x3c`、按类型激活的 `0x3d`、类型掩码 `0x3e` 分开编码，QDI 在未指定呼叫类型时填入嵌入式类型。真机在相同主订阅、IPA mux 2 和嵌入式 IPv6 条件下复测。按类型模式只发送 `0x3d=1` 与 IMS 掩码 `2`，按名称模式发送 `0x3c=1` 与 `ims`。两项均在 12.4 秒后返回 `(9, 1)`，各发出 3 个 Router Solicitation，未收到 Router Advertisement。临时接口均已删除，IMS 仍未注册，原厂 NV 基线和普通 LTE HTTPS 复核通过。[原厂 APN 选择字段](../build/voice-20261205/stock-wds-activation-selector.txt) · [真机 APN 选择模式对照](../build/voice-20261205/wds-ims-apn-selector-live.txt)

随后用相同临时 mux 订阅 WDS `0x0001` 的数据呼叫状态，并在发起激活的同一 QRTR socket 捕获异步通知。无 APN 的基带本地 IPv6 对照成功连接，观察到激活、`Packet Service Status=connected`，随后在主动停止时收到终止和断开通知。IMS IPv6 按类型激活在 12.8 秒后返回 `(9, 1)`，该试验客户端仅收到一条终止通知，未观察到激活或已连接通知，也没有收到 Router Advertisement。结果覆盖该客户端可见的 WDS 事件，空口 PDN 信令仍无实测记录。两轮结束均撤除临时接口，原 ModemManager、只读原厂分区、NV 基线及绑定 `ctnet` 的 HTTPS 复核通过。[真机 WDS 通知对照](../build/voice-20261205/wds-activation-events-live.txt) · [WDS 通知字段](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-wds.json#L915) · [激活与终止枚举](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/libqmi-glib/qmi-enums-wds.h#L1728)

同版原厂 Vendor 的 init 在早期启动 `diag-router`。原厂二进制先在 AP 端发布服务 4097 的 modem 控制、数据和 DCI 数据通道，同时查找基带命令及 DCI 命令端点。Ubuntu 真机按同样的 QRTR 名称发现流程临时发布 AP 端服务，16 秒内观察到基带节点 0 发布 4097 的命令通道 1，并收到两条基带控制通道数据报。此轮只记录服务及报文数量，未发送诊断命令。退出后服务目录恢复基线，普通 LTE HTTPS 和只读 NV 核对通过。这补充了先前仅在空闲状态枚举服务的结果。[原厂 DIAG 初始化](../build/voice-20261205/stock-diag-qrtr-discovery.txt) · [实机命令端点发现](../build/voice-20261205/diag-discovery-live.txt) · [Linux DIAG QRTR 流程](https://github.com/linux-msm/diag/blob/master/router/peripheral-qrtr.c#L260)

另开临时 NAS 客户端订阅 `Network Reject` 通知。订阅被接受，IMS IPv6 激活再次返回 `(9, 1)`，WDS 只收到终止状态，NAS 试验窗口内收到 0 条网络拒绝通知。激活前的 LTE `System Info` 未标记有效的拒绝信息，激活后该字段未报告。这些 NAS 状态不足以判断对应的 LTE ESM 消息是否收到运营商拒绝。试验后普通 LTE HTTPS 和 NV 基线复核通过。[实机 NAS 拒绝通知对照](../build/voice-20261205/nas-discovery-live.txt) · [NAS 通知及查询定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-nas.json#L4398)

继续在临时 DIAG 会话中接收基带能力通告。真机报告支持独立请求应答和 QRTR，并在能力协商后发布了命令通道 1、DCI 命令通道 3，发送了预置组及命令注册控制消息。通过命令通道 1 请求只读获取 LTE 日志掩码，延后发送的对照中未收到命令回复。尚未获得当前掩码或 LTE ESM 日志，所有测次均保持原日志掩码设置，关闭临时 socket 后服务目录和 LTE HTTPS 恢复基线。[实机 DIAG 能力与掩码查询](../build/voice-20261205/diag-mask-timed-live.txt) · [DIAG 能力协商](https://github.com/linux-msm/diag/blob/master/router/diag_cntl.c#L257)

### 12 月 6 日 DIAG 试验及恢复

用临时 DCI 会话尝试采集 IMS 建立时的 LTE ESM，WDS 激活未收到可用结果，试验未取得可用的 ESM 记录。北京时间 00:02:49，内核收到 MPSS 致命故障通知，试验接口和原 ModemManager 调制解调器对象消失。00:02:53 内核重新启动 MPSS。现有记录只能确认故障与试验窗口重合，触发原因仍未确认。收尾时 DIAG 服务和临时接口均已消失，ModemManager 守护进程没有重启，`ctnet` 自动接回 `qmapmux1.0`，绑定 LTE 的 HTTPS 返回 204，原厂分区和 rmtfs NV 基线通过只读保护检查。IMS 仍未注册。[试验结果](../build/voice-20261206-dci/ims-dci-live.txt) · [真机恢复及故障时间](../build/voice-20261206-dci/post-dci-final-live.txt)

恢复后只读确认 ADSP 运行，普通播放和录音 PCM 可见，当前构建仍未枚举 `MultiMedia5 Playback` 和 `MultiMedia6 Capture`。另在离线夹具模拟音频回环期间调制解调器对象消失，探针关闭两个 PCM 并恢复混音器。实机回环和通话双向听音仍待验收。[真机音频枚举](../build/voice-20261206-dci/post-dci-final-live.txt) · [音频恢复夹具](../build/voice-20261206-dci/audio-reenumeration-fixture.txt)

### 12 月 6 日通话音频候选构建

为 PHB110 `PHB110_15.0.0.831(CN01)` 的原厂 ADSP 构建 `phosh-adsp-voice-f0dde104-20261205T162323Z`，内核为 `7.3.5-salami-phosh-adsp-voice`。候选通过 `SALAMI_VOICE_AUDIO=1` 接入 `scripts/build.sh phosh`。从固定的本地 `ubuntu-oneplus-salami` 提取拓扑和两份 VCPM 校准并校验。离线解码见普通播放和录音的 `MultiMedia1/2/3`，以及通话的 `MultiMedia5 Playback` 和 `MultiMedia6 Capture`。[候选固件清单](../config/salami-voice-firmware.sha256)

ARM64 内核和模块编译完成。修正新驱动文件在补丁索引中的登记后，沿用同次编译产物重新打包。启动镜像、内核和内核包通过包内 SHA-256 清单校验。源码变更清单包含 `q6apm-dai.c` 和 `q6apm-vcpm-cal.c`，内核包包含 `snd-q6apm`、`q6apm-dai`、`q6apm-lpass-dais` 和 `q6usb`。离线夹具覆盖布置通话音频、录音端配置失败后的清理、调制解调器消失后的回环恢复。[内核包核验](../build/voice-20261206-dci/voice-kernel-package.txt) · [音频探针夹具](../build/voice-20261206-dci/audio-build-fixture.txt)

WSL 会话在基础包配置期间中断。保留中断目录并复制到隔离 chroot，从已解包的 ARM64 软件包继续配置。基础软件包清单复核无需新增、升级或移除软件包，`apt-get check` 和 `dpkg --audit` 通过。随后使用同次校验过的内核包继续 Phosh 根文件系统打包。[恢复和构建日志](../build/voice-20261206-dci/phosh-voice-recovery.log)

以本次候选内核启动 QEMU，切换到模拟 USB 的 `salami_phosh_usb`，从本次内核包实际加载上述四个模块以及 `q6prm`、`snd-soc-sc8280xp`，六个模块均出现在 `/proc/modules`。真机仍运行原构建，尚未部署候选。实机 PCM 枚举、DSP 回环、IMS 注册、电话接通与双向听音待验证。[候选模块加载日志](../build/voice-20261206-dci/packaged-voice-modules-qemu.txt)

完整候选产物位于 `SalamiBuild-Ubuntu` 的 `/opt/salami-build/phosh-adsp-voice-20261205T162249Z/artifacts`。启动镜像、根文件系统、内核包、配置、软件包清单与来源记录均通过产物 SHA-256 清单校验。标准 `scripts/verify-phosh.sh` 从根文件系统核对同版内核包、ADSP、一份通话拓扑、两份校准文件、四个模块以及音频探针的 ARM64 入口。[构建来源](../build/voice-20261206-dci/voice-qemu.eG8DYQlD/SOURCES.txt) · [产物摘要](../build/voice-20261206-dci/voice-qemu.eG8DYQlD/SHA256SUMS) · [ARM64 核验](../build/voice-20261206-dci/voice-qemu.eG8DYQlD/arm64-smoke.txt)

标准 QEMU 外置根回归通过。模拟系统拒绝同名非 USB 分区和缺少系统标记的 USB 分区。有效 USB 根与同名非 USB 盘同时存在时，系统将非 USB 盘标记为只读且该盘的摘要与启动前一致，随后切换到 USB 根并启动 `greetd.service`，到达 `graphical.target`。模拟环境缺少原厂 `super` 和串口设备，对应依赖等待超时。屏幕、DSP 和蜂窝通话仍需在 PHB110 上验证。[标准回归日志](../build/voice-20261206-dci/phosh-voice-qemu.log) · [QEMU 启动串口日志](../build/voice-20261206-dci/voice-qemu.eG8DYQlD/qemu-systemd.txt)

### 12 月 6 日 IMS 本地链路和 81voltd 版本对照

将 Debian 源包中的 81voltd `1.2.0` 与候选使用的 Ubuntu `1.1.0-1` 对照。`1.2.0` 在收到 DCM `0x0020` 后将请求中的 3GPP profile ID 传给 ModemManager，并增加请求日志。两个版本都由 `0x0020` 进入承载建立逻辑。此前真机窗口只收到 `0x0023`、`0x002e` 和 `0x0034`，升级尚不能验证这次承载激活缺失的原因。本轮保留签名源的 `1.1.0-1`。[Debian 源码](https://sources.debian.org/src/81voltd/1.2.0-2/) · [版本差异](../build/voice-20261206-dci/81voltd-source-audit/81voltd-bearer-diff.txt) · [真机 DCM 追踪](../build/voice-20261205/ims-dcm-trace-tx.txt)

对同版已验签 Vendor 的 `lib-imscommon.so` 用 AArch64 ELF `JUMP_SLOT` 重定位复核跳转。地址请求 `0x0023` 的处理函数先回包，再通知监听器。`RcsProxy::onModemLinkLocalInfoAvailable()` 调用建立本地 UDP 套接字的 `handshakeHandler::BringUpLinkLocal()`，握手数据经 `sendto` 发出。`0x0020` 的独立处理函数查询 `ImsPdnFactoryImpl::getPdnId`。当前静态证据把已核对的本地握手归到 RCS 路径，仍缺少它控制电信 VoLTE 承载启动的证据。真机 DCM 链路本地对端的 UDP 可达性未重测。[原厂库跳转和重定位](../build/voice-20261206-dci/stock-ims-link-relocations.txt) · [既有实机本地链路对照](../build/voice-20261205/wds-local-peer-live.txt)

### 12 月 6 日通话和蜂窝外置试机副本

从 `phosh-adsp-voice-f0dde104-20261205T162323Z` 派生本机私有外置试机根。复用同次 `7.3.5-salami-phosh-adsp-voice` 的已校验启动镜像和内核包。在副本中安装已核验的 `rmtfs`、`tqftpserv`、`libqmi-utils` 和 `mobile-broadband-provider-info`，无需升级或移除已有包。从 `PHB110_15.0.0.831(CN01)` 已验签 `modem.img` 取 40 个基带及 IPA 文件和 445 个 `modem_pr` 文件，通过与真机原厂文件对照时使用的清单。固件预存在内核默认搜索路径之外。[离线装配日志](../build/voice-20261206-dci/voice-radio-stage-resume.log) · [私有产物目录](../build/voice-20261206-dci/voice-radio-trial-wsl-dir.txt)

实机试验入口 `/usr/lib/salami/voice-radio-trial prepare` 要求匹配的 Salami 内核与构建、`salami_phosh_usb` USB ext4 根、tmpfs `/run`。它校验只读内置 UFS 上 `modem_a` 的有效镜像范围，按已验证标签和长度读取六份 NV 到 `/run/salami-voice-radio/nv`，并把合并后的固件从 RAM 绑定到原位置。只有这些步骤完成后才发布临时就绪标记，之后可显式启动 `rmtfs.service` 和 `ModemManager.service`。原厂分区保持只读，NV 不写入外置盘。断电或重启后临时就绪标记、NV 副本和绑定挂载失效。合成夹具覆盖六份 NV 写入、固件合并、NV 短读拒绝和绑定失败后清理。实机还需先核对型号、底包、解锁状态、A 槽和外置测试盘。[合成夹具](../build/voice-20261206-dci/voice-radio-preparation-fixture.txt) · [试机入口](../build/voice-20261206-dci/voice-radio-trial.py)

试机副本通过标准 QEMU 外置根回归，启动至 `graphical.target`。从实际打包的根文件系统校验 485 个基带相关文件和三个服务的就绪条件。模拟冷启动启动了 ModemManager，串口没有 `rmtfs`、`tqftpserv` 或 `81voltd` 启动记录。ARM64 chroot 拒绝了在非候选内核执行准备入口，未生成 NV 或就绪文件。此副本尚未写入外置测试盘或在真机启动。IMS 注册、DSP 回环、呼叫接通及双方听音仍待实机确认。[产物摘要](../build/voice-20261206-dci/voice-radio-qemu.1FslgpNT/SHA256SUMS) · [入口拒绝检查](../build/voice-20261206-dci/voice-radio-root-gates.txt) · [QEMU 回归](../build/voice-20261206-dci/voice-radio-qemu.log)

### 12 月 6 日 USB 复核及 IMS 诊断

以固定主机密钥经 USB SSH 只读核对，设备树为 `OnePlus 11 (salami)`，运行 `phb110-ubuntu-userdata-20261205T050700Z` 和 `7.3.5-salami-phosh-adsp`，内置 ext4 根为 `/dev/sda14`。运行中的命令行与设备树启动参数没有导出当前槽位、Bootloader 锁状态或 Android 底包字段。Windows 磁盘清单没有测试 U 盘。本轮仅复核运行身份，未操作基带或拨号。[USB 身份回读](../build/voice-20261206-dci/voice-followup-usb-identity.txt)

从同版原厂 `netmgrd` 的 `qmi_util_read_std_tlv` 调用和后续分支复核早先的 WDS `0xfff2` 结果。路由描述 `0x01` 及接口字段 `0x10`、`0x13` 各有处理分支。真机返回的 `0x11` 落入原厂的 `unknown response TLV type` 日志分支，随后返回解析循环，未进入接口字段处理。从同版已验签 modem 镜像所带的两份中国电信商用配置都读到 `ims` APN 和 DNN，仍需实测定位承载激活失败。[原厂路由响应解析](../build/voice-20261206-dci/stock-netmgr-route-response-full.txt) · [原厂日志与电信配置](../build/voice-20261206-dci/stock-ct-mcfg-and-route-text.txt) · [既有真机响应](../build/voice-20261205/wds-route-lookup-live.txt)

`check-ims` 新增 `--pdp`，在注册和业务查询所用的同一订阅 socket 上用 IMSA `0x0028` 读取会话状态。默认查询保持原请求序列。模拟报文验证活动、未活动和字段缺失三种结果，ARM64 QEMU 用户态运行帮助入口通过。另通过原厂 VOICE IDL 描述表与 `convert_call_info_to_qmi` 的参数偏移交叉核对普通 IMS 语音拨号，类型 `0x10` 用单字节值 `2`，音频属性 `0x18` 为双向值 `3`，视频属性 `0x19` 为 `0`，两项属性各为 64 位。现有 ModemManager QMI 拨号只填写号码，尚待 IMS 注册后做接通对照，本轮未改拨号参数。[数据会话夹具](../build/voice-20261206-dci/ims-pdp-fixture.txt) · [ARM64 入口](../build/voice-20261206-dci/ims-pdp-arm64.txt) · [VOICE 描述表](../build/voice-20261206-dci/stock-voice-dial-idl.txt) · [原厂拨号函数](../build/voice-20261206-dci/stock-voice-ims-parameters.txt)

### 12 月 6 日 IMS 注册阻断查询

对 `PHB110_15.0.0.831(CN01)` 的已验签 Vendor 复核 IMSA 描述符。`0x0037` 是空载荷查询，三个可选结果字段与 `0x0038` 通知使用同一聚合类型。按原厂 `libqcrilNrImsModule.so` 的跳转表和 PLT 重定位确认，`0x0038` 进入注册阻断处理函数，其原因选择分支读取掩码的 `0x1`、`0x2`、`0x4` 以及对应的原因类型和代码。[原厂 IMSA 描述和处理分支](../build/voice-20261206-dci/stock-imsa-event-dispatch.txt)

`check-ims --block` 复用绑定到同一订阅的 IMSA socket 加读 `0x0037`，默认查询序列保持原样。按 TLV 标签报告基带给出的掩码和原因码。Windows 和外置试机根的 ARM64 QEMU 均通过报文夹具，覆盖原因选择、可选字段缺失、畸形记录和基带拒绝。阻断查询失败时仍显示注册、语音服务和已查询的会话状态。现有真机记录仍未取得注册阻断原因，本轮没有运行实机查询。[报文测试](../build/voice-20261206-dci/ims-block-fixture.txt) · [ARM64 验证](../build/voice-20261206-dci/ims-block-arm64.txt)

### 12 月 6 日 IMS 拨号候选

以 Ubuntu ModemManager `1.25.95` 签名源码做了独立 ARM64 候选。默认仍走原拨号请求。显式配置的单个普通测试号码在 Salami 上走相同的拨号器和 ModemManager 通话对象，使用已有 VOICE 客户端发出原厂格式的 `VOICE_IP` 请求，并把基带返回的呼叫编号交回现有通话状态流程。同一候选去除了获取 QMI 客户端时对空对象的释放，独立于先前的主卡槽候选。实机对照须在 `check-ims --pdp` 确认 IMS 已注册、语音服务可用、会话已建立之后进行。[候选补丁](../build/voice-20261206-dci/mm-ims-dial-trial/modemmanager-salami-ims-dial.patch) · [构建及测试](../build/voice-20261206-dci/mm-ims-dial-trial/build.log)

AMD64 和 ARM64 合成报文通过了选定号码、原厂语音字段、呼叫编号及 QMI 错误传播检查。用外置试机 Ubuntu 26.04.1 根中的共享库，在 ARM64 QEMU 下强制解析符号，候选成功运行 `--version`，同一组报文测试也通过。候选未部署到手机，通话接通、持续和结束以及双方听音均待真机确认。[外置根库兼容性](../build/voice-20261206-dci/mm-ims-dial-trial/trial-root-arm64.txt) · [SHA-256](../build/voice-20261206-dci/mm-ims-dial-trial/SHA256SUMS)

### 12 月 6 日外置通话试机附加包

将已验证的拨号二进制、最新版 `check-ims` 和修正后的 `voice-audio` 打成约 0.83 MiB 的本地附加包。安装入口校验文件摘要，并复用原有 `voice-radio-trial verify` 核对型号、内核、USB 根文件系统和基带准备状态。安装位置是 `/run/salami-ims-dial-payload`。启用时从终端或标准输入读取约定测试号码，把号码和 systemd 覆盖保存在 `/run`，先安排 15 分钟回退，再重启 ModemManager。切换后重新查询 IMS 状态，等注册、语音服务和会话就绪后再从拨号器发起电话。`ims-dial-trial restore` 可提前撤销覆盖。[附加包](../build/voice-20261206-dci/mm-ims-dial-trial/salami-ims-dial-payload.tar.gz) · [SHA-256](../build/voice-20261206-dci/mm-ims-dial-trial/salami-ims-dial-payload.tar.gz.sha256)

两次打包的 SHA-256 一致。模拟 systemd 回归覆盖外置根校验失败、二进制校验失败、先安排回退再启用、重复启用、恢复原守护进程以及启动和回退期间失败的路径。尝试生成整包时，宿主 C 盘可用空间不足 200 MiB，WSL 构建文件系统报只读和 I/O 错误，整包未完成。[归档校验](../build/voice-20261206-dci/mm-ims-dial-trial/payload-verification.txt) · [模拟回归](../build/voice-20261206-dci/mm-ims-dial-trial/launcher-fixture.txt)

WSL 恢复可读写后，从现有 `7.3.5-salami-phosh-adsp-voice` 试机根在内存中生成 QEMU USB 测试盘。原样启动时，安装入口拒绝虚拟机。随后在隔离来宾内为硬件校验提供夹具，验证附加包安装到权限 `0700` 的 tmpfs 目录，损坏的候选未被加载。实际 ARM64 systemd 将 ModemManager 切换到已校验候选，触发回退后恢复包内进程，并删除临时测试号码和覆盖文件。第二轮手动恢复也通过。两轮均未启动 81voltd，手机尚未使用附加包。IMS 注册、电话接通和双方听音仍待 PHB110 实测。[ARM64 systemd 回归](../build/voice-20261206-dci/mm-ims-dial-trial/dial-systemd-qemu.log)

### 12 月 6 日通话 PCM 启动顺序修正

同版已验签 COS15 的 `audio.primary.kalama.so` 接受 `0x11c05000` 和 `0x11dc5000` 两个通话 VSID，与 Salami 驱动中的 `Voice1` 和 `Voice2` 对应。本机回环继续使用独立的 `Loopback1`。当前试机仍按此前读到的主订阅选择 `Voice1`。[原厂 VSID 校验函数](../build/voice-20261206-dci/stock-audio-session-vsid.txt) · [PAL 会话 ID 定义](https://github.com/statix-porsche/vendor_qcom_opensource_arpal-lx/blob/tm-caf-8450/PalDefs.h)

先前脚本在打开录音图之前配置了播放图，并在 ALSA 已自动准备 PCM 后再调用一次 `prepare`。Salami 驱动在 TX 图打开时注册校准，在 `prepare` 时启动 DSP 图。修正后先打开 RX 和 TX，再分别配置。现有外置试机根的 ARM64 libasound 用空 PCM 验证两个方向均由 `snd_pcm_hw_params` 进入 `PREPARED`。离线 D-Bus 和 ALSA 夹具验证了打开和配置顺序、故障关闭、挂断及回环中断后的混音器恢复。DSP 回环与真实通话音频仍待 PHB110 实测。[ALSA PCM 接口](https://www.alsa-project.org/alsa-doc/alsa-lib/group___p_c_m.html) · [ARM64 PCM 验证](../build/voice-20261206-dci/audio-pcm-prepare-arm64.txt) · [会话回归](../build/voice-20261206-dci/audio-pcm-order-fixture.txt)

包含该修正的附加包在同一 QEMU 外置根成功安装，`voice-audio --help` 可运行。使用实际 ARM64 systemd 再次验证候选的启用、定时回退和手动回退。[新版附加包系统回归](../build/voice-20261206-dci/mm-ims-dial-trial/dial-audio-systemd-qemu.log)

### 12 月 6 日通话对象移除和音频恢复

在隔离 D-Bus 中使用外置根内的 ARM64 `mmcli`、`busctl` 和 libasound，验证附加包中的音频探针。模拟通话从响铃进入活动状态时，探针才配置两路 PCM。挂断后模拟服务移除通话对象，实际 `busctl` 返回 `Object does not exist at path`，原探针虽然恢复了混音器，但以错误退出。[修正前记录](../build/voice-20261206-dci/voice-audio-dbus-arm64-before.txt)

修正后，通话状态读取失败时重新查询 ModemManager 的通话列表。对象已移除时正常结束探针，仍在列表中的读取故障继续报告。ARM64 复验通过，动作覆盖响铃时保持空闲、接通后配置两路空 PCM、挂断后关闭 PCM 并恢复混音器。与上轮 systemd 回归包相比只更新 `voice-audio`。本次附加包 SHA-256 为 `48823fe46ff7cff6194e579aed974a89ace3ac72137682b2a8aa4729fc8a12f8`。模拟未运行手机 DSP，实际接通与双方听音仍待 PHB110 验证。[修正后 ARM64 回归](../build/voice-20261206-dci/voice-audio-dbus-arm64.txt) · [错误分支回归](../build/voice-20261206-dci/audio-call-membership-arm64.txt) · [附加包校验](../build/voice-20261206-dci/mm-ims-dial-trial/payload-verification.txt)

### 12 月 6 日仅用数据线的通话试机镜像

新增独立的 `fastboot boot` 候选供有数据线但无外置盘时使用。外置完整版继续使用其原有 USB 根选择。无盘候选保留 `7.3.5-salami-phosh-adsp-voice` 的内核配置和模块 ABI，复用既有六盘 GPT 校验及只读保护。校验已安装构建 `phb110-ubuntu-userdata-20261205T050700Z` 的 `userdata` 分区身份后，以 `ro,noload` 载入现有 Ubuntu，将全部写入交给 tmpfs 上的覆盖层。覆盖层包含匹配模块、通话拓扑与校准、IMS 和音频探针、ALSA 工具。候选的回退单元设置在开机后 180 秒重启。[构建脚本](../build/voice-20261206-dci/voice-ram/build-voice-ram.sh) · [只读交接脚本](../build/voice-20261206-dci/voice-ram/userdata-voice-root.sh)

ARM64 QEMU 使用六份原厂 GPT 构造稀疏磁盘和模拟 Ubuntu 根。错误构建标记被拒绝。匹配的根保持只读，测试写入出现在 tmpfs，六个通话相关模块均实际加载。两轮前后六份模拟磁盘的已分配数据区间和内容摘要一致。模拟覆盖了选盘、切根和模块加载。真实 USB 调试重连、定时回退、IMS 注册、DSP 回环和双向通话仍待 PHB110 实测。

同一内核切根至配有 Ubuntu 26.04.1 ARM64 systemd 的模拟环境。候选自带的重启定时器进入等待状态，下一次触发点为开机后 180 秒。模拟环境随后进入 `reboot.target`，内核在第 202 秒执行重启。六份模拟磁盘的数据区间和内容摘要再次核对一致。试验在重启请求后结束，真机能否回到原系统并重新连上 USB 调试仍待验证。[定时回退验证](../build/voice-20261206-dci/voice-ram/voice-ram-watchdog-qemu.log) · [串口日志](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T001036Z/watchdog-qemu.txt)

持久保存的候选为 `phb110-voice-ram-20261206T001036Z`。192 MiB 启动镜像的 SHA-256 为 `9510ffa305b36545a26c84d6850fe40be02e5264d18cf0b5058e7b2a110a5c16`，Windows 回读一致。已核对 Android 启动封装中的 AVB 哈希，并在保存的同一候选上再次复验 QEMU 的两条路径。[启动镜像](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T001036Z/boot-voice-ram.img) · [产物校验](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T001036Z/SHA256SUMS) · [QEMU 回归](../build/voice-20261206-dci/voice-ram/voice-ram-qemu.log)

为无盘候选单独打包 IMS 对照工具，SHA-256 为 `97cb6f62771f1bbcbbf5d6e1e1c85b437111b078bbaaecee0e59f82f927adc60`。安装和运行均检查本轮临时启动标记、六盘只读、`userdata` 的只读下层、tmpfs 写入层、重启定时器及 `rmtfs` 的内存 NV 路径。ARM64 模拟检查覆盖上述条件。隔离安装检查验证原运行环境会被拒绝、安装中途失败会清理已解出的文件，成功时文件仅写入权限为 `0700` 的 `/run` 目录。真机仍需确认 IMS 注册、实际接通和双向听音。[IMS 对照附加包](../build/voice-20261206-dci/voice-ram/salami-ram-ims-payload.tar.gz) · [ARM64 条件检查](../build/voice-20261206-dci/voice-ram/ram-ims-arm64-tests.txt) · [隔离安装记录](../build/voice-20261206-dci/voice-ram/ram-ims-install-tests.txt)

无盘方案的重启定时器自开机计时。原 IMS 移动数据对照默认启用 180 秒，拨号候选默认启用 900 秒，两个时长都无法在这次临时启动内完整验证和恢复。新版附加包从 systemd 读取重启定时器的单调时钟截止点。启动前如果不足以容纳试验和 20 秒恢复余量，会拒绝启用。移动数据对照默认 30 秒，拨号候选默认 45 秒。ARM64 条件检查和隔离安装均通过。启动镜像沿用上文的校验值。[新版附加包](../build/voice-20261206-dci/voice-ram/salami-ram-ims-timed-payload.tar.gz) · [产物校验](../build/voice-20261206-dci/voice-ram/salami-ram-ims-timed-payload.tar.gz.sha256) · [ARM64 边界检查](../build/voice-20261206-dci/voice-ram/ram-ims-timed-arm64-tests.txt) · [隔离安装](../build/voice-20261206-dci/voice-ram/ram-ims-timed-install-tests.txt)

同一个临时内核在 ARM64 QEMU 切到只读下层和 tmpfs 后，实际运行 Ubuntu systemd、D-Bus 和附加包。原始安装入口拒绝了模拟设备。随后为模拟器替代设备树和物理 UFS 判断，保留真实挂载、只读虚拟磁盘、定时器及模拟 rmtfs 进程的验证。剩余 122 秒时，180 秒对照被拒绝，模拟 IMSS 未收到写入。30 秒对照收到开启回读，独立恢复服务到期后将状态恢复为关闭，模拟写入记录只有一次开启和一次恢复。临时系统随后在第 191 秒执行重启，六份模拟磁盘的数据区间和内容摘要一致。[回归结果](../build/voice-20261206-dci/voice-ram/ram-ims-timed-qemu.log) · [串口记录](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T001036Z/ims-timed-qemu.txt)

### 12 月 6 日 IMS 冷启动观察镜像

一加 10 Pro 电信参考的恢复动作针对已经收到 DCM `0x0020`、但 IMS 承载创建失败的情况。PHB110 既有记录捕获到的是运行中重新发布 DCM 时的 `0x0023`、`0x002e` 和 `0x0034`。为了判断 PHB110 冷启动时有没有更早的承载请求，新镜像让 81voltd 从首次启动就记录 QRTR 的消息编号和结果，同时由独立观察服务采集 IMS 注册、IMS 数据会话、阻断状态及移动数据设置。沿用原服务启动顺序。日志记录在临时系统中，可在自动重启前用 `journalctl -b -u 81voltd.service -u salami-ims-boot-observe.service -o short-monotonic --no-pager` 读取。[一加 10 Pro 实测](../references/oneplus-negroni-arch-linux/docs/modem.md#4-volte) · [PHB110 运行中追踪](../build/voice-20261205/ims-dcm-trace-tx.txt)

冷启动观察构建为 `phb110-voice-ram-20261206T005601Z`，192 MiB 镜像的 SHA-256 为 `cb33cdbd96ad7cc71793d8bc65a9881578ca6fe6282f3c1ce15118e5dbf8ada0`，Linux 构建校验和 Windows 回读一致。AVB 校验通过。ARM64 QEMU 拒绝错误构建标记，接受正确标记后加载六个通话相关模块及观察组件。两轮六份模拟磁盘的数据区间和内容摘要一致。脚本夹具还验证了 IMSA 未就绪时的有界重试，以及监听失败后仍查询设置。真机冷启动记录、接通和双向听音仍待确认。[启动镜像](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T005601Z/boot-voice-ram.img) · [SHA-256 清单](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T005601Z/SHA256SUMS) · [QEMU 选盘及模块检查](../build/voice-20261206-dci/voice-ram/voice-ram-observe-qemu.log) · [观察脚本检查](../build/voice-20261206-dci/voice-ram/observe-ims-boot-tests.txt)

同一镜像切到 ARM64 systemd 后，ModemManager 夹具触发实际观察单元。串口显示它依次执行会话快照、注册监听和设置查询。81voltd 夹具从候选镜像的服务配置加载了追踪库，记录 `DCM-TRACE publish service=770 version=1 instance=0 result=0`。本轮 IMS 查询和 DCM 发布使用模拟端点。重启请求实际执行，六份模拟磁盘的数据区间和内容摘要一致。[systemd 回归结果](../build/voice-20261206-dci/voice-ram/voice-ram-observe-systemd.log) · [串口记录](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T005601Z/observe-systemd-qemu.txt)

### 12 月 6 日 VoLTE 本地网和漫游限制读数

同版原厂 QCRIL 把 VoLTE 本地网及漫游限制分别列为配置项 99、100。两项从 IMSS `0x0090` 响应的同一个字段读取，检查有效标志后分别测试 `0x20` 和 `0x80`。原厂描述表将该 64 位掩码编码为 TLV `0x14`。`check-ims --settings` 现在随原有的 VoLTE 和移动数据开关输出这两个限制位。缺字段显示 `not reported`，长度异常单独标记，保留其他读数。Windows 和 ARM64 夹具覆盖单独置位、同时置位、清零、缺字段和错误长度，查询仍使用原来的绑定和消息。既有真机日志未保留掩码，两个限制位的实际状态仍待真机读取。[原厂分派及消息表](../build/voice-20261206-dci/stock-ims-provisioning.txt) · [ARM64 报文回归](../build/voice-20261206-dci/ims-volte-restrictions-arm64.txt) · [Qualcomm IDL 字段宽度定义](https://github.com/qualcomm/qmi-framework/blob/main/include/qmi_idl_lib_internal.h)

将新版探针打包到同一条数据线临时启动流程，构建编号 `phb110-voice-ram-20261206T011120Z`，192 MiB 镜像 SHA-256 为 `6583455b9fc407ce6873c658f9df881e66c970ed43e10f25e8bb19853725208a`。AVB 校验与 Windows 回读通过。ARM64 QEMU 复验错误标记拒绝、匹配根只读挂载、六个通话模块及观察服务文件。模拟环境读取覆盖层里的新版 IMS 探针，摘要与源码一致。两轮六份模拟磁盘的数据区间和内容摘要一致。[启动镜像](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T011120Z/boot-voice-ram.img) · [产物校验](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T011120Z/SHA256SUMS) · [QEMU 复验](../build/voice-20261206-dci/voice-ram/voice-ram-restrictions-qemu.log)

### 12 月 6 日运行中实机身份复核

通过固定主机密钥的 USB SSH 复核 Salami 内置 Ubuntu `7.3.5-salami-phosh-adsp`。运行内核未启用 `CONFIG_BOOT_CONFIG`，`/proc/bootconfig` 不存在。命令行及设备树的 Android 启动属性也未暴露槽位或解锁状态。只读核对内部 Salami UFS 后，`modem_a` 有效镜像范围的 SHA-256 与已验证的 `PHB110_15.0.0.831(CN01)` 基带一致。`boot_a` 的 GPT 活动和成功标记已设，`boot_b` 未设活动并标记为不可启动。GPT 提供当前分区表的启动选择，仍需 Bootloader 核对本轮启动槽和解锁状态。本轮保持原系统运行，尚未执行新版 IMS 阻断查询。[运行内核属性](../build/voice-20261206-dci/voice-bootconfig-preflight.txt) · [GPT 和基带回读](../build/voice-20261206-dci/voice-boot-stock-preflight.txt) · [AOSP 启动槽字段](https://source.android.com/docs/core/ota/ab/ab_implement) · [Qualcomm GPT 槽位字段](https://github.com/linux-msm/qbootctl/blob/main/gpt-utils.h)

随后从已校验的 831 原厂 ABL 中确认有 `androidboot.slot_suffix`、`androidboot.vbmeta.device_state`、`androidboot.verifiedbootstate` 和 `oplusboot.verifiedbootstate` 标记。校验过的 `vendor_boot_a` 为 v4，含 85 字节静态 bootconfig，槽位和锁定字段由启动过程提供。通过固定主机密钥的 USB SSH 再核对同一次 Ubuntu 启动。运行中的命令行和设备树都未检出这些字段，EFI 变量、pstore 和厂商启动日志入口也不可用。当前仍需从 Bootloader 直接复核槽位和解锁状态。此轮只执行启动身份预检。[原厂启动包字段](../build/voice-20261206-dci/stock-boot-identity-audit.txt) · [实机接口检查](../build/voice-20261206-dci/read-oplus-boot-handoff-live.txt) · [AOSP bootconfig](https://source.android.com/docs/core/architecture/bootloader/implementing-bootconfig#bootloader_changes)

新版开机观察镜像通过 QEMU 后，电脑再次枚举到 Salami USB 网络设备。配对的 SSH 主机密钥验证通过，手机报告 `OnePlus 11 (salami)` 和原系统内核 `7.3.5-salami-phosh-adsp`。当前 `/proc/bootconfig`、内核命令行和设备树仍无法重新读取槽位和解锁状态。新版试机在 Bootloader 直接核对后再进行，现场需能听音并在启动卡住时按键恢复。本次连接仅复核运行身份。[预检脚本](../build/voice-20261206-dci/read-boot-identity.py)

无人值守试机预检通过 USB 复核了同一运行内核和 `/dev/sda14` 上的 ext4 根。现有 Ubuntu 未枚举 `MultiMedia5` 播放和 `MultiMedia6` 录音的通话 PCM，USB SSH 账号的 `sudo -n -l` 要求密码。内核已启用 `KEXEC` 和 `KEXEC_FILE`，用户空间未安装 `kexec`，`/sys/class/watchdog` 未枚举可用于恢复的看门狗。当前缺少已验证的远程启动与恢复路径。这轮仅查询运行状态。

发现并实测了通过已登录 Ubuntu 桌面远程进入 Fastboot 的路径。普通 USB SSH 会话的 `CanReboot` 和 `CanRebootParameter` 返回 `challenge`，由同一手机用户的 systemd 用户管理器发起查询时，两项均返回 `yes`。在当前本地桌面已登录的情况下，通过该授权会话设置 `bootloader` 重启参数并请求正常重启。电脑随后枚举到 Android Bootloader Interface，序列号与本机 PHB110 的原厂备份记录相同，返回 `kalama`、已解锁、A 槽已标记成功且可启动、`is-userspace=no`。正常重启回原 Ubuntu 后，实际基带使用 `qcom/sm8550/oneplus/salami/modem.mdt` 并处于运行态，已安装固件的 40 个 SHA-256 摘要与 `PHB110_15.0.0.831(CN01)` 清单相同。回到原 Ubuntu 后活动座席为 `_greetd` 登录界面，再用该路径需要登录手机桌面一次。此轮完成 Fastboot 和原系统往返及底包核对，通话候选尚未上机。[原厂固件校验清单](../build/userdata-cos15-mobile-20261205/COS15-MODEM-SHA256SUMS)

### 12 月 6 日通话临时镜像首次真机验证

北京时间 11:48，使用固定主机密钥的 USB SSH 取得管理员授权并正常重启至原生 Bootloader Fastboot。再次核对同一 PHB110、已解锁且可启动的 A 槽，以及上轮逐文件验证的 `PHB110_15.0.0.831(CN01)` 基带。通过 `fastboot boot` 启动校验通过的 `phb110-voice-ram-20261206T011120Z`。USB SSH 回连并读取试机标记，运行内核为 `7.3.5-salami-phosh-adsp-voice`。六块内置盘和 `userdata` 的 ext4 下层均通过只读检查。ALSA 枚举到 `MultiMedia5 Playback` 和 `MultiMedia6 Capture`。本轮未刷写或换槽。[Fastboot 日志](../build/voice-20261206-dci/voice-ram/field-boot-20261206T034823Z/fastboot-boot.txt) · [真机快照](../build/voice-20261206-dci/voice-ram/field-boot-20261206T034823Z/trial-first-snapshot.txt)

第 42 至 83 秒的 IMSA 观察窗口内，IMS 始终未注册，IMS 数据会话未建立。IMS、语音、短信和移动数据开关均为开启，VoLTE 本地网及漫游限制位均为清零。快照中 81voltd 为 `inactive`，日志中只有 IMSA 观察服务的记录，本轮无法判断冷启动时基带是否会发送 DCM `0x0020`。下一版由临时观察单元拉起 81voltd，保留配套的 Salami 就绪条件，并输出 systemd 单元状态。听筒和麦克风的实际回环、电话接通及双向听音仍待验证。[真机 IMS 日志](../build/voice-20261206-dci/voice-ram/field-boot-20261206T034823Z/trial-journal.txt)

试机期间确认 180 秒返回定时器处于活动状态。到期后手机黑屏，USB 网络仍能回应 ICMP，但 SSH 和维护端口拒绝连接，NCM 未重新枚举。机主用按键强制关机并重新开机后，电脑于 12:00:37 再次枚举 NCM，12:01 通过固定主机密钥的 USB SSH 确认原内核 `7.3.5-salami-phosh-adsp`、内置 `/dev/sda14` ext4 根、原构建编号及临时标记已消失。ModemManager 和 rmtfs 均处于运行态，已枚举 Qualcomm 基带。原系统的 81voltd 单元为 `disabled`、`inactive`，ModemManager 没有拉起该服务的依赖。下一次真机试机仍需验证定时器到期后能否回到原系统。[回连和服务记录](../build/voice-20261206-dci/voice-ram/field-boot-20261206T034823Z/return-check.txt)

新版 `phb110-voice-ram-20261206T035440Z` 的镜像通过 AVB 校验，Windows 回读 SHA-256 为 `2ce2282badca9a7f796d720745712697b9268bc0ba02f3ed2b3ec1d62db6a0b6`。ARM64 QEMU 移除测试目标直接启动 81voltd 的链接，由镜像内观察单元拉起 DCM 服务夹具。串口确认服务 770 发布，观察服务完成 IMS 查询。第 192.62 秒执行重启，六份模拟盘的摘要一致。新版 IMS 与重启路径仍待真机复验。[QEMU 回归](../build/voice-20261206-dci/voice-ram/voice-ram-dcm-autostart-verification.log) · [新版产物清单](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T035440Z/SHA256SUMS)

### 12 月 6 日修正版复测及定时返回准备

仍用已校验的 `phb110-voice-ram-20261206T035440Z`。返回动作通过 USB SSH 在试机的 `/run` 中安装，使用原有 180 秒定时器。执行复位前核对试机标记、tmpfs 与 overlay、ext4 下层及六块 UFS 盘只读，检查已挂载的常见写盘文件系统。保护条件通过时请求内核复位，任一条件不符时请求正常重启。ARM64 QEMU 缩短定时以加速复验，串口记录第 80.22 秒执行内核复位，六份模拟磁盘前后摘要一致。[实现](../build/voice-20261206-dci/voice-ram/field-return.sh) · [QEMU 复验](../build/voice-20261206-dci/voice-ram/field-timed-return-qemu.log) · [Linux SysRq 文档](https://docs.kernel.org/admin-guide/sysrq.html)

真机复核仍在运行已知的 A 槽内置 Ubuntu，使用 `PHB110_15.0.0.831(CN01)` 对应的 MPSS 固件。40 个已安装文件和试机镜像摘要均匹配。北京时间 12:30 从原 Ubuntu 请求正常重启进入 Fastboot 后，USB SSH 断开，电脑未枚举 Fastboot，USB 网卡仍保留原来的枚举时间。通过记录中已知的 Wi-Fi 端点尝试备用 SSH 也超时。此时尚未执行 `fastboot boot`，修正版的 81voltd、IMS、通话和实机定时返回均未运行。[运行基带预检](../build/voice-20261206-dci/voice-ram/field-retake-20261206T042336Z/stock-system-preflight.txt) · [回连记录](../build/voice-20261206-dci/voice-ram/field-retake-20261206T042336Z/entry-recovery.txt)

准备下一轮采集时，按 Ubuntu 81voltd 1.1.0 的实际日志区分 DCM 激活请求、等待 ModemManager 枚举、创建承载失败及连接失败。只输出已知错误类型，并记录 81voltd 的退出状态和重启次数。合成日志测试覆盖 `0x0020` 请求、等待及两类承载错误。复位前的挂载检查同时拒绝可写块设备和无法读取挂载清单的情况。ARM64 QEMU 再次在第 80.96 秒完成复位，六份模拟磁盘摘要一致。实机复查仍未枚举 Fastboot，USB NCM 未重新枚举，SSH 超时。[采集与保护条件检查](../build/voice-20261206-dci/voice-ram/field-retake-diagnostics-qa.txt) · [QEMU 复验](../build/voice-20261206-dci/voice-ram/field-timed-return-recheck-qemu.log)

机主恢复开机后，13:22 核对原系统及 40 个原厂基带文件。使用 systemd 的一次强制重启参数成功进入原生 Fastboot，确认解锁且 A 槽可启动，再临时启动同一修正版。81voltd 在第 55.36 秒发布 DCM 770，第 56.90 秒收到基带的 `0x0020`，在 ModemManager 创建 QRTR modem 前先排队。ModemManager 第 65.14 秒处于 `enabling`，第 65.16 秒取消 IMS 承载连接，第 65.21 秒才完成 LTE 本地网注册。普通 LTE 数据承载已连接，IPv6 IMS 承载仍断开，六次 IMS 查询均为未注册。第 92 秒后的本机回环打开两路 DSP 图，运行 8 秒后关闭 PCM 并恢复混音器。双方听音仍待实际通话验证。[真机 DCM 与音频](../build/voice-20261206-dci/voice-ram/field-retake-20261206T042336Z/live-radio.txt) · [完整承载错误](../build/voice-20261206-dci/voice-ram/field-retake-20261206T042336Z/ims-connect-error.txt)

试机通过 USB SSH 安装了 RAM 中的核验与复位动作。定时到期后，手机自动重启，13:26 通过固定 USB SSH 主机密钥确认原内核、内置 `/dev/sda14` ext4 根及原构建标记。ModemManager 和 rmtfs 均为活动，返回阶段无需现场按键或电脑代发 Fastboot 重启。下一轮配置让 81voltd 在同一个 QRTR modem 连续两次处于稳定驻网状态后再启动，以验证是否避开上述竞态。[回连记录](../build/voice-20261206-dci/voice-ram/field-retake-20261206T042336Z/return-check.txt)

### 12 月 6 日 IMS 驻网时序对照

构建 `phb110-voice-ram-20261206T052823Z` 通过 AVB 和 Windows SHA-256 核对。ARM64 QEMU 的 ModemManager 夹具依次模拟启用、注册、连接和稳定已连接。第 45.77 秒确认连续两次稳定注册，第 46.38 秒才发布模拟 DCM 服务。QEMU 在第 82.05 秒重启，六份模拟磁盘摘要一致。[QEMU 回归](../build/voice-20261206-dci/voice-ram/wait-lte-qemu.log)

13:32 在同一 PHB110 临时启动该构建。第 45 秒 81voltd 仍在执行 `ExecStartPre`。随后 systemd 报告预启动进程收到 `SIGTERM`，主进程未运行。第 99 秒确认 QRTR modem 已在 LTE 本地网注册，观察期间 DCM 770 未发布。此次需要进一步查明预启动进程为何被终止，不能从该轮判断等待驻网以后发布 DCM 的实机结果。本机双路 DSP 回环和定时自动返回原 Ubuntu 再次完成。[真机服务状态](../build/voice-20261206-dci/voice-ram/field-wait-lte-20261206T052823Z/wait-lte-failure.txt) · [真机观测](../build/voice-20261206-dci/voice-ram/field-wait-lte-20261206T052823Z/live-radio.txt) · [回连](../build/voice-20261206-dci/voice-ram/field-wait-lte-20261206T052823Z/return-check.txt)

下一项对照使用已在真机捕获 DCM 请求的原修正版。只在同轮日志出现 `0x0020` 和 `Core.Cancelled`、QRTR modem 已驻网、无通话且只有一条断开的 IPv6 `ims` 承载时，对相同承载重发一次连接。夹具通过对象选择、驻网与通话条件检查。13:37 再次核对 40 个已装原厂基带文件后，从内置 Ubuntu 请求重启进入 Fastboot，USB SSH 随后拒绝连接，75 秒内未出现 Fastboot。第三次临时镜像尚未传输，承载重试尚待真机。[重试夹具](../build/voice-20261206-dci/voice-ram/retry-cancelled-ims-qa.txt) · [原系统预检](../build/voice-20261206-dci/voice-ram/field-retry-cancelled-20261206/stock-system-preflight.txt) · [现场回连监测](../build/voice-20261206-dci/voice-ram/field-retry-cancelled-20261206/entry-recovery-monitor.txt)

### 12 月 6 日驻网后重连同一 IMS 承载的自启动试验

14:12 通过已配对的 USB SSH 重新核对 PHB110。手机已回到内置构建 `phb110-ubuntu-userdata-20261205T050700Z`，运行内核 `7.3.5-salami-phosh-adsp`，根为 `/dev/sda14`。运行基带的 40 个文件与 `PHB110_15.0.0.831(CN01)` 清单全部相符。此轮启动的 LTE 为本地网，只有普通 `ctnet` 承载，通话列表为空。普通用户能读到的上轮关机日志最后记录了向 systemd 请求重启至 Bootloader，卡住的原因仍未知。当前 Ubuntu 的内核命令行和设备树没有槽位及解锁状态，临时启动前需在 Fastboot 重新读取。[本轮预检](../build/voice-20261206-dci/voice-ram/field-registered-retry-20261206T060805Z/stock-system-preflight.txt)

随后通过手机普通用户的 QRTR 客户端回读主订阅。IMSA 为 `unregistered`，IMS 会话为 `inactive`，语音服务未报告。IMSS 的 IMS、语音、短信和移动数据四个开关均为开启，本地网与漫游 VoLTE 限制位均清零。USB SSH 会话对正常重启和设置重启参数的授权查询均返回 `challenge`。[内置系统 IMS 实测](../build/voice-20261206-dci/voice-ram/field-registered-retry-20261206T060805Z/installed-ims.txt)

新构建 `phb110-voice-ram-20261206T060805Z` 保留 DCM 的冷启动时序，将一次重连、日志采集和定时返回装入 RAM 镜像。收到本次 81voltd 进程的激活请求与 `Core.Cancelled` 后，若其间基带撤销了请求，跳过重连。只有 QRTR 基带已在本地网注册、通话列表为空且只存在一个断开的 IPv6 IMS 承载时，才在该对象上重连一次。采集记录请求中的 3GPP 配置编号、承载错误以及 IMSA 的会话与注册状态。Windows 回读的镜像 SHA-256 为 `12b08e7d1a1725699c876fa5d5e17a9c8d787374e2fd1c569815a2281b20d184`。[产物清单](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T060805Z/SHA256SUMS) · [重连入口](../build/voice-20261206-dci/voice-ram/retry-cancelled-ims.py)

ARM64 QEMU 以该镜像启动，通过 systemd 拉起采集单元。模拟基带先处于启用中，再进入本地网。第 62 秒采集单元对模拟 IMS 承载发出一次连接，记录了预设的前缀不可用错误。测试定时器触发后第 134 秒复位，六份模拟盘摘要均一致。独立夹具还验证了基带撤销请求、已有通话、承载不唯一及重复执行时的处理。手机上的重连结果、IMS 注册和实际呼叫仍待真机测试。[系统模拟日志](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T060805Z/field-retry-flow-qemu.txt) · [重连夹具](../build/voice-20261206-dci/voice-ram/verify-field-retry.py) · [配置编号解码夹具](../build/voice-20261206-dci/voice-ram/field-registered-retry-20261206T060805Z/dcm-profile-fixtures.txt)

### 12 月 6 日从 GNOME Calls 实拨本机号码

14:44 在内置 Ubuntu 上使用已登录的 GNOME Calls 拨打机主授权的本机手机号码。拨号前确认通话列表为空，PHB110 的基带正在运行，40 个固件文件与 COS15 `PHB110_15.0.0.831(CN01)` 一致。内核为 `7.3.5-salami-phosh-adsp`，Bootloader 最近一次在 13:32 实读为已解锁的 A 槽。本次 Ubuntu 没有导出当前槽位和解锁字段。[实机预检](../build/voice-20261206-dci/dial-self-20261206T064404Z/preflight.log)

GNOME Calls 接受拨号动作，ModemManager 创建了号码匹配的呼出对象。第 0.18 秒读到 `terminated`。拨号器记录的基带返回为 QMI 错误 `48 InvalidArgument`。本次未观察到振铃或已接通状态，随后通话列表为空。普通手机号码和此前的电信客服短号均出现同一个错误。第二个号码以首通接通为前提，尚未拨打。[通话状态](../build/voice-20261206-dci/dial-self-20261206T064404Z/call-states.log) · [基带返回](../build/voice-20261206-dci/dial-self-20261206T064404Z/dial-result.log)

临时构建 `phb110-voice-ram-20261206T064710Z` 使用同一个 GNOME Calls 入口，给所选号码的 QMI 请求设置 `VOICE_IP`、双向音频及零视频属性。测试时从标准输入将号码写入 RAM 中的私有文件。启动镜像 SHA-256 为 `d6e3f99fd94d4c553e1942283748d016bf7bac60e38177917893c9a74306a1b6`。ARM64 夹具通过请求编码、应答解析、国内号码与 `+86` 形式匹配、通话状态及音频对象选择。另一次 ARM64 QEMU 启动验证了私有文件权限和承载重试，第 132.51 秒触发回退，六份模拟盘的摘要均一致。实机基带对新请求的响应仍待测。[镜像清单](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T064710Z/SHA256SUMS) · [ARM64 拨号夹具](../build/voice-20261206-dci/mm-ims-dial-selected-20261206/arm64-abi-bus.log) · [系统回归](../build/voice-20261206-dci/mm-ims-dial-selected-20261206/full-qemu.log)

#### 真机 VoLTE 首次接通

14:56 内置 Ubuntu 接受了机主授权的正常 Bootloader 重启。USB SSH 关闭后，电脑在约两分钟后才枚举到 Fastboot。14:59 实读同一台 PHB110、Bootloader 已解锁、A 槽可启动且已标记成功，临时加载上述镜像。[Bootloader 核验](../build/voice-20261206-dci/voice-ram/field-selected-number-20261206T064710Z/fastboot-preflight.txt) · [临时启动](../build/voice-20261206-dci/voice-ram/field-selected-number-20261206T064710Z/fastboot-boot.txt)

冷启动第 44.28 秒，原厂基带请求 `ims`，3GPP 配置号为 2，3GPP2 配置号为 102。第 46.90 秒首次连接被 ModemManager 取消。LTE 本地网注册后，对基带分配的同一条 IPv6 IMS 承载重连一次，0.13 秒返回已连接。IMSA 随后从 `registering` 变为 `registered`，报告 `voice service: available` 和 `IMS data session: active`。[实机 IMS 时序](../build/voice-20261206-dci/voice-ram/field-selected-number-20261206T064710Z/live-radio.txt)

在这次注册期间，经标准 ModemManager Voice 接口实拨同一个本机号码。0.19 秒基带接受拨号，1.96 秒进入向外振铃，5.51 秒进入 `active`，保持约 8 秒后由本机挂断。测试工具随后清理已经消失的呼叫对象，返回 `NotFound`，发生在终止状态之后。本次确认运营商蜂窝呼出接通，接听方身份和双向听音尚待对端确认。15:03 自动回到原内置 Ubuntu，ModemManager 和 rmtfs 已恢复运行。[通话状态](../build/voice-20261206-dci/voice-ram/field-selected-number-20261206T064710Z/self-call-states.txt) · [原系统回连](../build/voice-20261206-dci/voice-ram/field-selected-number-20261206T064710Z/return-check.txt)

#### 内置 Ubuntu 实拨第二个号码

机主按键恢复后，重新核对内置 `phb110-ubuntu-userdata-20261205T050700Z`、`7.3.5-salami-phosh-adsp` 和原厂 COS15 基带。15:36 在当前启动中运行 `systemctl start 81voltd.service`。随后 IMSA 报告 `registered`、`voice service: available`、`IMS data session: active`。此次没有重启整机或基带，也没有给内置系统替换 ModemManager。[现场服务操作](../build/voice-20261206-dci/live-second-20261206/stock-81voltd-start.txt) · [基带回读](../build/voice-20261206-dci/live-second-20261206/stock-ims-state.txt)

15:37 经内置 Ubuntu 的 ModemManager `1.25.95-1ubuntu1` 标准 Voice 接口实拨第二个授权手机号码。第 0.20 秒接受请求，第 1.46 秒振铃，第 11.06 秒进入 `active`，第 26.70 秒结束，接通时长约 15.6 秒。机主确认对端接通，当时未试说话或听音。该内核未枚举专用的 `MultiMedia5 Playback` 和 `MultiMedia6 Capture`。通话结束后列表为空，普通数据和 IPv6 IMS 承载均已连接，81voltd 保持运行，其开机启用状态为 `disabled`。[第二通状态](../build/voice-20261206-dci/live-second-20261206/stock-second-call.txt) · [通话结束复核](../build/voice-20261206-dci/live-second-20261206/after-second.txt)

#### 内置 Ubuntu 拨打 10000 的下行声音

15:51 在同一启动中拨打中国电信 `10000`。拨号前通过机身扬声器交替播放 960 Hz、1560 Hz、960 Hz、1560 Hz。内置麦克风按序录回四段音调。客服在 1.08 秒开始振铃，1.96 秒接通。接通后用同一麦克风实录 15.06 秒，86 次采样全部显示麦克风运行，两只功放及两路普通播放 PCM 在 86 次采样中均未开启。接通前与通话中的 50 毫秒音量窗口第 90 百分位分别为 −27.7 和 −28.4 dBFS。此次内置系统没有从扬声器播出可辨认的客服语音。该测量覆盖手机外放，上行声音和基带收到的媒体包仍待单独验证。挂断后再次读到通话列表为空、麦克风已关闭。[内置音频设备](../build/voice-20261206-dci/live-second-20261206/hotline-audio-inventory.txt) · [校准与客服实拨](../build/voice-20261206-dci/live-second-20261206/hotline-downlink-field.txt) · [挂机后状态](../build/voice-20261206-dci/voice-ram/field-hotline-audio-20261206/stock-system-preflight.txt)

#### 临时通话镜像的接通事件与声卡启停

首次拨打本机号码时，基带报告接通，临时系统的音频监听日志只记录了启动。核对手机所用 Ubuntu ModemManager 1.25.95 的源码，通话对象单独导出，调制解调器通过 `Modem.Voice.CallAdded` 和 `CallDeleted` 通知通话列表变化。旧监听器订阅了根对象的 `InterfacesAdded`，漏掉了这次呼叫。修正后，通过 `Voice.Calls` 接手启动时已存在的呼叫，再按号码、方向和接通状态打开 `Voice1`。挂起、挂断或服务退出都会关闭音频。[旧镜像的实际呼叫](#真机-volte-首次接通) · [Ubuntu 源码位置](../build/voice-20261206-dci/mm-call-audio-signals-20261206/ubuntu-call-signals.txt) · [ModemManager Voice 接口](https://www.freedesktop.org/software/ModemManager/api/latest/gdbus-org.freedesktop.ModemManager1.Modem.Voice.html) · [修正后的监听器](../scripts/observe-salami-outgoing-call.py)

ARM64 上用独立 D-Bus 先复现旧监听器漏接，再用同一组信号验证指定外拨、属性迟到、启动时已接通、挂断和服务退出。新临时构建 `phb110-voice-ram-20261206T084037Z` 的启动镜像 SHA-256 为 `809a840bd1aeee1fbbd680ce672cc592bb1776a24f75199aa51b53029f7c1902`。整机 QEMU 从启动后的根目录校验了监听器摘要，也验证了六个通话模块、只读底层、错误根拒绝、IMS 单次重试和定时回退。三次模拟启动前后六个测试盘的摘要均一致。随后使用这一构建进行了以下真机复测。[ARM64 D-Bus 回归](../build/voice-20261206-dci/mm-call-audio-signals-20261206/arm64-call-signals.txt) · [镜像摘要](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T084037Z/SHA256SUMS) · [只读根和驱动](../build/voice-20261206-dci/mm-call-audio-signals-20261206/readonly-qemu.txt) · [系统内摘要与回退](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T084037Z/field-retry-flow-qemu.txt)

17:00 由 Fastboot 临时启动上述镜像，已核对解锁状态、可启动 A 槽、固件及六个只读盘。第 63 秒确认电信 IMS 语音注册。17:03 实拨 `10000`，0.92 秒振铃，2.53 秒接通。新的监听器识别了这通外拨，读到了 `active`，并成功准备 DSP 播放通道。准备录音方向时，内核报告 VCPM 校准表注册返回错误 2，设置媒体格式返回 `-22`。音频程序随即关闭两路并恢复混音器。接通的 15.19 秒里共有 85 次采样，两只功放均未开启。普通播放和机身录音的校准未录回音调，单凭这段安静录音无法判断运营商是否送达语音。挂断后通话列表为空，定时器自动恢复内置 Ubuntu，随后重新启动 81voltd 并回读到 IMS 语音可用。[客服拨号和监听器](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/downlink-active/hotline-audio.txt) · [通话瞬间的内核日志](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/downlink-active/voice-pcms-and-kernel.txt) · [恢复内置语音](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/stock-ims-after-audio.txt)

该版本驱动在准备阶段启动前端 DSP 图，连接扬声器的 LPASS 后端直到 ALSA 发送 `START` 才启动。为单独测量下行，`voice-audio --active-call <通话对象> --downlink-only` 只打开接听方向，准备完成后选择播放声道并显式启动 PCM。ARM64 的同版 libasound 使用空设备从 `PREPARED` 进入 `RUNNING`，测试没有写入播放样本。夹具覆盖了挂机、启动失败和混音器恢复。[现场助手](../scripts/salami-voice-audio.py) · [LPASS 后端实现](../build/voice-20261205/donor/q6apm-lpass-dais.c) · [ARM64 回归](../build/voice-20261206-dci/mm-call-audio-signals-20261206/receive-only-arm64.txt)

17:16 再拨 `10000`，只打开接听方向并显式发送 `START`。2.52 秒接通，15.10 秒的 85 次采样中，专用播放 PCM 和两只功放均有 84 次处于活动状态。机身麦克风未能录回四段校准音，留存的 12 秒通话样本全为数字零。17:22 按机主要求复拨，这次关闭了本地测试音。1.80 秒接通并保持 25.00 秒，141 次采样中通话播放和两只功放各有 140 次活动。机主反馈没有听到明确的人声。两次均已挂断并自动返回内置系统。单独启动接收方向已验证到声卡和功放，客服下行仍未通过听音验收。[单向播放实测](../build/voice-20261206-dci/voice-ram/field-hotline-rx-start-20261206/hotline-audio.txt) · [样本数值](../build/voice-20261206-dci/voice-ram/field-hotline-rx-start-20261206/clip-measurement.txt) · [现场听音复拨](../build/voice-20261206-dci/voice-ram/field-hotline-owner-listen-20261206/hotline-audio.txt)

内置 Ubuntu 于 17:30 单独播放了 960/1560 Hz 交替的测试音。机主回报听到“噔噔～噔噔”。当时通话列表为空。登录界面的 PipeWire 确认输出和输入均未静音，第一支麦克风采集到非零样本，但频率检测没有识别出四段音调；切换到第二支麦克风期间出现下述系统停顿。[本地播放与录音检查](../build/voice-20261206-dci/mm-call-audio-signals-20261206/stock-local-audio.txt)

#### 临时镜像听清电信客服播报

17:39 在解锁的 PHB110、A 槽和 `PHB110_15.0.0.831(CN01)` 底包上，使用 `fastboot boot` 临时启动 `phb110-voice-ram-20261206T092836Z`。启动镜像 SHA-256 为 `aae47f34cb3d6d37882082977075bfdf53fdae8689a7209e8e5d0422693f4403`。开机后核对了六个只读 UFS 盘、基带固件、通话校准和 180 秒回退定时器。候选驱动允许语音发送方向的可选日志模块拒绝配置时继续，仍传播音频主通路上的错误。本次实机日志没有出现该可选分支的警告。ARM64 全系统模拟已校验候选模块、启动条件和自动回退。[镜像与摘要](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T092836Z/SHA256SUMS) · [驱动变更](../patches/salami-voice-tx-logging.patch) · [QEMU 回归](../build/voice-20261206-dci/mm-call-audio-signals-20261206/duplex-field-return-qemu.txt)

17:40 电信 IMS 注册后，使用 ModemManager 的 Voice 接口拨 `10000`。0.90 秒振铃，2.44 秒接通。监听器打开 `Voice1`，先准备两路 DSP 图，再显式启动播放和采集，现场测试程序随后选通右扬声器。接通至挂机为 25.13 秒。189 次采样中，两路通话 PCM 各有 187 次为 `RUNNING`，上下两只功放也各有 187 次上电。整通关闭了普通媒体录放，未播放本地测试音。机主现场确认“能听清客服说话”。这次验收通过了客服到一加外放的下行语音，未测对端能否听清机身麦克风。挂断后通话列表为空，两路 PCM 已关闭，混音器已恢复。[拨号、双通道及功放记录](../build/voice-20261206-dci/voice-ram/field-hotline-duplex-20261206/hotline-audio.txt) · [通话时的内核日志](../build/voice-20261206-dci/voice-ram/field-hotline-duplex-20261206/dsp-call-kernel.txt)

17:43 自动回到 A 槽内置 Ubuntu，根为 `/dev/sda14`。17:44 核对 40 个 COS15 基带文件和只读原厂分区，恢复本次开机的 81voltd，回读 IMS 已注册、语音可用、数据会话活动、通话列表为空。内置系统沿用原内核和声卡配置。[自动返回](../build/voice-20261206-dci/voice-ram/field-hotline-duplex-20261206/return-check.txt) · [内置 IMS 恢复](../build/voice-20261206-dci/voice-ram/field-hotline-duplex-20261206/stock-ims-after-audio.txt)

18:18 再次只读检查，内置 Ubuntu 已连续运行约 35 分钟，基带仍报告 IMS 已注册、WWAN 语音可用，通话列表为空。[待机后复查](../build/voice-20261206-dci/normal-duplex-20261206/stock-idle-ims.txt)

随后将现场脚本的右扬声器选通顺序并入 `voice-audio --follow-call`。两路启动后由助手选通右声道，收到挂机信号时依次关闭通话 PCM 并恢复混音器。ARM64 libasound 确认两路均能从 `PREPARED` 进入 `RUNNING`，测试未写入播放样本。独立 D-Bus 测试覆盖了接通、挂起、恢复、挂机和服务退出。[通话助手](../scripts/salami-voice-audio.py) · [PCM 与混音器回归](../build/voice-20261206-dci/normal-duplex-20261206/call-audio-lifecycle.txt) · [ARM64 ALSA](../build/voice-20261206-dci/normal-duplex-20261206/arm64-alsa.txt) · [ARM64 D-Bus](../build/voice-20261206-dci/normal-duplex-20261206/arm64-call-notifications.txt)

#### 正式 Phosh 构建的通话复验

由 `SALAMI_VOICE_AUDIO=1 scripts/build.sh phosh` 重建 `phosh-adsp-voice-f0dde104-20261206T094955Z`，使用 Ubuntu 签名软件源的 ModemManager `1.25.95-1ubuntu1`。外置启动镜像的 SHA-256 为 `534552f41750376e0eef7521c21807480ff51a8e74cf08a2077ea277491b99e6`。`verify-phosh.sh` 在 ARM64 QEMU 上验证了专用声卡模块、校准文件、通话助手和正确外置根的启动，也验证了错误总线和缺少标记的根分区会被拒绝。另从交付的根文件系统归档取出实际驱动、通话助手和 ModemManager，与只读真机试验使用的三个文件逐一比对了 SHA-256。[构建产物清单](../build/voice-20261206-dci/normal-duplex-20261206/SHA256SUMS) · [整机 QEMU](../build/voice-20261206-dci/normal-duplex-20261206/verify.log) · [驱动和通话助手摘要](../build/voice-20261206-dci/normal-duplex-20261206/published-voice.sha256) · [ModemManager 摘要](../build/voice-20261206-dci/normal-duplex-20261206/published-modem.sha256)

18:58 在同一台已解锁、A 槽可启动的 PHB110 上临时启动 `phb110-voice-ram-20261206T105222Z`，镜像 SHA-256 为 `2320ea2e8b97afe46a2405256dd1a35a5501026f81fb0a2c6dd3c61fefa48119`。手机回读的驱动、助手和 ModemManager 均与正式构建一致，六个 UFS 盘均为只读。第 56 秒电信 IMS 语音已注册。18:59 用发行版默认拨号参数实拨 `10000`，0.78 秒振铃，2.29 秒接通，保持约 25 秒。正式版 `voice-audio --follow-call` 自行识别这通电话、启动播放和采集并选通右扬声器。测量程序只回读开关，193 次采样中两路通话 PCM 和上下功放各有 190 次处于活动状态。普通媒体录放全程关闭。挂机后通话列表为空，助手关闭两路 PCM 并恢复了混音器。[正式组件实拨及功放记录](../build/voice-20261206-dci/voice-ram/field-hotline-published-20261206/hotline-audio.txt) · [临时镜像摘要](../build/voice-20261206-dci/voice-ram/phb110-voice-ram-20261206T105222Z/SHA256SUMS) · [只读底层与自动回退模拟](../build/voice-20261206-dci/normal-duplex-20261206/ram-return-qemu.log)

19:02 自动返回 A 槽内置 Ubuntu。SSH 回读内核 `7.3.5-salami-phosh-adsp`、根 `/dev/sda14` 及内置构建号；恢复本次开机的 81voltd 后，IMS 回报已注册、WWAN 语音可用、数据会话活动，通话列表为空。整轮同端口采样 331 次，最大间隔 1.666 秒，记录到 Linux USB 和 Fastboot。[内置系统回读](../build/voice-20261206-dci/voice-ram/field-hotline-published-20261206/return-check.txt) · [IMS 和通话状态](../build/voice-20261206-dci/voice-ram/field-hotline-published-20261206/stock-ims-after-audio.txt) · [USB 模式](../build/voice-20261206-dci/voice-ram/field-hotline-published-20261206/usb-entry.txt)

#### 实拨第二台手机检查语音上行

19:33 在同一台 PHB110、COS15 底包和只读临时镜像 `phb110-voice-ram-20261206T105222Z` 上，核对正式构建中的驱动、通话助手、ModemManager 及电信 IMS 注册后，拨打机主指定的第二台手机。2.08 秒振铃，15.88 秒接通。测试在接通并读到两路专用 PCM 正常运行后，通过一加的普通扬声器播放一段含四个随机数字的中文语音。播放进程正常退出，87 次采样中两路专用 PCM 和上下功放各有 83 次活动。源文件长 14.12 秒，监测仅一次同时采到普通播放 PCM、通话 PCM 和两只功放均活动，未取得接听端录音。电脑备用播报因输出设备编号变化未启动。此次上行听辨单独以接听端反馈验收。19:35 已自动返回内置 A 槽，电信 IMS 已注册、语音可用、通话列表为空。[拨号和机身播放](../build/voice-20261206-dci/voice-ram/field-peer-duplex-20261206/hotline-audio.txt) · [电脑到机身麦克风的校准](../build/voice-20261206-dci/voice-ram/field-peer-duplex-20261206/microphone-calibration.txt) · [内置系统恢复](../build/voice-20261206-dci/voice-ram/field-peer-duplex-20261206/stock-ims-after-audio.txt)

机主随后确认，接听手机在这通电话中全程无声。这次上行听音未通过。下一轮需要同时验证音源、实际收音以及对端听辨。

#### 比较麦克风增益并复拨对端

19:59 在相同 COS15 底包和只读临时镜像上，机身按 655、1127、817、1459 Hz 的次序发声。普通录音 PCM 的两路麦克风都录到了四个音，机主也听到了机身的校准音。当时电信普通数据已连接，IPv6 IMS 承载在首次连接时被取消，重试后仍未注册，这次没有拨号。测试后自动回到内置 A 槽。[两路录音测量](../build/voice-20261206-dci/voice-ram/field-peer-uplink-retry-20261206/ram-acoustic.txt) · [IMS 承载](../build/voice-20261206-dci/voice-ram/field-peer-uplink-retry-20261206/radio-at-window.txt) · [回到内置系统](../build/voice-20261206-dci/voice-ram/field-peer-uplink-retry-20261206/return-check.txt)

20:11 从同一份镜像复测。原设置下第二路有 37.79% 的录音样本达到削顶阈值。按本机原厂通话配置将两路 ADC 增益设为 6、两路 TX 数字增益设为 84 后，两路均完整识别四个音，削顶样本均为零，峰值分别为 2932 和 2786（16 位有符号 PCM）。随后实拨第二台手机，1.91 秒振铃，7.34 秒接通。接通后机身完整播放 670158 帧中文口播，历时 14.13 秒。107 次同时采到普通播放、通话收发和两只功放活动。通话中另行读到 ADC1、ADC4 和 TX DMA 均已上电。挂机后通话列表为空。[增益前后测量](../build/voice-20261206-dci/voice-ram/field-peer-uplink-balanced-20261206/ram-acoustic.txt) · [实拨与口播](../build/voice-20261206-dci/voice-ram/field-peer-uplink-balanced-20261206/hotline-audio.txt) · [通话中硬件路由](../build/voice-20261206-dci/voice-ram/field-peer-uplink-balanced-20261206/call-tx-route.txt)

机主确认，尾号 5816 的听筒在这通电话里全程无声。20:13 自动回到内置 Ubuntu。开机后再次核对电信 IMS 注册和语音可用。第二次测试排除了口播提前结束和普通录音削顶这两个问题，机身自身扬声器、通话时的 DSP 语音处理和实际到达接听端的信号仍需分段定位。[内置系统回连](../build/voice-20261206-dci/voice-ram/field-peer-uplink-balanced-20261206/return-check.txt) · [开机后 IMS](../build/voice-20261206-dci/voice-ram/field-peer-uplink-source-20261206/stock-system-preflight.txt)

#### 通话中的 DSP 校准回执

20:57 从已恢复的内置 Ubuntu 重新进入 Fastboot，临时启动 `phb110-voice-ram-20261206T122459Z`。它沿用正式构建的通话助手及发行版 ModemManager，单独编译同版模块以打开 VCPM 调试日志。镜像通过了 ARM64 QEMU 的六盘只读、音频模块加载和定时回退验证。实机本地回环时，DSP 接受 `0x400c`、`0x400d` 两张发送端校准表，结束时确认注销两张表。20:59 拨电信 `10000`，2.34 秒进入接通状态，两路通话 PCM 活动。两张表在实际 `Voice1` 会话中再次收到状态为 0 的注册回执。25 秒后挂机，通话列表为空，21:01 自动回到内置 Ubuntu。[镜像验证](../build/voice-20261206-dci/voice-ram/field-peer-uplink-source-20261206/diagnostic-qemu-overlay.log) · [回环和回执](../build/voice-20261206-dci/voice-ram/field-peer-uplink-source-20261206/vcpm-live.txt) · [真实通话校准](../build/voice-20261206-dci/voice-ram/field-peer-uplink-source-20261206/vcpm-carrier.txt) · [回退](../build/voice-20261206-dci/voice-ram/field-peer-uplink-source-20261206/return-check.txt)

测试不同的电脑播放端点时，一加两路麦克风都没有录到校准序列，未拨第二台手机。后续在 Windows 查到 Realtek 扬声器音量为 67% 且处于静音。接听端仍需以经过校准的独立声源或现场人声验证。[独立音源录音测量](../build/voice-20261206-dci/voice-ram/field-peer-uplink-source-20261206/ram-acoustic.txt) · [端点播放时序](../build/voice-20261206-dci/voice-ram/field-peer-uplink-source-20261206/external-source-playback.txt)

#### 重启停顿时区分 Linux USB 和 Qualcomm 9008

21:03 再次从内置 Ubuntu 切换 Fastboot 时，切换控制台前对根文件系统的同步成功，停止三个服务后的同步停住。USB 链路仍有 IPv4 回包，SSH、维护页和 Fastboot 均不可用。连续两段 USB 采样只看到 Linux NCM 设备 `1d6b:0104`。电脑侧已验证能在播放时解除 Realtek 静音并恢复原设置，独立声源复测仍在等待设备恢复。[重启步骤](../build/voice-20261206-dci/voice-ram/field-peer-uplink-natural-20261206/console-entry.txt) · [USB 采样](../build/voice-20261206-dci/voice-ram/field-peer-uplink-natural-20261206/usb-recovery-watch.txt) · [备用入口](../build/voice-20261206-dci/voice-ram/field-peer-uplink-natural-20261206/recovery-control.txt) · [播放端点复核](../build/voice-20261206-dci/voice-ram/field-peer-uplink-natural-20261206/endpoint-reversible-check.txt)

第二通试机前，内置 Ubuntu 在 15:04:36 接受了进入 Bootloader 的正常重启请求。五分钟后 USB NCM 仍回应 ICMP，SSH 和维护端口均不可用，电脑未枚举到 Fastboot。Windows 即插即用记录中，上一次正常切换留下了 Linux USB `1d6b:0104` 和 Fastboot `18d1:d00d`。这次停顿期间没有 `05c6:9008` 记录。机主手动重启后恢复内置 Ubuntu，两处 pstore 均无崩溃文件。历史事件和间隔采样无法排除短暂的模式切换，也没有定位具体卡住的驱动。[Windows 事件](../build/voice-20261206-dci/voice-ram/field-second-20261206T0703Z/usb-pnp-history.txt) · [运行状态](../build/voice-20261206-dci/voice-ram/field-second-20261206T0703Z/reboot-observations.txt) · [上次关机日志](../build/voice-20261206-dci/voice-ram/field-second-20261206T0703Z/prev-shutdown-journal.txt) · [Qualcomm 文档中的 EDL 身份](https://github.com/qualcomm-linux/meta-qcom/blob/master/docs/flashing.md)

Windows 侧可在正常运行时启动 `scripts/watch-salami-usb.ps1 -Seconds 300 -OutputPath <新日志路径>`。工具跟踪手机所在的物理 USB 端口，记录拔出、重新枚举、USB 产品 ID 和最大采样间隔。夹具覆盖 Linux USB、Fastboot、9008 及其他物理端口的干扰。实机首次软件重启在发令 90 秒后才释放 Linux USB，现场重试入口已将 Fastboot 等待从 75 秒延长到 4 分钟。[监测脚本](../scripts/watch-salami-usb.ps1) · [分类夹具结果](../build/voice-20261206-dci/voice-ram/field-second-20261206T0703Z/usb-fixture.txt)

15:18 复测前确认通话列表为空，正常停止 ModemManager 并同步文件系统，再请求单次 `systemctl --force --reboot-argument=bootloader reboot`。259 秒后，USB 仍可 ping 通，SSH 不可用，Fastboot 为零。15:17:25 至 15:24:26 对同一物理端口采样 432 次，最大间隔 1.20 秒，每次都看见 `1d6b:0104`。这次停顿发生在 Linux USB 仍在线的阶段。预先停止电话服务和同步文件未能避免复现。[重启请求](../build/voice-20261206-dci/voice-ram/field-second-20261206T0703Z/synced-bootloader-reboot.log) · [同端口采样](../build/voice-20261206-dci/voice-ram/field-second-20261206T0703Z/physical-port-modes.txt)

15:59 机主要求从电脑进入 Fastboot。确认通话列表为空、麦克风已关闭后，保持 USB SSH，依次正常停止 `greetd.service`、`81voltd.service` 和 `ModemManager.service`，三项分别在 0、1、1 秒后回报 `inactive`。同步文件系统后执行 `systemctl --no-block --reboot-argument=bootloader reboot`。15:59:54 观察到 Linux USB 断开，15:59:59 枚举到 Fastboot。电脑核对同机、已解锁 A 槽和镜像摘要后执行 `fastboot boot`。三分钟到时临时系统自动复位，16:04 复核内置 Ubuntu、ModemManager 和 rmtfs 均恢复。本次远程往返全程无需按键。三个服务同时改变了关机前的状态，具体影响因素仍待区分。[关停顺序](../build/voice-20261206-dci/voice-ram/field-hotline-audio-20261206/remote-staged-bootloader.txt) · [同一 USB 端口](../build/voice-20261206-dci/voice-ram/field-hotline-audio-20261206/usb-port-transitions.txt) · [自动回到内置 Ubuntu](../build/voice-20261206-dci/voice-ram/field-hotline-audio-20261206/return-check.txt)

这次临时系统已枚举专用的通话播放和录音 PCM。基带请求了 IPv6 `IMS` 承载，LTE 尚未完成本地网注册，首个承载连接被取消。第 139 秒通过标准接口请求归属网注册，24 秒内未收到完成应答，最后一次快照仍为未注册。此次临时启动没有发起客服电话。[基带时序](../build/voice-20261206-dci/voice-ram/field-hotline-audio-20261206/live-radio.txt) · [归属网注册结果](../build/voice-20261206-dci/voice-ram/field-hotline-audio-20261206/home-registration.txt)

16:06 在内置 Ubuntu 已驻本地网、信号质量读数为 99 时重复同一关停顺序。这次在请求停止 `greetd.service` 后查询单元状态即超时，恢复服务的请求返回 `Transport endpoint is not connected`。脚本在请求重启前退出。15:59 的成功顺序在这次开机未能重复。16:06:35 至 16:11:56，同一端口的 331 次采样均见 `1d6b:0104`，最大间隔 1.34 秒。USB 网卡可 ping，SSH 完成密钥验证，随后未能建立执行命令的会话。SFTP 和维护 HTTP 均未能接管，电脑上只枚举到 USB NCM 接口。这次将失联时间缩小到了用户空间停止登录服务期间，具体故障仍待查。[本轮关停](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/staged-bootloader.txt) · [同端口采样](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/usb-port-transitions.txt) · [SSH 建连阶段](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/ssh-stage.txt) · [USB 接口](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/recovery-usb-interfaces.txt)

失联期间一个已认证的 SSH 会话延迟返回了 `/proc` 数据。内核运行至 788.87 秒时，可用内存为 14,007,636 KiB，待写页为 212 KiB。PID 1、`jbd2/sda14-8`、两个 `flush-8:0` 工作线程、`ufs_clk_gating_0`、多个电源管理线程以及 Phoc 均处于不可中断等待 `D`，根文件系统仍以读写方式挂载。此时尚未取得这些线程的内核调用栈，不能据此确定最先阻塞的驱动。[内核和进程快照](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/kernel-pressure.txt)

16:27 机主强制重启后，USB SSH 回读到内置内核、69.52 秒运行时间、可响应的 PID 1 和活动的 UFS 控制器。16:28 重新核对 40 个 COS15 基带文件与原厂只读分区，通过 `/sys` 确认根盘所在 UFS 控制器处于活动状态。在此次开机中临时保持该控制器供电、关闭其时钟门控，保留运行中的登录服务，完成同步后请求正常重启进入 Bootloader。系统接受了请求。16:26:53 至 16:31:08 的 265 次同端口采样都只见 `1d6b:0104`，最大间隔 1.283 秒。16:33:47 仍无 Fastboot，网卡仍能回应 ping。随后 SSH 端口一度重新接受 TCP 连接，但握手超时或连接被关闭。此次调整未使远程重启稳定进入 Bootloader，存储及电源管理线程的阻塞原因尚待调用栈确认。现场进入 PHB110 的 Fastboot 可从关机状态同时按住音量上、音量下和电源键。[恢复后的开机状态](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/owner-reboot-connected.txt) · [UFS 策略和重启请求](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/owner-reboot-guarded-entry.txt) · [USB 采样](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/owner-reboot-modes.txt) · [五分钟后复查](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/guarded-entry-host.txt) · [后续 SSH 结果](../build/voice-20261206-dci/voice-ram/field-hotline-audio-retry-20261206/late-ssh-state.txt) · [LineageOS 机型按键说明](https://github.com/LineageOS/lineage_wiki/blob/main/_data/devices/salami.yml#L18)

17:14 和 17:20 两次均在登录界面运行时从电脑调用 `login1.Seat.SwitchTo(1)`，回读当前终端由 `tty7` 变为 `tty1`，再依次正常停止 greetd、81voltd 和 ModemManager。两次都完成了文件系统同步，正常进入 Fastboot，临时启动后又自动回到内置 Ubuntu。两次均无需机主按键。可用仓库脚本复现这组条件；在请求重启前失败时，它会尝试恢复原先运行的服务和图形终端。[远程入口](../scripts/enter-salami-fastboot.sh) · [首次终端切换与关停](../build/voice-20261206-dci/voice-ram/field-hotline-rx-start-20261206/console-entry.txt) · [首次 USB 往返](../build/voice-20261206-dci/voice-ram/field-hotline-rx-start-20261206/usb-entry.txt) · [第二次关停](../build/voice-20261206-dci/voice-ram/field-hotline-owner-listen-20261206/stock-system-preflight.txt) · [第二次临时启动](../build/voice-20261206-dci/voice-ram/field-hotline-owner-listen-20261206/fastboot-boot.txt)

17:32 在内置系统的普通音频测试中、没有发起重启时，USB SSH 仍能读取等待线程的内核调用栈。Phoc 在恢复显示控制器时经互连带宽投票等待 `rpmh_rsc_send_data`；PipeWire 正在关闭音频流，经 TFA9873 的 I²C 恢复等待 `icc_set_bw`。UFS 时钟恢复、CPU 频率和带宽监控线程也等待互连带宽，ext4 的日志和写回线程则等待块设备队列。根盘同步随后超过 7 秒仍未返回。这个现场将排查范围缩小到 Qualcomm RPMh 请求和互连带宽更新；最初未完成的硬件请求仍待确认。[内核调用栈](../build/voice-20261206-dci/mm-call-audio-signals-20261206/stock-audio-d-stacks.txt) · [同步检查](../build/voice-20261206-dci/voice-ram/field-hotline-duplex-20261206/recovery-state.txt)

核对同版 `7.3.5-salami-phosh-adsp` 的驱动源码和符号，Phoc 栈内的 `rpmh_rsc_send_data+0x1c0/0x244` 对应申请 RPMh 命令序列槽（TCS）时调用 `schedule()` 的返回地址。这段代码会在请求地址与在途请求冲突、或没有空闲槽时等待；完成中断释放槽并唤醒等待者。堆栈定位到了这个等待点，现场没有记录哪一笔请求或哪个中断未完成。[偏移、指令与驱动源码](../build/voice-20261206-dci/mm-call-audio-signals-20261206/stock-rpmh-wait-site.txt)

18:58 从已经登录且锁屏的 Phosh 桌面进入 Fastboot。`enter-salami-fastboot.sh --logout-idle` 确认本地用户会话同时报告锁定和空闲，并向会话管理器核实没有程序阻止注销。正常注销回到登录界面后切至 `tty1`，三个服务顺次停止，根盘同步完成。USB 在 18:58:15 断开，18:58:18 枚举为 `18d1:d00d`。电脑回读已解锁、A 槽可启动，临时启动成功，全程无需按键。脚本默认仍从登录界面操作。[桌面状态](../build/voice-20261206-dci/voice-ram/field-hotline-published-20261206/desktop-before-entry.txt) · [远程注销与同步](../build/voice-20261206-dci/voice-ram/field-hotline-published-20261206/console-entry.txt) · [同端口记录](../build/voice-20261206-dci/voice-ram/field-hotline-published-20261206/usb-entry.txt) · [入口脚本](../scripts/enter-salami-fastboot.sh)

#### 12 月 6 日 RPMh 命令槽并发试验

PHB110 的 `apps_rsc` 配置了三个活动槽。`rpmh_rsc_send_data()` 原先先设置软件占用位、释放锁，再写命令地址和 `CMD_ENABLE`。并发请求通过相同的锁检查硬件寄存器，在这段间隔里可能漏掉尚未编程的同地址请求。候选将命令寄存器的写入和读回放到锁内，保持在锁外触发请求。等待超过一秒时，每个控制器在本次开机记录一次槽位、地址、命令状态、RSC 完成中断及 GIC pending 状态。记录是一组瞬时读数，硬件可在采样期间完成事务。[内核补丁](../patches/salami-rpmh-tcs.patch)

ARM64 QEMU 用户态夹具运行从基线和候选驱动提取的实际 C 函数，模拟第二个提交者在释放锁时申请同地址或不同地址的槽。基线在活动槽和借用的唤醒槽两种路径都允许第二个同地址请求先占用另一个槽。候选在这两条路径都将同地址请求留待重试，不同地址仍能占用空闲槽。模拟两次长等待时，候选输出一次诊断，两笔均在模拟硬件完成后继续。该结果确认了代码竞争，尚需实机复现才能把此前的冻结归因到这处竞争。互连 BCM 调用本身还有串行锁，实机若仍卡住，应按记录的地址和中断状态继续定位。[ARM64 夹具日志](../build/rpmh-trial-20261206T143209Z/qemu-tcs-model.log)

### 12 月 6 日原厂远程存储 OEM 路径复核

对同版已验签 COS15 Vendor 的 `rmt_storage` 对照 OEM NV 表和读处理分支。`/oem/nvbk/dynamic` 对应 `oplusdycnvbk`，`/oem/nvbk/static` 对应 `oplusstanvbk`。本机外置试机根的 rmtfs 已映射这两条路径，以 A 槽和动态 NV 的只读原厂数据准备 RAM 副本。原厂表中还有 `/oem/nvbk/miscinfo`，该分支在内存中构建设备和版本信息并供读请求使用。六份已校验原厂 GPT 和本轮真机分区标签均未发现 `oem_miscinfo` 或其槽位变体。[原厂函数及 GPT 对照](../build/voice-20261206-dci/oem-rmtfs-map-audit.txt) · [真机标签](../build/voice-20261206-dci/oem-rmtfs-live-labels.txt)

对照外置试机根中 30 个 SHA-256 校验通过的基带段和描述文件。`modem.b19` 含两个普通 `modem_fs` 路径与两个已接入的 OEM NV 路径。`miscinfo` 没有字面命中。此前真机采集的 rmtfs 当次开机日志中没有 `unknown partition` 或 `failed to open`。静态字符串检查仍需冷启动观察补充。本轮保留现有 NV 副本，继续以 IMSA 阻断查询定位注册失败。[基带路径核对](../build/voice-20261206-dci/oem-rmtfs-map-audit.txt) · [既有 rmtfs 真机记录](../build/voice-20261205/dms-identity-shape.txt)

### 12 月 6 日 IMS 启动时序及通知观察

核对外置试机根使用的 Ubuntu 81voltd `1.1.0-1` 源码。服务发布 DCM 770 后，遇到尚未有 `qrtr0` 对象的承载请求会排队。ModemManager 发布匹配对象时，队列里的请求才进入承载创建。此次比对的真机 DCM 追踪收到基带的 `0x0023`、`0x002e` 和 `0x0034`，三条都已应答，窗口内未收到承载激活 `0x0020`。本轮保留服务启动顺序。固定提交的 OpenIMSD 也在 IMSS 绑定成功后启用 IMS 服务，源码中的旧式 QIPCALL 写入函数在该版本没有调用点。[源码和真机追踪对照](../build/voice-20261206-dci/ims-dcm-startup-audit.txt) · [Ubuntu 81voltd 源包](https://packages.ubuntu.com/source/resolute/81voltd) · [OpenIMSD 对照提交](https://gitlab.nura.eco/modem/openimsd/openimsd/-/blob/3873d865b7805de79e006e9a302ed5ced8f0798d/imss.c)

`check-ims --watch` 在同一 IMSA socket 上绑定订阅，再通过 `0x0022` 订阅标准注册及业务通知。记录 `0x0023` 和 `0x0024` 的相对时间及结构化状态，并在观察窗结束后输出快照。配合 `--pdp --block` 可在最终快照里看到会话和阻断状态。Windows 和 ARM64 QEMU 夹具通过了应答前到达的通知、注册状态变化、错误码、不同来源过滤、畸形通知和空观察窗。新增选项尚待真机运行。[IMSA 通知定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-imsa.json) · [主机夹具](../build/voice-20261206-dci/ims-watch-fixture.txt) · [ARM64 验证](../build/voice-20261206-dci/ims-watch-arm64.txt)

带通知观察入口的新版附加包在 QEMU 外置根通过归档校验、安装和帮助入口检查。ARM64 systemd 再次完成候选切换、定时回退及手动回退。[新版系统回归](../build/voice-20261206-dci/mm-ims-dial-trial/dial-watch-systemd-qemu.log)

### 12 月 6 日 IMS 移动数据设置核对

对照 PHB110 `PHB110_15.0.0.831(CN01)` 的 `libqcrilNrImsModule.so` 和 `libqmiservices.so`。原厂 QCRIL 将 Mobile Data 作为单独的注册配置项 44，从 IMSS `0x0090` 响应的 TLV `0x13` 读取一个布尔值。`check-ims --settings` 复用已有的同卡绑定及查询，将这项设置和 VoLTE 状态分别显示。原有真机记录确认 VoLTE 已开启，IMS 移动数据设置的实际值待实测。[原厂字段对照](../build/voice-20261206-dci/stock-imss-mobile-data-idl.txt)

Windows 和 ARM64 QEMU 用户态均通过字段开启、关闭、缺失和未知值的测试，并通过已有的 PDP、阻断原因和事件观察回归。加入只读设置字段时的试机附加包 SHA-256 为 `fb89b263a319a163579cec97647adf0945a56b3cfb9511167e50fee1ca2a3c8f`。与上一轮通过 ARM64 systemd 回归的归档相比，只有 `check-ims` 的文件校验值发生变化。[ARM64 回归](../build/voice-20261206-dci/ims-mobile-data-arm64.txt)

补查 12 月 5 日同机 LTE 的 NAS 查询记录。`Get System Info` 返回 `IMS voice support: yes`，同期 IMSA 仍未注册。libqmi 将这项接入侧读数与 `Voice support` 分别解析。现有记录支持继续检查 IMS 数据会话和注册过程，运营商侧的号码开通状态仍待确认。[NAS 真机原始结果](../build/voice-20261205/ims-nas-voice-preference.txt) · [libqmi NAS 查询](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/qmicli/qmicli-nas.c#L2166-L2177)

同一原厂配置项的写入使用 IMSS `0x008f` 请求的单字节 TLV `0x12`。外置试机附加包增加 `ims-mobile-data-trial`，核对外置根和 rmtfs 进程使用的 RAM NV 路径。基带明确报告移动数据设置关闭且 IMS、VoLTE 和短信开关已开启时才安排限时恢复并单独开启该字段。启用后重新读取四项设置。读回异常会立即恢复，另可手动恢复。试机时在启用窗口内观察 IMS 注册及会话，再对照恢复后的状态。PHB110 上该字段的实际值和启用效果待验证。[原厂读写字段对照](../build/voice-20261206-dci/stock-imss-mobile-data-idl.txt) · [试机工具](../build/voice-20261206-dci/mm-ims-dial-trial/ims-mobile-data-trial.py) · [附加包校验](../build/voice-20261206-dci/mm-ims-dial-trial/payload-verification.txt)

第一版重复试验后未观察到临时计时器触发。改为先启动独立 systemd 恢复服务，在固定的单调时钟截止时间执行恢复。最终附加包 SHA-256 为 `7fbe2cd3e0ce41cb02c229186d53b770a9c7eefc3bafbd7ea881bbf4ad4ddd98`。ARM64 QEMU 从外置根安装附加包，用模拟基带覆盖已开启、字段缺失、rmtfs 路径不符、读回异常、手动恢复及限时自动恢复。回归同时复验 ModemManager 候选的启用和回退。主机未发现已接入的 USB 试机盘。本轮没有操作手机。[最终 QEMU 回归](../build/voice-20261206-dci/mm-ims-dial-trial/mobile-data-recovery-qemu.log)

## 12 月 5 日短信专项

国行 PHB110 沿用 COS15 `PHB110_15.0.0.831(CN01)` 和内置 `phb110-ubuntu-userdata-20261205T050700Z` 构建，经固定主机密钥的 USB SSH 读取。运行中的 Ubuntu 能确认设备树型号和构建编号，未暴露槽位及解锁属性，底包和 A 槽依据本机已验证部署记录。当前装有 Chatty `0.8.9-2` 和 ModemManager `1.25.95-1ubuntu1`，中国电信主卡在 LTE 注册。查询前后普通数据承载均为 `ctnet`，绑定 `qmapmux0.0` 的 HTTPS 复验返回 204，收发计数增长。[LTE 复验](../build/sms-20261205/lte-postcheck.txt)

WMS 客户端回读为主卡，短信中心地址存在。就绪查询 `0x005c` 返回 `0x10=0` 和 `0x11=1`。已验签 COS15 Vendor 的 `libqmiservices.so` 描述表将 `0x11` 映射到响应结构偏移 12，原厂 `libqcrilNrSmsModule.so` 回调从该处读取就绪状态，枚举 1 对应 `WMS_SERVICE_READY_STATUS_3GPP`。传输层 `0x0048` 和网络注册 `0x004a` 均返回 QMI `DeviceNotReady`，IMSA 仍未注册。现有结果确认基带的 3GPP 短信服务已就绪，运营商的短信传输通道和双向送达仍待实测。[真机字段](../build/sms-20261205/wms-readiness.txt) · [原厂 IDL](../build/sms-20261205/stock-wms-idl.txt) · [原厂字段和枚举](../build/sms-20261205/wms-stock-ready-enum.txt) · [原厂库符号证据](../build/sms-20261205/stock-wms-rea-evidence.json)

同一真机的 Phosh Wayland 会话已运行，屏幕处于锁定状态。Chatty 已注册 `sms:` 和会话 D-Bus 启动入口，检查时应用未运行。ModemManager 的短信接口可读，默认短信存储为基带内存。短信观察器在该机通过模拟状态和隐私字段过滤检查，真机 D-Bus 空闲订阅可正常开始和结束。实际使用时在解锁后打开 Chatty，并安排已授权的对端核对双向送达。[会话预检](../build/sms-20261205/chatty-preflight.txt) · [观察器验证](../build/sms-20261205/watch-sms-check.txt)

北京时间 21:09，使用已登录桌面会话的 Chatty 经标准无障碍接口核对授权收件人和完整中文正文，调用一次应用发送按钮。真机应用显示该条中文测试短信，ModemManager 新建 3GPP SUBMIT 对象，后续该对象仍报告 `unknown`，未报告送达回执。Chatty 本次记录状态为 6，对照软件源的 0.8.9 源码为 `CHATTY_STATUS_SENDING_FAILED`。本轮未获取底层发送错误，未确认对端送达，也未观察到回信。复验 `qmapmux0.0` 的蜂窝 HTTPS 返回 204，收发计数均增加。[发送操作](../build/sms-20261205/chatty-send-transaction.txt) · [ModemManager 状态](../build/sms-20261205/chatty-field-reply.txt) · [应用状态](../build/sms-20261205/chatty-test-history-status.txt) · [Chatty 状态定义](../build/sms-20261205/chatty-status-source.txt) · [LTE 复验](../build/sms-20261205/chatty-lte-after-send.txt)

21:16 至 21:19 又开启一次入站观察，窗口内未出现新的 ModemManager 短信对象。测试对端发出短信的时间和结果仍待确认，入站功能待验收。[入站观察](../build/sms-20261205/chatty-inbound-independent.txt)

21:23 以普通调试用户复查同一条测试。手机仍在电信 LTE 注册，原 ModemManager 短信对象已不可见，Chatty 中只有一条匹配的测试记录，状态仍为发送失败。在软件源的 Chatty 0.8.9 源码中核对了发送错误的调试日志域，准备了应用侧脱敏过滤器。合成用例覆盖 QMI 错误、RP/TP 原因码、创建失败和无关日志，四项检查通过。应用侧底层错误仍需在授权复测时采集。[真机复查](../build/sms-20261205/chatty-outgoing-reference.txt) · [Chatty 日志源](../build/sms-20261205/chatty-sms-log-source.txt) · [过滤器检查](../build/sms-20261205/chatty-send-error-filter-check.txt)

离线对照同版 COS15 和实机安装的 ModemManager `1.25.95-1ubuntu1`。原厂 QCRIL 有单独的 WMS 主客户端配置，以 `0x0045` 发送值 1，并在传输层初始化中查询 `0x0048`。这里的主客户端是 WMS 客户端属性。普通 3GPP 和 IMS 短信入口都调用 WMS Raw Send `0x0020`，但原厂分别把 `SMS on IMS` 字段 `0x13` 显式设为 0 和 1。Ubuntu 源码设置短信路由和事件通知，未调用上述主客户端初始化，Raw Send 也未设置该可选字段。差异的影响和本次失败的因果关系仍待真机复测。[原厂命令调用](../build/sms-20261205/stock-wms-command-calls.txt) · [原厂普通短信](../build/sms-20261205/stock-wms-ordinary-send-call.txt) · [原厂 IMS 短信](../build/sms-20261205/stock-wms-ims-send-call.txt) · [Ubuntu 同版源码记录](../build/sms-20261205/ubuntu-mm-wms-path.txt) · [libqmi WMS 字段](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-wms.json)

21:48 从 USB SSH 直接启动 Chatty 调试进程时，创建短信对象返回 `org.freedesktop.ModemManager1.Error.Core.Unauthorized`，观察器未见短信对象。非交互式权限核对显示，SSH 进程被拒绝，桌面用户管理器里的普通 Chatty 与 Phosh 均有短信权限。改由同一桌面的临时用户服务启动调试版，确认该进程获得授权后再试发。[SSH 调试结果](../build/sms-20261205/retry-chatty-diagnostic.txt) · [权限对照](../build/sms-20261205/retry-polkit-context.txt)

21:53:10 ModemManager 创建新的 3GPP SUBMIT 对象，Chatty 约 25 秒后在等待发送时超时。21:54:58 该对象为 `unknown`，消息引用为 0，送达状态未知。有一项并行的 ModemManager 槽位试验，21:55:06 起对象在轮询中不可见，ModemManager 当前进程于 21:55:54 启动。观察至 21:58:42 未确认送达，也未见预期回信。恢复后 LTE HTTPS 返回 204。22:00 复查 WMS 传输层与网络注册仍返回 `DeviceNotReady`，ModemManager 仍把物理槽 2 报为主槽，可用 SIM 对象在槽 1。后续需在 ModemManager 稳定的窗口单独完成短信试验。[桌面发送](../build/sms-20261205/retry-desktop-submit.txt) · [应用超时](../build/sms-20261205/retry-desktop-diagnostic.txt) · [送达观察](../build/sms-20261205/retry-desktop-outcome.txt) · [并行槽位试验](../build/voice-20261205/modemmanager-slot-live-trial.txt) · [服务与 LTE 恢复](../build/sms-20261205/retry-desktop-lte-and-mm.txt) · [恢复后 WMS 状态](../build/sms-20261205/retry-post-restore-wms.txt)

安装版 Chatty 未设置短信代理的 D-Bus 等待时间，GLib 默认约 25 秒。ModemManager 1.25.95 为每段 QMI 短信发送设置了五分钟时限。候选补丁让 Chatty 等待守护进程返回发送结果。在独立 D-Bus 的同一 27 秒模拟应答中，默认代理在 25 秒超时，候选设置接收到应答。观察器在独立 D-Bus 用例中也验证了守护进程连接中断时将结果标为未定。[修正候选](../build/sms-20261205/chatty-mm-wait-on-modem.patch) · [隔离 D-Bus 对照](../build/sms-20261205/dbus-sms-timeout-check.txt) · [观察器回归](../build/sms-20261205/watch-sms-owner-fixture.txt) · [GLib 超时实现](https://github.com/GNOME/glib/blob/main/gio/gdbusconnection.c) · [GIO 超时参数](https://docs.gtk.org/gio/method.DBusConnection.call.html)

23:10 只读复查，同一真机的本地桌面会话处于活跃、锁屏状态。非交互式 Polkit 查询确认安装版 Chatty 持有 `org.freedesktop.ModemManager1.Messaging` 权限，USB SSH 普通进程则被拒绝。此次查询复用已登录的会话，未输入密码，也未发送短信。手机仍在中国电信 LTE 注册。[权限复查](../build/sms-20261205/passwordless-messaging-check.txt)

通过 Ubuntu 26.04 ARM64 构建环境产出 `chatty_0.8.9-2+salami1_arm64.deb`。包内 AArch64 程序经反汇编确认会在 `mm_sms_send` 前设置代理等待时间，并在 QEMU、Xvfb 和独立 D-Bus 下通过 `--version` 检查。本次构建跳过上游完整测试套件。包内程序与暂存到真机用户内存目录的程序逐字节一致，真机上运行 `--version` 返回 `0.8.9`，蜂窝 HTTPS 返回 204。23:11 尝试检查候选的桌面入口时，当前安装版窗口未出现在无障碍接口中，候选程序未接管会话。未在真机安装软件包，候选的界面发送及双向送达仍待验收。[软件包](../build/sms-20261205/chatty-timeout-arm64.4EiQ9BU9/chatty_0.8.9-2+salami1_arm64.deb) · [SHA-256 清单](../build/sms-20261205/chatty-timeout-arm64.4EiQ9BU9/SHA256SUMS) · [软件包验证](../build/sms-20261205/chatty-timeout-arm64.4EiQ9BU9/candidate-verification.log) · [真机版本检查](../build/sms-20261205/chatty-timeout-arm64.4EiQ9BU9/runtime-preview-phone.txt) · [桌面检查](../build/sms-20261205/chatty-timeout-arm64.4EiQ9BU9/runtime-preview-desktop.txt)

23:18 用普通 USB SSH 会话只读复查，电信 LTE 已注册，`ctnet` 承载仍在 `qmapmux0.0` 上。短信中心地址存在，WMS 服务仍报告 3GPP 就绪，短信传输层和网络注册查询仍均返回 QMI 52 `DeviceNotReady`。[短信传输复查](../build/sms-20261205/passwordless-transport-check.txt)

基于 Ubuntu 的同版本 ModemManager `1.25.95` 构建了 ARM64 WMS 诊断候选。默认关闭，支持 `inspect` 只读和 `set-primary` 对照两种模式。诊断复用 ModemManager 已分配的 QRTR WMS 客户端，先读取 `0x0048` 和 `0x004a`。对照模式再发送 `0x0045` 的主客户端标志并重新读取两项状态。QEMU 的四个合成应答用例确认默认不发诊断命令、只读模式不发送设置请求，以及设置成功和被拒绝时均能继续取证。QEMU 验证包含实际 libqmi 编码、同一客户端 ID 和逐次分配的事务号。真机基带对这项设置的应答仍未测到。[候选补丁](../build/sms-20261205/modemmanager-sms-wms.mH2Y4NXw/modemmanager-wms-primary-trial.patch) · [ARM64 构建](../build/sms-20261205/modemmanager-sms-wms.mH2Y4NXw/build.log) · [QEMU 对照](../build/sms-20261205/modemmanager-sms-wms.mH2Y4NXw/wire-test.log) · [libqmi 1.38.0 QRTR 客户端分发](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/libqmi-glib/qmi-endpoint-qrtr.c#L491-L515)

23:32 经普通 USB SSH，在同一真机的用户运行目录验证候选摘要和 `--version`，临时文件随检查结束清理。电话专项仍占用设备调试窗口，本轮候选未接管 ModemManager 服务。用只读方式复查授权对端会话，21:53 的复测仍为状态 6，提交至此次复核期间，Chatty 没有记录来自该对端的入站短信。外部送达结果仍未知。[真机版本和回信复核](../build/sms-20261205/modemmanager-sms-wms.mH2Y4NXw/phone-entry-and-reply.txt)

23:38 只读预检，真机的 ModemManager 以原版 `1.25.95-1ubuntu1` 运行，未加载试验覆盖，未发现通话对象或正在发送和接收的短信对象。绑定 `qmapmux0.0` 的 HTTPS 返回 204，收发计数增长。独立 ARM64 QEMU 虚拟机复验了 WMS 诊断的两种恢复方式。启动命令退出后，虚拟机内定时器能撤销 `/run` 覆盖、恢复原服务并在模拟 LTE 未自动恢复时调用原配置重连。主动结束试验也能恢复原服务并取消定时器。QEMU 使用模拟调制解调器和网络状态，两种恢复方式在真机仍待复验。[真机预检](../build/sms-20261205/wms-runtime-preflight.txt) · [QEMU 回退](../build/sms-20261205/qemu-wms-runtime.u5sA1tWQ/qemu.log)

机主将后续测试收件人改为运营商官方短信营业厅短号。中国移动官网列出 `10086`，面向其客户说明菜单入口，现机为中国电信 SIM。北京时间 23:53:11，核对 Chatty 会话标题为 `10086`、编辑器正文为中文「话费查询」后触发一次发送。23:53:12，ModemManager 创建 3GPP SUBMIT 对象，初始状态为 `unknown`。23:55:28 对同一查询复核，基带对象状态仍为 `unknown`，消息引用为 0。23:58:31 结束观察时，Chatty 状态为 6，官方短号无入站记录，营业厅是否收到仍未知。整个窗口内观察器未报告 ModemManager 改变。[官方短号说明](https://www.10086.cn/support/service/channel/sms/index.html) · [Chatty 提交及监听](../build/sms-20261205/official-10086-chatty-test.txt) · [送达与回信核对](../build/sms-20261205/official-10086-reply-check.txt)

12 月 6 日 00:00:39，保持同一张电信 SIM，由用户桌面临时运行已验摘要的 Chatty 等待修正版，向中国电信官方 `10001` 提交一次只读查询 `101`。ModemManager 创建 3GPP SUBMIT 对象。00:01:37，修正版收到守护进程返回的 QMI 56 `WmsMessageDeliveryFailure`，距提交约 58 秒。该错误报告投递失败，缺少可确定失败环节的 RP 或 TP 原因。00:01:47 恢复安装版 Chatty。00:02:49，并行 DIAG 试验窗口内发生 MPSS 故障，原调制解调器对象消失。投递错误早于此故障约 72 秒，后半段回信观察因对象消失而中断。00:05:58 和 00:06:30 的 Chatty 记录均为发送失败，未记入回信。00:06:27 的蜂窝绑定 HTTPS 在当时的 `qmapmux1.0` 返回 204，收发计数增长，ModemManager 主进程与 23:38 预检相同且未加载覆盖。[电信查询入口](https://m.gd.189.cn/gd/sms/) · [提交与观察](../build/sms-20261205/official-10001-chatty-candidate-test.txt) · [基带错误及应用恢复](../build/sms-20261205/official-chatty-candidate-diagnostic.txt) · [QMI 错误定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/libqmi-glib/qmi-errors.h#L273-L279) · [MPSS 故障时间](../build/voice-20261206-dci/post-dci-final-live.txt) · [回信复核](../build/sms-20261205/official-10001-final-state.txt) · [LTE 复验](../build/sms-20261205/official-sms-lte-after.txt)

短信观察器补上了对 D-Bus `InterfacesRemoved` 的监听。同一守护进程移除当前调制解调器或 Messaging 接口时，观察窗口会标记未定。真机普通用户的私有 D-Bus 合成回归通过三项，覆盖无关对象和接口变化、当前调制解调器消失以及仅 Messaging 接口消失。所有用例保留同一个模拟守护进程的 D-Bus 名称所有者。[观察器回归](../build/sms-20261205/watch-sms-modem-removal-fixture.txt)

00:09 检查当前 USB 调试账号的非交互式管理员授权，系统要求密码，未启动 WMS 候选服务。00:11 和 00:15 使用独立 QRTR 客户端只读查询。前一窗口 ModemManager 报告 NR 驻网，后一窗口报告中国电信 LTE。两次的 WMS 传输层和网络注册查询均返回 `DeviceNotReady`，IMSA 未注册，未报告短信服务。`Get Routes` 两次均返回六项接收路由，无类别短信走 `transfer-only`。同版 ModemManager 源码已实现接收这类通知和按指示应答，运营商通知是否抵达该客户端仍待实测。00:15 LTE 绑定 `qmapmux0.0` 的 HTTPS 返回 204，收发计数增长。本轮未再发短信。[权限预检](../build/sms-20261205/wms-field-admin-preflight.txt) · [NR 时的路由和注册](../build/sms-20261205/wms-routes-after-radio-recovery.txt) · [LTE 恢复后的路由和注册](../build/sms-20261205/wms-routes-after-lte-return.txt) · [WMS 路由定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-wms.json#L454-L487) · [LTE 复验](../build/sms-20261205/radio-liveness-followup.txt)

用同版 ModemManager 1.25.95 的编码器做 ARM64 QEMU 对照。`10001` 的 `101` 查询在模仿 Chatty 回执和有效期设置时，省略传输标志的请求与 `SMS on IMS=false` 请求只差 WMS Raw Send 字段 `0x13` 的四个字节，PDU 逐字节一致。此前发送给 `10086` 的中文「话费查询」也在隔离用例中通过 UTF-16BE 字节检查，并解码回原文。[ARM64 编码验证](../build/sms-20261205/wms-official-submit.9tV4uRXm/verification.log) · [WMS Raw Send 定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/data/qmi-service-wms.json#L127-L182)

00:27:37 和 00:30:30，使用两个先后打开的普通 QRTR 客户端，向电信官方 `10001` 分别提交省略该字段及显式设为 0 的 `101` 查询。在同一台 PHB110 上，两轮均为电信 LTE，ModemManager PID 相同。两次基带均在约 45 秒后返回 QMI 56 `WmsMessageDeliveryFailure`，原始响应的投递失败类型均为 0（临时失败），未带 RP 或 TP 原因。第一轮有失败响应后才进行第二轮，第二轮前确认 Chatty 无回信。两轮结束后，`qmapmux0.0` 的 HTTPS 均返回 204。00:32:50 复查仍无官方回信。不同 QRTR 客户端的结果只覆盖这两次对照，显式指定非 IMS 在本轮未恢复投递。该轮用于基带诊断，仍需通过 Chatty 完成真机双向验收。[省略标志实测](../build/sms-20261205/wms-official-flag-live.txt) · [显式非 IMS 实测](../build/sms-20261205/wms-official-non-ims-live.txt) · [失败类型定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/libqmi-glib/qmi-enums-wms.h#L334-L346) · [回信复查](../build/sms-20261205/wms-official-flag-reply-check.txt)

00:42 至 00:51 核对客户端角色和实际短信域。用本机验签过的 COS15 `libqmiservices.so` 确认 WMS `0x0057` 的响应字段。真机独立 QRTR 客户端在 `0x0058` 回读为主 SIM 订阅，在 `0x0057` 回读为非主 WMS 客户端，后者只描述发出命令的临时客户端。LTE 在线时，NAS `Get System Info` 的 LTE 短信域为 `none`，控制面短信和 N1 短信状态均未报告。此时 IMSA 仍未注册，而且 WMS 传输层及网络注册查询均返回 `DeviceNotReady`。[原厂 IDL](../build/sms-20261205/stock-wms-control-idl.txt) · [LTE 状态实测](../build/sms-20261205/wms-primary-lte-stable.txt) · [NAS 短信域枚举](https://pkg.go.dev/github.com/voorz/wwan-go@v0.2.9/qcom#NASSMSDomain)

00:50，先回读临时客户端为非主角色，再向同一客户端发送 `Set Primary Client=0`。基带返回 QMI 47 `UnknownError`，再次回读仍为非主角色。前后使用同一个 ModemManager 调制解调器对象，LTE 绑定 HTTPS 均返回 204。该同值试验未建立取得主角色后可可靠释放的证据，因此未在独立客户端尝试取得主角色，也未再次提交短信。[同值请求及 LTE 复验](../build/sms-20261205/wms-primary-unset-live.txt) · [QMI 错误定义](https://github.com/linux-mobile-broadband/libqmi/blob/1.38.0/src/libqmi-glib/qmi-errors.h#L266-L269)

更新的 ARM64 ModemManager 候选在同一个 WMS 客户端前后读取 `0x0057`。只有初始非主状态得到确认时，`set-primary` 模式才会尝试赋予主角色。QEMU 六项用例覆盖默认关闭、只读、设置成功、设置拒绝、已经为主、角色字段缺失。候选在真机用户运行目录核对了摘要与版本入口，系统守护进程仍用安装版。00:52 的实际权限核对显示，USB SSH 及当前锁屏桌面都没有非交互式系统服务管理权限。用候选服务完成实机前后对照仍需管理员授权。[QEMU 验证](../build/sms-20261205/modemmanager-sms-wms.AagIiLEH/wire-test.log) · [真机版本入口](../build/sms-20261205/modemmanager-sms-wms.AagIiLEH/phone-version.txt) · [权限复查](../build/sms-20261205/wms-existing-admin-access.txt)
