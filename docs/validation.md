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
| IMS | `PrivateNetwork=yes` 的临时进程创建 QRTR socket 返回 `EAFNOSUPPORT`。覆盖为 `no` 后，81voltd 成功发布 QRTR 服务 770。主卡的 IMS 语音和短信开关均报告已启用，注册开关未报告值。重新附着后 LTE 恢复，基带仍未建立 IMS 承载或报告网络语音和短信可用。 |
| 基带重新初始化 | 在 RAM NV 副本上测试 IMS 启用请求，基带确认请求，IMSA 仍未注册。保持 QRTR 服务 770 可见并单独重启 MPSS，从只读基线重建 NV 工作副本。约 29 秒恢复 `ctnet`，80 秒观测窗口内未见 IMS 承载或 81voltd 连接请求。实测服务在收尾时停止，校准分区只读且本机 NV 基线摘要一致。 |
| 独立 IMS 承载 | NAS 报告 `IMS voice support: yes`。手动申请独立的 IPv6 IMS 承载返回 `prefix-unavailable`，双栈超时。使用基带里的 `IMS` WDS 配置时返回 `pdn-ipv4-call-disallowed`，包含指定 IPv6 的对照。试验承载逐一删除，`ctnet` 保持连接，绑定蜂窝接口的 HTTPS 返回 204 且收发计数增加。 |
| 语音音频 | 实机 ALSA 只有普通的 `MultiMedia1/2/3`。本地 Salami 通话 UCM 所需的 `MultiMedia5/6`、板级语音图及双向语音待验证。 |

本轮日志在 `build/telephony-20261205/`，包括 `preflight.txt`、`cos15-vendor.txt`、`qrtr-namespace.txt`、`local-mm-objects.txt`、`ims-radio-reattach.txt`、`ims-mpss-test.txt`、`temporary-ims-bearer.txt`、`temporary-ims-ipv4v6.txt`、`temporary-ims-carrier-ipv6.txt`、`verify-installed.txt` 和 `lte-egress-final.txt`。诊断入口见 [COS15 通话与短信](cellular.md#通话与短信)。

### Phosh 构建与 QEMU 回归

通过常规 `scripts/build.sh phosh` 入口生成外置候选 `phosh-adsp-f0dde104-20261205T085747Z`。启动镜像、配套内核包、rootfs、源码记录和软件包清单均通过 SHA-256 复核。构建产物保存在 WSL，目录见 `build/telephony-20261205/wsl-build-dir.txt`，构建清单副本在同级 `artifact-metadata/`。

`scripts/verify-phosh.sh` 通过 ARM64 软件包、IMS 查询入口、服务链接和 COS15 ADSP 校验。QEMU 拒绝了同名非 USB 分区和缺少标记的 USB 分区，从符合条件的 USB 分区切换根并到达 `salami-phosh login:`。拒绝后的 USB 测试盘和与有效根并存的非 USB 测试盘均通过摘要复验。串口日志在 `build/telephony-20261205/qemu/`。真机证据来自上表记录的内置 Ubuntu 构建。
