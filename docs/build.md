# 构建、回归和现场验证

[返回首页](../README.md) · [环境](#构建环境) · [构建镜像](#构建镜像) · [QEMU](#qemu-回归) · [实机](#实机验证顺序) · [救援](#外置救援与内置安装) · [磁盘维护](#构建磁盘维护)

默认入口是 [`scripts/build.sh`](../scripts/build.sh) 的 RAM 探针和外置 Ubuntu。复现已安装的内置版请直接按 [split1 离线复验](phb110-irq-2026-12-16.md#离线复验)准备配套输入。试验版 [k1](phb110-split-server-2026-12-16.md) 仅限临时启动，不能刷写。

## 构建环境

在 Git 根目录执行命令。Windows 与 WSL 可以共用检出，输出目录放在 Linux 文件系统，每次指定一个尚不存在的目录。先看[可用空间与清理](#构建磁盘维护)。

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

QEMU 系统回归还要有 `qemu-system-aarch64`、`sfdisk` 和 `mke2fs`。在 Ubuntu 构建机上安装 `qemu-system-arm`、`fdisk`、`e2fsprogs`，x86-64 主机保留可用的 ARM64 binfmt 注册。

## 构建镜像

离线测试可省略固件。实测 USB-C 主机和 OTG 外置根时，先按[原厂 ADSP 固件准备](firmware.md#构建-adsp-探针)导出 `SALAMI_ADSP_FIRMWARE_DIR`，再构建探针和 Phosh 镜像。外置盘使用同次 Phosh 构建的根文件系统。

```sh
# 只构建 RAM 探针。每次构建指定一个尚不存在的输出路径。
bash scripts/build.sh probe "$HOME/salami-probe"
```

完整根文件系统使用本地账户 `salami`。在终端输入自选密码，由 OpenSSL 生成哈希。每个根文件系统归构建者个人使用，压缩包中含该账户的密码哈希，禁止提交或分发。

```bash
umask 077
phosh="$HOME/salami-phosh"
openssl passwd -6 > "$HOME/salami-password.hash"
sudo env SALAMI_PASSWORD_HASH_FILE="$HOME/salami-password.hash" \
    SALAMI_ARM64_BUSYBOX="${SALAMI_ARM64_BUSYBOX:-}" \
    SALAMI_ADSP_FIRMWARE_DIR="${SALAMI_ADSP_FIRMWARE_DIR:-}" \
    SALAMI_SERVER="${SALAMI_SERVER:-0}" \
    bash scripts/build.sh phosh "$phosh"
sudo bash -c 'cd "$1/artifacts" && sha256sum --strict -c SHA256SUMS' bash "$phosh"
```

如需外置服务器版，先执行 `export SALAMI_SERVER=1` 再运行上面的 Phosh 命令，下一次构建普通版前 `unset SALAMI_SERVER`。该选项仅可用于 `phosh`。要复现实测的服务器构建及编译器环境，按[服务器构建记录](phb110-server-2026-12-16.md#构建与复验)操作。

### 可选硬件开关与子命令

以下环境变量仅作用于 `phosh` 构建，默认均为 `0`，不改变既有 `probe` / `phosh` 默认产物和 `split1` / `k2` 基线：

- `SALAMI_CAMERA=1`：向内核与设备树集成 PHB110 主摄 IMX890 及 30 fps 交付补丁（`CONFIG_VIDEO_IMX890=m`、`CONFIG_VIDEOBUF2_DMA_CONTIG=m`）。若同时设置 `SALAMI_CAMERA_ODM_DIR` 指向含三份已校验 COS15 `.831` `com.qti.sensormodule.*.bin` 的本机目录，会在独立工作目录提取生成私有 `phb110-modes.h`、树外编译 `phb110-aux.ko` 并重封进内核 `.deb`（不会把原厂二进制或私有寄存器表写入内核源码或 Git）。
- `SALAMI_VOICE_RECOVERY=1`（需同时 `SALAMI_VOICE_AUDIO=1`）：在通话驱动基础上合入 `salami-voice-{graph-guard,cal-guard,graph-close}.patch`。
- `SALAMI_NFC=1`：向内核与设备树集成 NXP SN110T NFC（`config/salami-nfc-trial.dtsi` 及 `salami-sn110-*.patch`）。

`scripts/build.sh` 同时提供统一子命令入口（直接透传参数至对应脚本）：

```sh
bash scripts/build.sh camera BASE1 STABLE_DIR NEW_OUTPUT [--ram-fast|--ram-still|...]
bash scripts/build.sh modemmanager UBUNTU_SOURCE_DIR STOCK_ARM64_DEB MESON_CROSS NEW_OUTPUT
bash scripts/build.sh voice BASE REPAIRED_BUILD NEW_OUTPUT
bash scripts/build.sh peripherals PHOSH_BUILD_DIR NEW_MODULE_DIR [--hall-runtime]
```

全部内核及用户态补丁状态见 [patches/README.md](../patches/README.md)。外置驱动位于 `drivers/`，独立用户态工具（如四摄拍照/解码）位于 `tools/`。

构建通过检查后，`artifacts/` 会包含启动镜像、`SHA256SUMS`、源版本和构建编号。Phosh 构建还会输出 `rootfs.tar.xz`、软件包清单和匹配的内核 `.deb`。`SALAMI_REFERENCE` 可指向另一处包含固定提交的本地参考仓库。

Phosh 根文件系统构建会先在临时 ARM64 Ubuntu 根里从 `resolute` 签名源码编译带[窗口预览修复](phosh-preview-2026-12-17.md)的 `phosh`、`phosh-common`、`phoc` `0.54.0-1+salami.preview1`，通过后再装入镜像；所以构建需要可用的 Ubuntu 软件源，x86-64 主机会通过 QEMU 运行这段编译。编译在 bootstrap 根副本中进行，完成后删除，不把编译依赖留在交付镜像里。已有经校验的候选包时，可在构建命令的 `env` 参数中加 `SALAMI_PHOSH_PREVIEW_DIR="$dir"`（目录含三个 deb 和 `SHA256SUMS`）跳过重编。候选包缺失、版本不符或基础镜像不是 `0.54.0-1` 时构建直接失败，不会悄悄退回发行版包。`JOBS` 可限制这段编译使用的并行度。

Phosh 的内核包使用 UTC 构建时间区分版本。更新或回退时，先在外置 Ubuntu 安装对应的内核包，再用同一构建的 `boot-phosh-usb.img` 临时启动。保留上一套内核包和启动镜像，方便恢复。

普通版和服务器版均自动执行 [AppArmor 打包检查](../scripts/stage-phosh-apparmor.sh)。封装根文件系统前核对内核配置、ARM64 软件包、策略和服务启用状态。`artifacts/` 中的 `apparmor-packages.tsv` 和 `apparmor-files.sha256` 分别记录包版本和文件摘要，均纳入总校验清单。通用 QEMU 回归先校验解包内容，再运行镜像自带的 `/usr/lib/salami/verify-apparmor`。该检查仅在回归或手动调用时运行。

## QEMU 回归

`phosh` 指向上一步的构建目录。通用回归要提前创建日志目录，服务器回归会自行新建输出目录。保留 `work/` 直到复测结束。

```bash
logs=$(mktemp -d "$HOME/salami-qa.XXXXXXXX")
sudo bash scripts/verify-phosh.sh "$phosh" "$logs"
```

仅对 `SALAMI_SERVER=1` 的构建追加服务器测试。

```bash
sudo bash scripts/probes/server/run-qemu.sh "$phosh" "$logs/server"
```

[通用回归](../scripts/verify-phosh.sh)须拒绝同名非 USB 盘、缺失标记及目录型 init，校验测试盘未变，并从有效 USB 分区到达图形目标或登录提示。[服务器回归](../scripts/probes/server/run-qemu.sh)在临时副本上执行八项功能检查。模拟成功后仍要分别验证手机硬件、实屏和回退。

## GitHub Actions 自动检查与打包

2026-12-28 首次 [服务器版整包验证](https://github.com/changdy/oneplus11-ubuntu/actions/runs/52212179426)（`39725e1`）在模拟器已出现登录提示后超时。三种无效根盘拒绝、有效 USB 根切换、内盘只读提示和 AppArmor 强制访问检查均已通过。网络套件在首次启动生成 `node-xxxx` 主机名，旧验证只识别 `salami-phosh login:` 或图形目标。现仅在安装主机名脚本时额外接受四位小写十六进制后缀的登录提示。构建目录由 root 以 0700 创建，打包时在提权后展开内核和桌面包通配符，沿用文件白名单。本机用模拟日志验证 14 种情况，并测试打包筛选和缺少内核包时的失败路径。以上均为离线验证，不代表手机实屏和硬件验收。

仓库提供两套 GitHub Actions 工作流（均只使用公开上游源码与签名软件源，不包含任何私有原厂固件、设备标识或个人密钥）：

- **[CI](../.github/workflows/ci.yml)**：在推送 `main`、发起 PR 或手动触发时执行。先在 `ubuntu-24.04` 运行脚本/Python/YAML 语法检查、敏感文件防误提交、源码索引校验与套件打包烟测；涉及非文档改动时，自动在 `ubuntu-24.04-arm` 构建并校验 `boot-ramprobe.img` 上传为 14 天构建产物。
- **[Package & Release](../.github/workflows/package.yml)**：支持手动选择打包目标（`phosh-server`、`phosh`、`probe`、`suites`、`all`），可选开启主摄/NFC、是否随包附带通用 `rootfs.tar.xz`（初始账户与密码均为 `salami`，SSH 默认关闭）、是否运行 ARM64 QEMU 回归（`verify-phosh.sh`）以及是否生成 Draft Release。推送 `v*` 或 `phb110-release-*` 标签时自动执行全量打包、QEMU 回归并创建正式 GitHub Release（附统一 SHA-256 校验清单）。
- 辅助脚本位于 `scripts/ci/`：[`prepare-source-cache.sh`](../scripts/ci/prepare-source-cache.sh) 按 `scripts/build.sh` 固定提交预热 bare 源码缓存，[`free-runner-space.sh`](../scripts/ci/free-runner-space.sh) 在构建前保障 runner 磁盘空间，[`package-suites.sh`](../scripts/ci/package-suites.sh) 打包可复用的用户态服务套件。

## 系统配置与连接

Phosh 构建会同时安装 [日常应用清单](../config/phosh-apps.txt) 中的 Ubuntu 软件包、Mozilla 签名源的 ARM64 Firefox，以及校验过发布方 SHA-256 的 LocalSend 1.19.0。已运行 Ubuntu 的 ARM64 手机可从仓库根目录执行 `sudo bash scripts/install-phosh-apps.sh` 安装同一套应用。Firefox 和 LocalSend 也会在 Phosh 的手机适配筛选下显示。GNOME Camera 随镜像安装，摄像头拍照和录像另行验收。[Mozilla 安装说明](https://support.mozilla.org/en-US/kb/install-firefox-linux) · [LocalSend 发布校验值](https://github.com/localsend/localsend/releases/expanded_assets/v1.19.0)

截屏组合键候选配置把同时按下的电源键和音量下键映射到 Phosh 默认的 `Shift` + `PrtSc`。截图保存在用户图片目录的 `Screenshots` 子目录。 [验证进度](validation.md#12-月-6-日-phosh-截屏组合键)

Phosh 包含 OpenSSH。需要开机后远程登录时，在构建命令的 `env` 参数中传入 `SALAMI_SSH_AUTHORIZED_KEYS_FILE`，指向电脑的 SSH 公钥文件。生成的镜像会启用 `ssh.service`，首次启动时生成主机密钥。首次连接前在手机上核对主机公钥指纹，使用对应私钥登录。本机 Phrog 仍使用构建时设置的密码。

建档电脑使用 USB NCM，SSH 用户为 `salami`。本机专用路径见未入库的 `build/local/device-access.md`。在 PowerShell 中将 `$knownHosts`、`$identity` 分别设为已核验的主机公钥记录文件和客户端私钥路径，再执行下方命令。不要把密钥、个人地址或设备标识写进仓库和日志。

```powershell
ssh -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$knownHosts" -i $identity salami@192.168.77.2
```

同一局域网内也可通过 Wi-Fi SSH。先从 USB SSH 用 `ip -4 -o addr show dev wlp1s0 scope global` 查看手机当前地址，再把连接地址改为该 Wi-Fi 地址，同时加 `-o HostKeyAlias=192.168.77.2` 校验原主机公钥。当前手机的熄屏策略保留背光超时，关闭自动挂起和 Wi-Fi 省电。经授权在内置安装上可用 `sudo bash scripts/keep-wifi-on-screen-off.sh wlp1s0` 复现。 此设置仍可能出现[空闲断线](status.md)。

Salami 的 WCN7850 需要本机原厂蓝牙地址完成控制器注册。可在 ColorOS 开启蓝牙后查询 `persist.vendor.service.bdroid.bdaddr`。这台 PHB110 的属性记录为空，已从同一设备校验过的 ColorOS 备份取得 Android 安全设置保存的蓝牙地址，并通过 BlueZ 上电和扫描验证。将地址保存在 Ubuntu 的 `/var/lib/salami/bluetooth-address`，权限设为 `0600`。设备服务在 HCI 出现时读取该文件。

在 PHB110 `PHB110_15.0.0.831(CN01)` 的 Phosh 构建环境中设置 `SALAMI_VOICE_AUDIO=1`，用新的输出目录构建通话音频候选。构建从固定版本的本地 `ubuntu-oneplus-salami` 参考仓库校验拓扑和校准文件。可用 `sudo /usr/lib/salami/voice-audio --loopback --seconds 8` 检查 DSP 回环。复测外放前，取得当次通话授权、等待 IMS 注册并关闭普通媒体录放。运行 `sudo /usr/lib/salami/voice-audio --follow-call --seconds 30` 后拨号。脚本会等到接通后启动通话收发两路，选通右扬声器，挂断时恢复混音器。首台 PHB110 已在临时镜像上听清电信客服播报。[实机听音记录](validation.md#临时镜像听清电信客服播报)

显示唤醒假死的对照使用 `SALAMI_RPMH_TRIAL=mdss` 构建 Phosh 候选。固定基带和面板配置，在显示驱动内保持父控制器的运行时电源引用。项目中三套一加 11 参考方案的根分区、显示和 A15 固件差异，以及四份实际启动镜像的逐项核验，见[刷机包对照](validation.md#12-月-8-日项目内一加-11-刷机包对照)和[候选验证](validation.md#12-月-8-日-salami-显示驱动候选与模拟回归)。

另保留 [F1.1 + USB](phb110-f1-1-2026-12-14.md#主线组合与重建) 和 [F1.1 + NCM](phb110-usb-2026-12-14.md#晚间高速传输重置与内核修复) 两组实验，分别使用 `--f11-usb` 和 `--f11-ncm` 构建。二者的合并镜像均只通过离线验证，勿将对应的拨杆包或显示脚本与内置版混用。

## 实机验证顺序

**每次操作前**重新读取设备型号、项目号、底包、Bootloader 解锁状态和当前槽位，核对目标镜像 SHA-256、预期日志、配套模块及现场回退路径。首次启动、换插 OTG 和按键恢复需有人在场。首次开机、唤醒和重启恢复的实屏分别在触发前确认机主在场并说明观察内容。

1. 确认已进入 Bootloader Fastboot。用 `fastboot -s <序列号> boot boot-ramprobe.img` 临时启动。USB NCM 连接后，可以从 `http://192.168.77.2:8080/` 读取 `build-id.txt`、`compatible.txt`、`uname.txt` 和 `dmesg.txt`。普通 RAM 探针的 180 秒回退计时从 initramfs 开始运行后生效。
2. 在外置 USB 介质上准备一个空的 ext4 分区，把 **GPT 分区名**设为 `salami_phosh_usb`。Linux 电脑上核对挂载目标确实指向外置设备，校验 `rootfs.tar.xz` 后用 root 解包，保留数字属主、ACL 和扩展属性，例如 `sudo tar --numeric-owner --acls --xattrs --xattrs-include='*' -xpf rootfs.tar.xz -C <已核对的外置盘挂载点>`。解包完成后正常卸载外置盘。
3. 用 `fastboot -s <序列号> boot boot-phosh-usb.img` 临时启动。Fastboot 传输完毕后，把手机 USB-C 线换成已准备好的 OTG 外置盘。initramfs 等待约 45 秒，只接受 USB 总线上指定的 ext4 分区，先以 `ro,noload` 核对 `/etc/salami-phosh-release` 和 `/sbin/init`，再切换根文件系统。同名内置分区会被跳过。测试 Phrog 登录、Phosh 会话、触控、软键盘、GPU 和 Wi-Fi。完成后关机，拔盘，再从原启动槽开机。

本机已验证 OTG 供电、外置根、内屏触控登录和 Wi-Fi SSH。USB-C 主机供电经原厂 ADSP 和 PMIC GLINK 控制，UCSI 负责切换 USB 角色，这些依赖要在挂载根前就绪。外置救援基线是 `phosh-adsp-f0dde104-20261204T145934Z`，启动包 SHA-256 为 `45f2432d952f9431e08e655e77950050ddb495b5c81f1bdbc7b5351097eea900`。保留该启动包及其配套、可登录的 U 盘。[12 月 5 日现场复核](validation.md#12-月-5-日-cos15-内刷前复核)

### 诊断镜像的返回时间

排查黑屏时，可在运行 `scripts/build-rpmh-ram-trial.sh` 的环境中设置 `SALAMI_TRIAL_RESET=8min`，产物 `trial-reset.txt` 会记录 `8min`。用 `fastboot boot` 临时启动该只读镜像，早期日志出现 `salami-trial-reset: armed` 表示内核定时器已就绪，从本次 Linux 开机计时。正常情况下 systemd 在第 180 秒请求返回。若到第 480 秒仍在运行试验内核，它会直接请求紧急复位。复位后由当前槽启动，这台手机会回到 A 槽的日常 Ubuntu。首次上机需有人能按键恢复，以验证真机在故障时的复位能力。[八分钟复位的验证记录](validation.md#12-月-8-日只读试机的八分钟自动复位)

该组合用于复验长熄屏后显示是否仍会连带阻塞存储。[真机调用栈与驱动对照](validation.md#12-月-8-日显示等待与-ufs-阻塞对照)

以上 180 / 480 秒适用于这一组试验。[联合试验 k1](phb110-split-server-2026-12-16.md#候选镜像与边界)交接后的 systemd 返回为 360 秒、内核兜底为 480 秒。常规完整 Ubuntu 在 `switch_root` 后自行处理关机和重启，早期卡死可能需要按键恢复。

## 外置救援与内置安装

**内置升级** 使用 [PHB110 统一构建和升级](phb110-mobile.md)。下列单独重建启动镜像的流程用于核对内核。发布时还要配齐拨杆模块、SSC 启动程序、代理和 Phosh 设置，并检查上一版能否加载同一组外设。

**临时启动失败时**，完整 Ubuntu 优先正常关机，断电后拔 OTG，再启动当前槽中的系统。早期卡死时可按一加 11 手册同时长按电源键和音量上键约 10 秒强制关机。从当前 A 槽正常重启后，核对内置 Ubuntu 已启动。从此状态恢复 ColorOS 需用原厂备份恢复 `boot_a`，并经原厂 Recovery 格式化 `userdata`，届时 Ubuntu 数据会被清除。[现机恢复路径](validation.md#这台-phb110-的回退路径) · [一加 11 官方手册，第 6 页](https://service.oneplus.com/content/dam/support/user-manuals/common/OnePlus_11_5G_User_Manual_EN.pdf#page=6)

**重建当前手机的 `boot_a`** 请按[分流版复验入口](phb110-irq-2026-12-16.md#离线复验)使用 `--full` 和 `--irq-split`，对照[配套清单](../config/phb110-split1-20261216.sha256)核验，整分区 SHA-256 前缀为 `295225e10b80`。[12 月 13 日修复版](boot-a-2026-12-13.md)保留作构建基础和回退。

恢复 12 月 11 日的旧系统时，请使用[当日配套的启动镜像与加密根归档](reflash-2026-12-11.md)。旧根归档缺少现机启动时校验的 Iris v3 配置。

### 首次安装记录

以下是 12 月 5 日从原厂布局迁移时的流程。那时 A 槽仍能启动 ColorOS，现机 A 槽已改为 Ubuntu。内置部署、写入或擦除分区、切槽、重划 GPT 或 `userdata`、改变解锁状态或更换底包均需当次明确授权。

目标设备为国行 PHB110 / 22811，底包为 `PHB110_15.0.0.831(CN01)`。COS16 参考安装器会格式化 `linux_root` 和 `linux_home`，最后写 `boot_a`。本项目的 `boot-phosh-usb.img` 只接纳 USB 总线的 ext4 根，给内置分区取同名也会被跳过。将这个镜像直接写到手机的 boot 分区，仍然依赖外置盘。[参考安装器](../references/oneplus11-mainline-linux/tools/install-clean-system.sh) · [本项目的根盘筛选](../patches/usb-root.patch)

1. **留好退路。** 在原厂 Android 核对型号、项目号和底包。在 Bootloader Fastboot 复读 `getvar unlocked`、`getvar current-slot` 及双方槽位状态，仅在本地用当次设备序列号配合 `fastboot -s` 选机。本机已从原 A 槽成功返回 ColorOS。已保存在本地并验签同构建指纹的官方 831 完整 OTA，从中重建的五份启动镜像在签名覆盖范围内与 A 槽备份逐字节相同。原厂归档和解密密钥需独立保存。个人数据需另行备份。[原厂备份及恢复范围](../backups/README.md) · [完整 OTA 校验记录](firmware.md#831-完整-ota-校验)
2. **先在原厂布局临时启动只读候选。** 在这台 PHB110 上，带早期 UFS PHY 驱动的 7.3.5 候选已通过 USB 报告六个 UFS 盘均只读，十二段 GPT 与本机原厂备份匹配。复测时保持数据线直连，核对机型、底包、解锁状态、槽位和镜像哈希，启动日志采集，再从 Bootloader 执行 `fastboot -s <当前序列号> boot <boot-ufs-trial.img>`。检查报告末行 `STOCK verified six LUNs`，并用 ADB 确认原 A 槽重新开机。[实机记录和镜像校验值](validation.md#12-月-5-日真机只读-ufs-试启动)
3. **在救援盘上排演首次联网。** 用备用 U 盘承载候选用户空间，保留原盘。把这台电脑的 SSH 公钥及手机专用 NetworkManager 配置安全地预置到候选，检查 SSH 已启用、配置为开机自动连接且不依赖图形登录。冷启动后从电脑建立新 SSH，锁屏后重新连接。若更换 SSH 主机密钥，在手机上核对新指纹。如果 Wi-Fi 未连上，现场用屏幕、触控进入 Phosh，或关机后读取外置盘 journal。
4. **确定内置空间后才写入。** 在真正改盘前给出本机具体分区、起止 LBA、数据损失和恢复方案，取得当次授权。COS16 参考布局会清空原 Android 用户数据。把 GPT 写回只能恢复边界，个人数据需独立恢复。USB 盘和 UFS 的 `/dev/sdX` 会随启动方式变化，本机已出现重排。按实际总线路径和分区身份确认目标。只写批准的范围，保留 `super`、基带、校准和原厂引导链。
5. **分两次验证根和启动槽。** 写入并回读校验专用根分区后，先用 `fastboot -s <序列号> boot <内置候选.img>` 临时加载，从 `findmnt /`、sysfs 和 PARTUUID 确认真正使用了内置根。验收冷启动、现场解锁和滑动、熄屏后新建 Wi-Fi SSH、重启后自动联网。通过后再决定是否固化 boot、具体槽位和回退镜像。届时按批准的单一槽位写入、回读并核对 SHA-256。A/B 槽与 GPT、`userdata` 的恢复范围不同。[Android 槽位与启动状态](https://source.android.com/docs/core/ota/ab#slots)

已验收的方案沿用原 GPT，在整个 `userdata` 上创建 ext4 并使用 `boot_a`。此前模拟过的 64 GiB 并存布局未应用到真机。`scripts/build-ufs-trial.sh FIELD_BUILD STOCK_BOOT_GPT_DIR FIELD_EXT4 NEW_OUTPUT` 组装本机的只读试启动镜像，`scripts/build-userdata.sh BASE_BUILD TESTED_ARTIFACTS NEW_OUTPUT [REUSE_USERDATA_ARTIFACTS]` 用已验收的固定镜像组生成内置安装器和常驻镜像。两条入口均检查本次基线的哈希，产物包含受控数据，仅用于本机。[只读候选及实测](validation.md#12-月-5-日真机只读-ufs-试启动) · [单系统安装证据](validation.md#12-月-5-日单系统-userdata-安装)

## 构建磁盘维护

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
