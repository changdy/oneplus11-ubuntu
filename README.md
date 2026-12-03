# OnePlus 11 Ubuntu + Phosh

目标设备为 Bootloader 已解锁的国行一加 11 `PHB110`（`salami`）。参考项目基于 ColorOS 16，本机使用 ColorOS 15 `PHB110_15.0.0.831(CN01)`，已实测 RAM 探针启动和自动返回安卓。系统使用 Linux `7.3.5` 的 Salami 补丁栈、Ubuntu 26.04 LTS ARM64（`resolute` 及其更新仓库）、Phosh 和 Phrog 登录界面。

第一次启动 RAM 探针，验证内核、设备树和 USB 调试。完整桌面接着从 USB-C 外置介质启动。两个流程都使用 Fastboot 临时启动，保留手机的分区布局、Android 数据和原厂启动分区。外置介质切换需要在真机上验收。

[实机与虚拟机验证记录](docs/validation.md) · [原厂加密备份与解包说明](backups/README.md) · [原厂 ADSP 固件准备](docs/firmware.md)

## 参考工程和取舍

| 工程 | 本工程采用的部分 |
|---|---|
| `references/oneplus11-mainline-linux` | 固定到 `f0dde104e823232dd484c0087749482767492068`。沿用 Linux 7.3.5 补丁、Salami 设备树、Android v4 启动镜像封装、GPU 固件只读导入、Wi-Fi 板级配置和音频配置。 |
| `references/salami-mainline` | 对照 v7.3 的面板、触控和无线补丁。其启动配置使用固定的内置 Btrfs 根分区。 |
| `references/ubuntu-oneplus-salami` | 对照 Ubuntu ARM64 软件源和 ALSA 包。其 Android 15 镜像使用不同的设备树和分区布局。 |
| `references/oneplus-negroni-arch-linux` | 参考离线校验、USB 诊断、保留 `super` 等原厂分区的做法。其板级配置面向一加 10 Pro。 |

构建时用 `git archive` 在输出目录中展开固定提交，再应用 USB 启动补丁。参考目录可独立更新。固件服务在手机上临时建立只读 `vendor_a` 映射，把该机的固件复制到外置根文件系统。首版包含音频 UCM 和拓扑，实际音频还依赖与本机匹配的 DSP 固件和真机验证。基带 EFS 与校准内容留在手机的原厂分区。

## 构建

克隆项目后，初始化构建所需的参考仓库。其他三个子模块用于移植对照，可按需初始化。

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

## 实机验证顺序

1. 核对型号、底包、当前槽位和启动镜像 SHA-256，确认已进入 Bootloader Fastboot。用 `fastboot -s <序列号> boot boot-ramprobe.img` 临时启动。USB NCM 连接后，可以从 `http://192.168.77.2:8080/` 读取 `build-id.txt`、`compatible.txt`、`uname.txt` 和 `dmesg.txt`。探针的回退计时从 initramfs 开始运行后生效。
2. 在外置 USB 介质上准备一个空的 ext4 分区，把 **GPT 分区名**设为 `salami_phosh_usb`。Linux 电脑上核对挂载目标确实指向外置设备，校验 `rootfs.tar.xz` 后用 root 解包，保留数字属主、ACL 和扩展属性，例如 `sudo tar --numeric-owner --acls --xattrs --xattrs-include='*' -xpf rootfs.tar.xz -C <已核对的外置盘挂载点>`。解包完成后正常卸载外置盘。
3. 用 `fastboot -s <序列号> boot boot-phosh-usb.img` 临时启动。Fastboot 传输完毕后，把手机 USB-C 线换成已准备好的 OTG 外置盘。initramfs 等待约 45 秒，只会尝试从 USB 总线上的指定分区启动，并检查镜像标记。测试 Phrog 登录、Phosh 会话、触控、软键盘、GPU 和 Wi-Fi。完成后关机，拔盘，再从原启动槽开机。

真机需先验证手机能给 U 盘供电并识别 U 盘。板级的 USB-C 主机供电经原厂 ADSP 固件和 PMIC GLINK 控制，USB 角色由 UCSI 驱动设置。对外置根文件系统启动，这些依赖需要在挂载根文件系统之前就绪。真机 Phosh 图形会话、内屏和触控仍待实测。
