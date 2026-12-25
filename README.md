# OnePlus 11 Ubuntu + Phosh

[**TODO 与验收条件**](TODO.md) · [当前进度](docs/status.md) · [构建与测试](docs/build.md) · [服务器](docs/server.md) · [Immich 硬件加速包](immich/README.md) · [验证记录](docs/validation.md) · [恢复路径](docs/validation.md#这台-phb110-的回退路径)

在国行一加 11 `PHB110`（Salami，项目号 `22811`）上运行 Ubuntu 26.04.1 LTS ARM64、Linux 7.3.5、Phosh / Phoc 和 Phrog。首台设备使用 ColorOS 15 `PHB110_15.0.0.831(CN01)` 底包，Bootloader 已解锁。其他机型和底包需单独验证。

## 当前能用什么

截至 2026-12-16，首台设备从 **A 槽 [split1](docs/phb110-irq-2026-12-16.md)** 启动 Ubuntu，根文件系统为原厂 `userdata` 上的 ext4。12 月 5 日已完成[内置单系统安装](docs/validation.md#12-月-5-日单系统-userdata-安装)。普通重启回到 Ubuntu。

| 用途 | 进展与限制 | 下一步 |
| --- | --- | --- |
| 常开服务器 | SSH、Docker 和默认网桥可用。[Wi-Fi 空闲断线](docs/phb110-stability-2026-12-16.md#split1-空闲断线复测)已复现，整机长稳待验 | [联网、供电、备份和恢复](TODO.md#常开可靠性) |
| 容器和文件共享 | Docker NAT 已有实测。[服务器联合版 k1](docs/phb110-split-server-2026-12-16.md)临时启动通过全部八项，已回到原 split1 | [对照内置版与临时版](TODO.md#服务器八项) |
| 照片和视频 | HTP 独立人脸模型通过，Immich 常驻服务仍用 CPU。Iris 编解码有外置系统实测 | [应用接入与硬件加速](TODO.md#照片与视频) |
| 手机日用 | 内屏、触控、Adreno、双扬声器和双麦有真机记录。四摄在 RAM 中取得 RAW10，蓝牙配对、真实定位和深度唤醒待验 | [手机逐项验收](TODO.md#手机硬件) |
| 蜂窝 | 12 月 15 日 k2 通过 LTE / 5G。16 日原版与临时版 LTE 均有地址但外网请求超时 | [数据、通话和短信](docs/cellular.md) |
| 虚拟化 | 原厂启动链下 Linux 位于 EL1，KVM 不可用 | [系统容器与虚拟机](TODO.md#虚拟化) |

> **k1 带强制定时重启，禁止刷入。** 仅更换启动镜像也不会更新内置根上的 [IMS 启动修复](docs/phb110-ims-boot-2026-12-15.md)、[限充开关](docs/charge-limit.md)和 [Docker 启动配置](docs/server.md#内置版容器网络)。

## 构建

从 Git 根目录操作，输出放在 Linux 文件系统。先按[构建环境](docs/build.md#构建环境)准备固定版本的参考仓库、ARM64 BusyBox 和依赖。每次使用新的输出目录。试用外置系统前准备[匹配的 ADSP 固件](docs/firmware.md#构建-adsp-探针)。

| 目标 | 入口 | 产物或验证 |
| --- | --- | --- |
| RAM 诊断 | `bash scripts/build.sh probe "$HOME/salami-probe"` | `artifacts/boot-ramprobe.img` |
| 外置 Phosh | [账户、固件与构建命令](docs/build.md#构建镜像) | `boot-phosh-usb.img`、匹配内核包及 `rootfs.tar.xz` |
| 外置服务器 | Phosh 构建时设 `SALAMI_SERVER=1` | [配置与软件包](docs/phb110-server-2026-12-16.md#构建与复验)及[八项回归](scripts/probes/server/run-qemu.sh) |
| 外置可选硬件 | Phosh 构建时设 `SALAMI_CAMERA=1`（+ `SALAMI_CAMERA_ODM_DIR` 含副摄）、`SALAMI_NFC=1`、`SALAMI_VOICE_AUDIO=1` + `SALAMI_VOICE_RECOVERY=1` | 见[构建文档](docs/build.md#可选硬件开关与子命令) |
| 现机内置版及升级 | [统一构建](docs/phb110-mobile.md)用 `bash scripts/build.sh phb110 --rebuild …`，已有配套内核可复用 | split1、回退 k2、拨杆与 SSC、自动亮度和旋转升级包。发布前验证四项，部署后检查运行状态 |
| 四摄 RAM 验证与拍照 | `bash scripts/build.sh camera … [--ram-fast\|--ram-still]` | [四摄文档](docs/camera-aux.md)、[帧率](docs/camera-performance.md)及 [`tools/camera/`](tools/camera/README.md) |
| 独立外设/组件 | `scripts/build.sh {modemmanager\|voice\|peripherals} …` | 分别构建 ModemManager、通话模块和 Hall/NFC 外设模块 |
| NFS 文件共享 | 普通和服务器版 Phosh 均预装，默认关闭 | [配置共享并启动服务](docs/server.md#nfs-文件共享) |
| 已运行 Ubuntu 上的工具 | [安装服务器工具](docs/server.md#在线安装) | 补齐用户态工具或 Docker 插件，保留运行内核 |

保留每组内核、DTB、initramfs、模块、构建编号、源版本和 SHA-256。先跑 [QEMU 回归](docs/build.md#qemu-回归)，外置根使用 [`scripts/verify-phosh.sh`](scripts/verify-phosh.sh)。

[本轮回归结果](docs/validation.md#12-月-16-日构建脚本与服务器回归) · [构建磁盘维护](docs/build.md#构建磁盘维护) · [SSH 与系统配置](docs/build.md#系统配置与连接)

## 实机验证顺序

1. 重新核对型号、底包、解锁状态、当前槽位、镜像摘要、预期日志与回退材料。首次开机、唤醒和重启恢复需要看屏时，分别提前确认机主在场。
2. 默认使用 Bootloader Fastboot 的 `fastboot boot` 临时加载。[普通 RAM 探针](docs/build.md#实机验证顺序)的 180 秒计时从 initramfs 开始，早期卡死可能需要现场按键。
3. 外置根只接受 USB 总线的 ext4 分区，GPT 分区名为 `salami_phosh_usb`。先以 `ro,noload` 核验标记与 init，跳过同名内置盘。完整 Ubuntu 接管后自行关机或重启。

## 外置救援与内置安装

完整系统正常关机后再拔 OTG，随后核对当前槽完成开机。内置版优先回退到 [k2](docs/full-2026-12-15.md)，另保留 [link6](docs/stable-2026-12-15.md) 和 [12 月 13 日组](docs/boot-a-2026-12-13.md)。[外置救援与安装记录](docs/build.md#外置救援与内置安装) · [原厂加密备份](backups/README.md)

**恢复 ColorOS 会清除 Ubuntu 数据**，需恢复原厂 `boot_a` 并格式化 `userdata`。内置部署、切槽、刷写、擦除、分区调整、锁定状态和底包变更均需当次明确授权。原始备份、私钥、设备标识与含密码哈希的个人根归档只在本机受控保存。

## 参考工程和取舍

| 工程 | 用途与适用范围 |
|---|---|
| `references/oneplus11-mainline-linux` | 固定到 `f0dde104e823232dd484c0087749482767492068`。沿用 Linux 7.3.5 补丁、Salami 设备树、Android v4 启动镜像封装、GPU 固件只读导入、Wi-Fi 板级配置和音频配置。 |
| `references/salami-mainline` | 对照 v7.3 的面板、触控和无线补丁。其启动配置使用固定的内置 Btrfs 根分区。 |
| `references/ubuntu-oneplus-salami` | 对照 Ubuntu ARM64 软件源和 ALSA 包。其 Android 15 镜像使用不同的设备树和分区布局。 |
| `references/oneplus-negroni-arch-linux` | 参考离线校验、USB 诊断、保留 `super` 等原厂分区的做法。其板级配置面向一加 10 Pro。 |
| [`references/salami-bootchain`](references/salami-bootchain) | 启动实验档案。记录 CPH2449 的启动镜像布局、DTBO 匹配、USB 日志、Wi-Fi 和音频调试。[基带与 CDSP 记录](https://github.com/fpestudios48/salami-bootchain/blob/439677df472778d5ac07a5b32b496a81a49eb048/docs/modem-remoteproc.md)区分了 CDSP 固件加载失败和基带反复重启。 |
| [`references/salami-shell`](references/salami-shell) | Alpine 上基于 Sway 和 Qt 6/QML 的手机桌面。可对照手势、通知、[电源键与亮度恢复](https://github.com/fpestudios48/salami-shell/blob/fd29a7b67496e4ab3c1d646ceda78dc8510048f9/scripts/salami-power)、三段开关和相机界面。拍照依赖下方的相机项目。 |
| [`references/salami-camera-cphy`](references/salami-camera-cphy) | 高通 CAMSS C-PHY 补丁、IMX890 主摄驱动、S5K3P9 前摄配置，以及 RAW10 采集、对焦和 HDR 工具。移植前先核对[主摄 I²C 地址和六路供电](https://github.com/fpestudios48/salami-camera-cphy/blob/37cf951f1d4771248b9f2a88a5d264e7b994468b/docs/imx890-power-rails.md)。 |

[fpestudios48](https://github.com/fpestudios48) 的以上三个项目仅供对照。作者的 Linux 7.3-rc5 实测结果仍需在本机 PHB110、ColorOS 15 831 和 Linux 7.3.5 上复验。本项目继续使用 Phosh/Phoc。

构建时用 `git archive` 在输出目录中展开固定提交，再应用本项目的启动与设备补丁。固件服务在手机上临时建立只读 `vendor_a` 映射，将匹配的 GPU 固件复制到 Ubuntu。Phosh 构建包含 GPU IOMMU 重试、渲染节点选择、音频 UCM、拓扑和 TFA9873 功放驱动。蜂窝 NV 原件保存在原厂分区，Ubuntu 使用两级副本。

[项目档案与试验分支](docs/archive.md) · [源码归档](docs/source-archive.md) · [Sailfish OS 可借鉴的设计](TODO.md#sailfish-os-可借鉴的设计)
