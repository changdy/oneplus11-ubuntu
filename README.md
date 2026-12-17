# OnePlus 11 Ubuntu + Phosh

[项目档案与恢复材料](docs/archive.md) · [源码归档](docs/source-archive.md) · [当前进度](docs/status.md) · [构建](#构建) · [验证记录](docs/validation.md)

目标设备为 Bootloader 已解锁的国行一加 11 `PHB110`（`salami`）。参考项目基于 ColorOS 16，本机使用 ColorOS 15 `PHB110_15.0.0.831(CN01)`，已实测从外置 U 盘进入 Phosh，正常关机后回到 ColorOS 原 A 槽。系统使用 Linux `7.3.5` 的 Salami 补丁栈、Ubuntu 26.04 LTS ARM64（`resolute` 及其更新仓库）、Phosh 和 Phrog 登录界面。

**PHB110 当前 A 槽为 [12 月 16 日中断分流版 `split1`](docs/phb110-irq-2026-12-16.md)**。长期稳定性待验。回退优先使用 [完整模块整合版 `phb110-stable-2026.12.15.1`](docs/full-2026-12-15.md)，另保留 [`link6`](docs/stable-2026-12-15.md)。根盘上的 [IMS 开机修复](docs/phb110-ims-boot-2026-12-15.md)、[80% 限充开关](docs/charge-limit.md)和 [Docker 启动入口](docs/server.md#内置版容器网络)独立安装。只换启动镜像不会更新这三项。

另保留 [F1.1 + USB](docs/phb110-f1-1-2026-12-14.md#主线组合与重建) 和 [F1.1 + NCM](docs/phb110-usb-2026-12-14.md#晚间高速传输重置与内核修复) 两组实验，分别使用 `--f11-usb` 和 `--f11-ncm` 构建。二者的合并镜像均只通过离线验证，勿将对应的拨杆包或显示脚本与内置版混用。

2026 年 12 月 5 日，这台测试机完成内置单系统安装。普通开机从 A 槽进入 Ubuntu，根文件系统是原厂约 456.2 GiB `userdata` 上的 ext4。内屏 Phosh 已使用 Adreno，双扬声器、双麦、蓝牙扫描、熄屏 Wi-Fi 和 4G 数据及重连在当日通过真机验收。12 月 14 日实测 LTE 重连与正常重启后的 IMS 注册已恢复，蜂窝外网 HTTPS 仍超时。5G 实际数据仍待验收。[当前进度](docs/status.md) · [内置安装与回退记录](docs/validation.md#12-月-5-日单系统-userdata-安装)

这台建档电脑用 USB 数据线建立 NCM 链路。在仓库根目录打开 PowerShell，可使用本机已有的客户端密钥和已核验的手机主机公钥连接。

```powershell
ssh -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=build/userdata-install-20261205/ready-c/usb-known-hosts -i build/phosh-adsp-numeric-ssh-20261204T145126Z/client/ssh_ed25519 salami@192.168.77.2
```

同一局域网内也可通过 Wi-Fi SSH。先从 USB SSH 用 `ip -4 -o addr show dev wlp1s0 scope global` 查看手机当前地址，再把连接地址改为该 Wi-Fi 地址，同时加 `-o HostKeyAlias=192.168.77.2` 校验原主机公钥。当前手机的熄屏策略保留背光超时，关闭自动挂起和 Wi-Fi 省电。内置安装上可用 `sudo bash scripts/keep-wifi-on-screen-off.sh wlp1s0` 复现。

**重建当前手机的 `boot_a`** 请按[分流版复验入口](docs/phb110-irq-2026-12-16.md#离线复验)使用 `--full` 和 `--irq-split`，对照[配套清单](config/phb110-split1-20261216.sha256)核验，整分区 SHA-256 前缀为 `295225e10b80`。[12 月 13 日修复版](docs/boot-a-2026-12-13.md)保留作构建基础和回退。下方的通用 `phosh` 构建用于外置系统。

恢复 12 月 11 日的旧系统时，请使用[当日配套的启动镜像与加密根归档](docs/reflash-2026-12-11.md)。旧根归档缺少现机启动时校验的 Iris v3 配置。

将手机用作服务器时，可按需安装运维工具、Python 虚拟环境、Docker Engine 和插件。安装方法、真机验证及容器联网限制见[服务器环境](docs/server.md)。

[实机与虚拟机验证](docs/validation.md) · [原厂加密备份](backups/README.md) · [原厂 ADSP 固件](docs/firmware.md) · [COS15 蜂窝数据、通话与短信](docs/cellular.md)

## 参考工程和取舍

| 工程 | 用途与适用范围 |
|---|---|
| `references/oneplus11-mainline-linux` | 固定到 `f0dde104e823232dd484c0087749482767492068`。沿用 Linux 7.3.5 补丁、Salami 设备树、Android v4 启动镜像封装、GPU 固件只读导入、Wi-Fi 板级配置和音频配置。 |
| `references/salami-mainline` | 对照 v7.3 的面板、触控和无线补丁。其启动配置使用固定的内置 Btrfs 根分区。 |
| `references/ubuntu-oneplus-salami` | 对照 Ubuntu ARM64 软件源和 ALSA 包。其 Android 15 镜像使用不同的设备树和分区布局。 |
| `references/oneplus-negroni-arch-linux` | 参考离线校验、USB 诊断、保留 `super` 等原厂分区的做法。其板级配置面向一加 10 Pro。 |
| [`references/salami-camera-cphy`](references/salami-camera-cphy) | 高通 CAMSS C-PHY 补丁、IMX890 主摄驱动、S5K3P9 前摄配置，以及 RAW10 采集、对焦和 HDR 工具。移植前先核对[主摄 I²C 地址和六路供电](https://github.com/fpestudios48/salami-camera-cphy/blob/37cf951f1d4771248b9f2a88a5d264e7b994468b/docs/imx890-power-rails.md)。 |

构建时用 `git archive` 在输出目录中展开固定提交，再应用本项目的启动与设备补丁。固件服务在手机上临时建立只读 `vendor_a` 映射，将匹配的 GPU 固件复制到 Ubuntu。Phosh 构建包含 GPU IOMMU 重试、渲染节点选择、音频 UCM、拓扑和 TFA9873 功放驱动。蜂窝 NV 原件保存在原厂分区，Ubuntu 使用两级副本。

显示唤醒假死的对照使用 `SALAMI_RPMH_TRIAL=mdss` 构建 Phosh 候选。固定基带和面板配置，在显示驱动内保持父控制器的运行时电源引用。项目中三套一加 11 参考方案的根分区、显示和 A15 固件差异，以及四份实际启动镜像的逐项核验，见[刷机包对照](docs/validation.md#12-月-8-日项目内一加-11-刷机包对照)和[候选验证](docs/validation.md#12-月-8-日-salami-显示驱动候选与模拟回归)。

## 构建

克隆项目后，初始化构建所需的参考仓库。其余子模块可按需初始化。

```sh
git submodule update --init references/oneplus11-mainline-linux
```

在 Linux 文件系统上使用 Ubuntu 构建。ARM64 主机可直接构建。x86-64 Linux 可交叉构建，构建完整根文件系统时还需要启用带 `F` 标志的 ARM64 QEMU `binfmt_misc`。构建需要联网读取固定 Git 源和签名校验的 Ubuntu 软件源。

```sh
sudo apt-get update
sudo apt-get install git build-essential bc bison flex libssl-dev libelf-dev \
    pahole pkg-config patch python3 openssl dpkg-dev ubuntu-keyring ca-certificates \
    busybox-static alsa-utils alsa-topology-conf m4 mmdebstrap xz-utils zstd
```

在 x86-64 上另装 `gcc-aarch64-linux-gnu`、`binutils-aarch64-linux-gnu`。构建完整系统还需 `qemu-user-static`、`binfmt-support` 和 `arch-test`。检查 `/proc/sys/fs/binfmt_misc/qemu-aarch64` 已启用且包含 `F` 标志。从可信的 Ubuntu ARM64 `busybox-static` 软件包解出 `busybox`，将绝对路径放入 `SALAMI_ARM64_BUSYBOX` 环境变量。使用 `sudo` 构建时也传入这个变量。

```sh
# 只构建 RAM 探针。每次构建指定一个尚不存在的输出路径。
bash scripts/build.sh probe "$HOME/salami-probe"
```

完整根文件系统使用本地账户 `salami`。在终端输入自选密码，由 OpenSSL 生成哈希。每个根文件系统归构建者个人使用，压缩包中含该账户的密码哈希。

```sh
umask 077
openssl passwd -6 > "$HOME/salami-password.hash"
sudo env SALAMI_PASSWORD_HASH_FILE="$HOME/salami-password.hash" \
    SALAMI_ARM64_BUSYBOX="${SALAMI_ARM64_BUSYBOX:-}" \
    bash scripts/build.sh phosh "$HOME/salami-phosh"
```

构建通过检查后，`artifacts/` 会包含启动镜像、`SHA256SUMS`、源版本和构建编号。Phosh 构建还会输出 `rootfs.tar.xz`、软件包清单和匹配的内核 `.deb`。`SALAMI_REFERENCE` 可指向另一处包含固定提交的本地参考仓库。

Phosh 根文件系统构建会先在临时 ARM64 Ubuntu 根里从 `resolute` 签名源码编译带[窗口预览修复](docs/phosh-preview-2026-12-17.md)的 `phosh`、`phosh-common`、`phoc` `0.54.0-1+salami.preview1`，通过后再装入镜像；所以构建需要可用的 Ubuntu 软件源，x86-64 主机会通过 QEMU 运行这段编译。编译在 bootstrap 根副本中进行，完成后删除，不把编译依赖留在交付镜像里。已有经校验的候选包时，可在构建命令的 `env` 参数中加 `SALAMI_PHOSH_PREVIEW_DIR="$dir"`（目录含三个 deb 和 `SHA256SUMS`）跳过重编。候选包缺失、版本不符或基础镜像不是 `0.54.0-1` 时构建直接失败，不会悄悄退回发行版包。`JOBS` 可限制这段编译使用的并行度。

Phosh 的内核包使用 UTC 构建时间区分版本。更新或回退时，先在外置 Ubuntu 安装对应的内核包，再用同一构建的 `boot-phosh-usb.img` 临时启动。保留上一套内核包和启动镜像，方便恢复。

#### 构建磁盘维护

`build.sh` 在创建输出目录前检查可用空间，RAM 探针默认至少 12 GiB，Phosh 默认至少 24 GiB。`SALAMI_MIN_FREE_GIB` 可调整门槛。WSL 从 `/mnt/<盘符>/` 下的仓库构建时，脚本也检查该 Windows 卷。若 VHDX 在另一块盘，或仓库在 WSL 的 ext4 内，通过 `SALAMI_HOST_DISK_PATH` 指定 VHDX 所在的卷，例如在 Phosh 的 `sudo env` 参数中加入 `SALAMI_HOST_DISK_PATH=/mnt/c`。大批并行构建前还需按各任务的峰值预留空间。

保留当前真机验收基线、上一套可回退镜像、待试机候选和验证日志。旧构建退役且相关测试结束后，先预览可回收空间，再按需清理。脚本在核对 `artifacts/SHA256SUMS` 后移除指定构建的内核编译目录和已展开的根文件系统，保留交付归档、源码和日志。仍需用于 QEMU、临时内置根或内置安装器的构建应保留 `work/`。

```sh
sudo bash scripts/prune-build-work.sh /path/to/retired-build
sudo bash scripts/prune-build-work.sh --apply /path/to/retired-build
```

QEMU 测试结束后保留串口日志，回收测试用的解包根和临时虚拟盘。本机可在 `build/host/wsl-distro/ext4.vhdx` 超过 200 GiB 或 C 盘可用空间低于 40 GiB 时安排整理。清理一批文件后，先确认专用发行版内的构建和 QEMU 均已停止，再从 PowerShell 回收 Windows 空间。使用 `wsl --help` 中提供 `--compact` 的版本。[WSL 原生压缩命令](https://github.com/microsoft/WSL/blob/master/localization/strings/en-US/Resources.resw)

```powershell
wsl -d SalamiBuild-Ubuntu -u root -- fstrim -v /
wsl --terminate SalamiBuild-Ubuntu
wsl --manage SalamiBuild-Ubuntu --compact
Get-Item build/host/wsl-distro/ext4.vhdx | Select-Object Name, Length
```

Phosh 构建会同时安装 [日常应用清单](config/phosh-apps.txt) 中的 Ubuntu 软件包、Mozilla 签名源的 ARM64 Firefox，以及校验过发布方 SHA-256 的 LocalSend 1.19.0。已运行 Ubuntu 的 ARM64 手机可从仓库根目录执行 `sudo bash scripts/install-phosh-apps.sh` 安装同一套应用。Firefox 和 LocalSend 也会在 Phosh 的手机适配筛选下显示。GNOME Camera 随镜像安装，摄像头拍照和录像另行验收。[Mozilla 安装说明](https://support.mozilla.org/en-US/kb/install-firefox-linux) · [LocalSend 发布校验值](https://github.com/localsend/localsend/releases/expanded_assets/v1.19.0)

截屏组合键候选配置把同时按下的电源键和音量下键映射到 Phosh 默认的 `Shift` + `PrtSc`。截图保存在用户图片目录的 `Screenshots` 子目录。 [验证进度](docs/validation.md#12-月-6-日-phosh-截屏组合键)

Phosh 包含 OpenSSH。需要开机后远程登录时，在构建命令的 `env` 参数中传入 `SALAMI_SSH_AUTHORIZED_KEYS_FILE`，指向电脑的 SSH 公钥文件。生成的镜像会启用 `ssh.service`，首次启动时生成主机密钥。使用对应私钥运行 `ssh -i <私钥文件> salami@<手机地址>`。本机 Phrog 仍使用构建时设置的密码。

Salami 的 WCN7850 需要本机原厂蓝牙地址完成控制器注册。可在 ColorOS 开启蓝牙后查询 `persist.vendor.service.bdroid.bdaddr`。这台 PHB110 的属性记录为空，已从同一设备校验过的 ColorOS 备份取得 Android 安全设置保存的蓝牙地址，并通过 BlueZ 上电和扫描验证。将地址保存在 Ubuntu 的 `/var/lib/salami/bluetooth-address`，权限设为 `0600`。设备服务在 HCI 出现时读取该文件。

验证真机 USB-C 主机和外置根时，设置 `SALAMI_ADSP_FIRMWARE_DIR`，构建带匹配原厂 ADSP 的探针和 Phosh 镜像。用同次 Phosh 构建生成的根文件系统准备外置盘。提取目录、日志和回退流程见 [原厂 ADSP 固件准备](docs/firmware.md)。

在 PHB110 `PHB110_15.0.0.831(CN01)` 的 Phosh 构建环境中设置 `SALAMI_VOICE_AUDIO=1`，用新的输出目录构建通话音频候选。构建从固定版本的本地 `ubuntu-oneplus-salami` 参考仓库校验拓扑和校准文件。可用 `sudo /usr/lib/salami/voice-audio --loopback --seconds 8` 检查 DSP 回环。复测外放时，等 IMS 注册、关闭普通媒体录放，运行 `sudo /usr/lib/salami/voice-audio --follow-call --seconds 30` 后拨号。助手会等到接通后启动通话收发两路，选通右扬声器，挂断时恢复混音器。首台 PHB110 已在临时镜像上听清电信客服播报。[实机听音记录](docs/validation.md#临时镜像听清电信客服播报)

## 实机验证顺序

1. 核对型号、底包、当前槽位和启动镜像 SHA-256，确认已进入 Bootloader Fastboot。用 `fastboot -s <序列号> boot boot-ramprobe.img` 临时启动。USB NCM 连接后，可以从 `http://192.168.77.2:8080/` 读取 `build-id.txt`、`compatible.txt`、`uname.txt` 和 `dmesg.txt`。探针的回退计时从 initramfs 开始运行后生效。
2. 在外置 USB 介质上准备一个空的 ext4 分区，把 **GPT 分区名**设为 `salami_phosh_usb`。Linux 电脑上核对挂载目标确实指向外置设备，校验 `rootfs.tar.xz` 后用 root 解包，保留数字属主、ACL 和扩展属性，例如 `sudo tar --numeric-owner --acls --xattrs --xattrs-include='*' -xpf rootfs.tar.xz -C <已核对的外置盘挂载点>`。解包完成后正常卸载外置盘。
3. 用 `fastboot -s <序列号> boot boot-phosh-usb.img` 临时启动。Fastboot 传输完毕后，把手机 USB-C 线换成已准备好的 OTG 外置盘。initramfs 等待约 45 秒，只会尝试从 USB 总线上的指定分区启动，并检查镜像标记。测试 Phrog 登录、Phosh 会话、触控、软键盘、GPU 和 Wi-Fi。完成后关机，拔盘，再从原启动槽开机。

本机已验证 OTG 供电、外置根、内屏触控登录和 Wi-Fi SSH。USB-C 主机供电经原厂 ADSP 和 PMIC GLINK 控制，UCSI 负责切换 USB 角色，这些依赖要在挂载根前就绪。实机回退基线是 `phosh-adsp-f0dde104-20261204T145934Z`，启动包 SHA-256 为 `45f2432d952f9431e08e655e77950050ddb495b5c81f1bdbc7b5351097eea900`。保留该启动包及其配套、可登录的 U 盘。[12 月 5 日现场复核](docs/validation.md#12-月-5-日-cos15-内刷前复核)

排查黑屏时，可在运行 `scripts/build-rpmh-ram-trial.sh` 的环境中设置 `SALAMI_TRIAL_RESET=8min`，产物 `trial-reset.txt` 会记录 `8min`。用 `fastboot boot` 临时启动该只读镜像，早期日志出现 `salami-trial-reset: armed` 表示内核定时器已就绪，从本次 Linux 开机计时。正常情况下 systemd 在第 180 秒请求返回。若到第 480 秒仍在运行试验内核，它会直接请求紧急复位。复位后由当前槽启动，这台手机会回到 A 槽的日常 Ubuntu。首次上机需有人能按键恢复，以验证真机在故障时的复位能力。[八分钟复位的验证记录](docs/validation.md#12-月-8-日只读试机的八分钟自动复位)

该组合用于复验长熄屏后显示是否仍会连带阻塞存储。[真机调用栈与驱动对照](docs/validation.md#12-月-8-日显示等待与-ufs-阻塞对照)

## 外置救援与内置安装

内置安装已完成。以下流程保留供同机回退、重建和经过授权的内置操作参考。试用或救援时使用 RAM 探针与外置根。[现机恢复路径](docs/validation.md#这台-phb110-的回退路径)

目标设备为国行 PHB110 / 22811，底包为 `PHB110_15.0.0.831(CN01)`。COS16 参考安装器会格式化 `linux_root` 和 `linux_home`，最后写 `boot_a`。本项目的 `boot-phosh-usb.img` 只接纳 USB 总线的 ext4 根，给内置分区取同名也会被跳过。将这个镜像直接写到手机的 boot 分区，仍然依赖外置盘。[参考安装器](references/oneplus11-mainline-linux/tools/install-clean-system.sh) · [本项目的根盘筛选](patches/usb-root.patch)

1. **留好退路。** 在原厂 Android 核对型号、项目号和底包。在 Bootloader Fastboot 复读 `getvar unlocked`、`getvar current-slot` 及双方槽位状态，记录当次设备序列号供 `fastboot -s` 选机。本机已从原 A 槽成功返回 ColorOS。已保存在本地并验签同构建指纹的官方 831 完整 OTA，从中重建的五份启动镜像在签名覆盖范围内与 A 槽备份逐字节相同。原厂归档和解密密钥需独立保存。机主已确认本次跳过空白机的个人数据备份。[原厂备份及恢复范围](backups/README.md) · [完整 OTA 校验记录](docs/firmware.md#831-完整-ota-校验)
2. **先在原厂布局临时启动只读候选。** 在这台 PHB110 上，带早期 UFS PHY 驱动的 7.3.5 候选已通过 USB 报告六个 UFS 盘均只读，十二段 GPT 与本机原厂备份匹配。复测时保持数据线直连，核对机型、底包、解锁状态、槽位和镜像哈希，启动日志采集，再从 Bootloader 执行 `fastboot -s <当前序列号> boot <boot-ufs-trial.img>`。检查报告末行 `STOCK verified six LUNs`，并用 ADB 确认原 A 槽重新开机。[实机记录和镜像校验值](docs/validation.md#12-月-5-日真机只读-ufs-试启动)
3. **在救援盘上排演首次联网。** 用备用 U 盘承载候选用户空间，保留原盘。把这台电脑的 SSH 公钥及手机专用 NetworkManager 配置安全地预置到候选，检查 SSH 已启用、配置为开机自动连接且不依赖图形登录。冷启动后从电脑建立新 SSH，锁屏后重新连接。若更换 SSH 主机密钥，在手机上核对新指纹。如果 Wi-Fi 未连上，现场用屏幕、触控进入 Phosh，或关机后读取外置盘 journal。
4. **确定内置空间后才写入。** 在真正改盘前给出本机具体分区、起止 LBA、数据损失和恢复方案，取得当次授权。COS16 参考布局会清空原 Android 用户数据。把 GPT 写回只能恢复边界，个人数据需独立恢复。USB 盘和 UFS 的 `/dev/sdX` 会随启动方式变化，本机已出现重排。按实际总线路径和分区身份确认目标。只写批准的范围，保留 `super`、基带、校准和原厂引导链。
5. **分两次验证根和启动槽。** 写入并回读校验专用根分区后，先用 `fastboot -s <序列号> boot <内置候选.img>` 临时加载，从 `findmnt /`、sysfs 和 PARTUUID 确认真正使用了内置根。验收冷启动、现场解锁和滑动、熄屏后新建 Wi-Fi SSH、重启后自动联网。通过后再决定是否固化 boot、具体槽位和回退镜像；届时按批准的单一槽位写入、回读并核对 SHA-256。A/B 槽与 GPT、`userdata` 的恢复范围不同。[Android 槽位与启动状态](https://source.android.com/docs/core/ota/ab#slots)

已验收的方案沿用原 GPT，在整个 `userdata` 上创建 ext4 并使用 `boot_a`。此前模拟过的 64 GiB 并存布局未应用到真机。`scripts/build-ufs-trial.sh FIELD_BUILD STOCK_BOOT_GPT_DIR FIELD_EXT4 NEW_OUTPUT` 组装本机的只读试启动镜像，`scripts/build-userdata.sh BASE_BUILD TESTED_ARTIFACTS NEW_OUTPUT [REUSE_USERDATA_ARTIFACTS]` 用已验收的固定镜像组生成内置安装器和常驻镜像。两条入口均检查本次基线的哈希，产物包含受控数据，仅用于本机。[只读候选及实测](docs/validation.md#12-月-5-日真机只读-ufs-试启动) · [单系统安装证据](docs/validation.md#12-月-5-日单系统-userdata-安装)

**临时启动失败时**，完整 Ubuntu 优先正常关机，断电后拔 OTG，再启动当前槽中的系统。早期卡死时可按一加 11 手册同时长按电源键和音量上键约 10 秒强制关机。当前 A 槽会正常启动内置 Ubuntu。从此状态恢复 ColorOS 需用原厂备份恢复 `boot_a`，并经原厂 Recovery 格式化 `userdata`，届时 Ubuntu 数据会被清除。[现机恢复路径](docs/validation.md#这台-phb110-的回退路径) · [一加 11 官方手册，第 6 页](https://service.oneplus.com/content/dam/support/user-manuals/common/OnePlus_11_5G_User_Manual_EN.pdf#page=6)
