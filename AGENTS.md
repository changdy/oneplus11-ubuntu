# 一加 11 Ubuntu 迁移指南

## 项目目标

- 首台验收设备为国行一加 11 `PHB110`（Salami，项目号 `22811`），底包为 ColorOS 15 `PHB110_15.0.0.831(CN01)`，Bootloader 已解锁。每次实机操作前重新读取型号、底包、解锁状态和当前槽位。
- 使用 Ubuntu 26.04 LTS ARM64（`resolute`，现有构建为 26.04.1），默认使用 Phosh/Phoc 图形会话及 Phrog 登录界面。Phosh 组件优先用 Ubuntu 签名软件源，遇到明确的修复需求才评估上游升级，并用真机回归确认。
- 当前内核和回退基线为已在实机临时启动的 Salami Linux `7.3.5`。保持内核、DTB、initramfs 和模块成套构建。维护时评估同一 `7.3.y` 分支的修复，经构建和实机回归后再替换基线，保留上一套可启动产物。
- `7.3.y` 的 LTS 状态以 [kernel.org 维护表](https://www.kernel.org/releases.html) 为准。截至 2026-12-03，维护者已[公开提出将其作为下一条 LTS](https://lists.openwall.net/linux-kernel/2026/11/02/2214)，kernel.org 仍将其列为 `stable`。如获正式指定，持续评估同分支补丁更新及 Salami 设备补丁的兼容性。

## 实机操作与回退

- 每次需要机主观察实屏时，在触发对应画面之前单独弹窗提问，说明要看什么，等机主确认在场再操作。首次开机、唤醒和重启恢复分别提醒。未目视确认的画面应单列为未确认。
- 通过 USB NCM 连接该机时，SSH 用户为 `salami`。本机接入说明保存在不入库的 `build/local/device-access.md`。不要将密码、密钥或设备标识写进跟踪文件或测试日志。
- 首台 PHB110 在 2026-12-05 经机主授权完成内置单系统安装，从 A 槽启动 Ubuntu，根为原厂 `userdata` 上的 ext4。默认仍用 Bootloader Fastboot 的 `fastboot boot` 临时加载新镜像。RAM 探针在内存中运行，外置完整版 Ubuntu 从单独的 USB-C/OTG 外置介质加载根文件系统。保留现有启动槽、分区表和数据，现场恢复路径见 [验证记录](docs/validation.md#这台-phb110-的回退路径)。
- 手机内置分区仅做必要的只读探测和固件读取。内置部署、切换槽位、刷写或擦除分区、重划 GPT/`userdata`、改动 BL 锁定状态和更换底包均需本次明确授权。初始化测试盘时，先核对目标是指定的外置介质。
- 维持外置根筛选条件。只接受 USB 总线上的 ext4 分区，GPT 分区名为 `salami_phosh_usb`，先用 `ro,noload` 核对 `/etc/salami-phosh-release` 和 `/sbin/init`，再切换外置根；同名内置分区应被跳过。
- 试启动前核对目标设备、镜像 SHA-256、预期日志和回退路径。对首次验证的启动链或需要换插 OTG、看屏幕、按键恢复的实验，安排现场配合。无法现场操作时，继续可独立推进的构建、代码审查和 QEMU 验证。
- RAM 诊断环境的 180 秒计时从 initramfs 运行时开始。若早期卡死，需现场按键恢复。完整 Ubuntu 在 `switch_root` 后自行处理关机和重启。试验收尾时卸载外置盘或关机拔盘，必要时从 Fastboot 正常重启并核对当前槽中的系统完成开机。现机恢复 ColorOS 另需恢复原厂 `boot_a` 并格式化 `userdata`，此操作需重新确认范围和授权。

## 参考和构建入口

- 直接从 Git 根目录工作。Windows 与 WSL 指向同一份检出，源码、档案和本机 `build/` 同级。用 `git rev-parse --show-toplevel` 确认位置。版本、恢复材料和试验分支见[项目档案](docs/archive.md)。不要把本地日志、迁移包、WSL 磁盘或第三方源码副本整目录加入 Git。

| 路径 | 使用方式 |
| --- | --- |
| [oneplus11-mainline-linux](references/oneplus11-mainline-linux) | 当前设备内核、DTB 和启动镜像封装的基线。构建源码由 `scripts/build.sh` 固定，参考项目面向 ColorOS 16 的结果需在本机底包重验。 |
| [salami-mainline](references/salami-mainline) | 对照面板、触控、无线等设备补丁，核对启动和根分区的前提。 |
| [ubuntu-oneplus-salami](references/ubuntu-oneplus-salami) | 对照 Ubuntu ARM64 打包、Android 15 固件集成和 ALSA 配置。 |
| [oneplus-negroni-arch-linux](references/oneplus-negroni-arch-linux) | 一加 10 Pro 的调试、备份和实机验证经验。板级配置以 Salami 的设备资料为准。 |

- 在 [README.md](README.md) 查构建环境和实机流程。用 Linux 文件系统与 [scripts/build.sh](scripts/build.sh) 的 `probe`、`phosh` 或各硬件子命令配置构建。通过本仓库的 `drivers/`、`tools/`、`scripts/`、`config/` 和 `patches/` 集成适配（完整补丁索引见 [patches/README.md](patches/README.md)），使用固定提交展开参考源码，将实验改动留在本仓库。
- 每次构建使用新的输出目录。留存启动镜像、对应内核包、rootfs、构建编号、源码提交、配置、软件包清单和 SHA-256，按实际构建类型记录产物。修复有效后，从正常构建入口重打镜像，用新产物复验。
- 优先使用匹配当前底包且来源和校验可追溯的固件，按需从已验证的 OTA 或原厂分区只读取得。原厂 Android `.ko` 用作分析资料，设备驱动针对当前 Linux 内核构建。发布固件前核实再分发许可。
- [原厂备份说明](backups/README.md) 记录了三组校验过的备份及恢复范围，包括 A/B 槽启动镜像、六个 UFS 逻辑盘的主备 GPT、基带 NV、`persist` 和 `ocdt`。Git 只留原厂备份密文和对应的校验清单。原始分区数据、解密密钥、设备标识、无线地址和含账户密码哈希的个人 rootfs 仅在本机受控保存。Android 用户数据另行备份。

## 迁移顺序与验收

1. 从[当前进度](docs/status.md)和[验证记录](docs/validation.md)接续。12 月 14 日光感临时启动结束后，[返回内置系统时连接异常](docs/ambient-light.md#回到内置系统时连接异常)。下次实机工作先确认启动身份、实际可用性和上一轮日志。保留 12 月 13 日内置回退组，F1.1 + USB 合并版尚待真机验收。
2. 蜂窝实测先核查[当前 LTE 外网和通话问题](docs/cellular.md)，保留 COS15 原厂固件和 4G 回落能力。5G 验收用 ModemManager、QMI 和蜂窝绑定 HTTPS 同时确认承载和流量。按实际镜像、软件包和试验环境分别记录结果。
3. 正式交付需在实际交付镜像逐项验证内屏、触控、软键盘、GPU 加速、Wi-Fi、蓝牙、音频、充电、休眠唤醒和蜂窝数据，并跑通内核更新和已知可用镜像的回滚。摄像头、屏下指纹和蜂窝通话留作后续，用户可调整验收优先级。
4. 每轮先做可执行的构建校验和相关 QEMU 回归，再做真机测试。Phosh 外置根回归使用 [scripts/verify-phosh.sh](scripts/verify-phosh.sh)。更新验证记录时注明设备与底包、构建编号、测试入口、实际观测、日志及待验证项。参考项目结果、QEMU 结果和真机结果分别标明。

后续任务从第一个未通过的验收项继续。遇到阻塞时，先用现有日志、构建脚本和参考实现定位，再推进不依赖该阻塞的工作。需要用户现场操作或批准会改变原厂启动与存储状态的动作时，说明具体动作、原因和恢复办法。
