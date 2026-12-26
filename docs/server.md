# 服务器环境

[常开服务器待办](../TODO.md#常开可靠性) · [八项能力对照](../TODO.md#服务器八项) · [Immich 与转码](../TODO.md#照片与视频) · [Immich 一键部署包](../immich/README.md) · [构建与回归](build.md#qemu-回归)

12 月 16 日，[split1 服务器联合版](phb110-split-server-2026-12-16.md)先通过 ARM64 QEMU，再在 PHB110 完整 Ubuntu 上一次启动通过 CPU 与 I/O 限速、SMB、WireGuard、Docker 双栈网络、Cockpit、ZRAM 和策略路由。手机已回到原 split1，新增功能未常驻。前期[独立测试和纯内存探针记录](phb110-server-2026-12-16.md)保留作对照。下方的在线工具安装脚本不会更换内核或开启这些内核选项。

## 12 月 25 日与普通 Linux 服务器的差距核对（只读）

09:04 经 USB NCM（`192.168.77.2`）只读采样，未改任何配置。`node-bf3d`，Linux `7.3.5-salami-phosh-adsp-rpmh-trial`，Ubuntu 26.04.1，`running`、零失败单元，本次启动约 1 h 12 min（07:29–07:52 间验收重启 5 次）。8 核、可见内存 14 GiB、ZRAM 2 GiB LZ4 未使用；根 `/dev/sda14` ext4 449 G 已用 8.1 G；cgroup v2 控制器 `cpuset cpu io memory hugetlb pids`；AppArmor 开、Docker 29.1.3（overlayfs、seccomp、cgroupns），当前无任何容器。Wi-Fi 5 GHz 160 MHz、-29 dBm、2401.9 Mbit/s，但 `iw reg get` 为 `country 00`（未设国家码）。电池 62 %、充电中、限充 80、循环 5 次，温度 22.9 °C，cpu7 中区 68.8 °C（空载）。

| 差距 | 现场证据 |
| --- | --- |
| 卡死不能自愈 | 无 `/dev/watchdog`，`RuntimeWatchdogUSec=0`；`CONFIG_HARDLOCKUP_DETECTOR` 未开，`softlockup_panic=0`、`hung_task_panic=0`（`panic=10`）；pstore 为空；无 BMC/IPMI 带外 |
| 存储单点、无健康指标 | 单颗 UFS，未找到 `life_time_estimation_*`/`pre_eol_info`，无 `smartctl`；无 RAID，业务数据无异机备份 |
| 无硬件虚拟化 | `/dev/kvm` 缺失，`HYP mode not available` |
| 监控/网络特性缺口 | `CONFIG_PSI` 已于 2026-12-26 `unified-psi` 启用；`HTB`、`CAKE`、`IPVLAN`、`VXLAN`、`BONDING` 未开；`MODULE_SIG`、`IMA` 未开 |
| 更新链 | 27 个 `+salami` 定制包（含 20 个 Ubuntu 同名包与 7 个项目专属包）；**2026-12-25 23:11 已对全部 20 个同名包执行 `apt-mark hold` 锁定**（清单见 [`config/salami-held-packages.txt`](../config/salami-held-packages.txt)），`apt-get -s dist-upgrade` 确认其余 87 个普通包可正常升级且零定制包被覆盖；`unattended-upgrades` 未安装；换内核仍需 Fastboot 写 `boot_a`，无启动菜单式自动回退 |
| 暴露面 | `PasswordAuthentication yes`；NFS 默认关但 `rpcbind` 在 `0.0.0.0:111` 监听；`salami_net_guard` 只挡蜂窝口 |
| 蜂窝备用出口 | ModemManager `state: failed`，`failed reason: sim-missing`（待确认卡是否在位） |
| 小问题 | avahi 找不到 `/services/salami-{ssh,smb,vnc}.service`（路径拼接错误，服务发现条目未发布）；`arm-smmu 3da0000` 探测 `-110`；`remoteproc2` 固件 `-2` |

### 软件支持缺口（09:08 只读复核 `/proc/config.gz` 与命令）

- **需改内核**：`VXLAN`、`GENEVE`、`IPVLAN`（k3s 默认 flannel VXLAN、Docker Swarm/overlay 不可用）；`PSI`、`CGROUP_MISC`（systemd-oomd、K8s 压力指标）；`FTRACE`、`KPROBES`，无 `/sys/kernel/btf`、`/sys/kernel/tracing`（bpftrace、perf 跟踪、Falco/Tetragon/Cilium 类 eBPF 工具）；`NET_SCH_HTB`、`NET_SCH_CAKE`、`NET_CLS_BPF`（tc 限速/QoS）；`MD_RAID1`/`RAID456` 未见、`DM_SNAPSHOT`、`DM_THIN_PROVISIONING`、`DM_INTEGRITY`、`DM_VERITY`、`BCACHE`（软 RAID、LVM 快照/精简卷）；`USERFAULTFD`、`CHECKPOINT_RESTORE`（CRIU 容器热迁移）；`SECURITY_LANDLOCK`；`ISCSI_TCP`、`TARGET_CORE`、`CEPH_FS`、`BLK_DEV_RBD`；`PPP`、`L2TP`、`MPTCP`；`F2FS_FS`、`ISO9660_FS`、`QFMT_V2`；`SMB_SERVER`（ksmbd，已有 Samba 可替代）。
- **已具备内核基础**：BTRFS、NTFS3、exFAT、EROFS、FUSE、OverlayFS、NBD、io_uring、KSM、THP、NUMA、IP_SET、IPVS、Macvlan、VLAN、TUN/TAP、WireGuard、NF_TABLES、多路由表、AUDIT、Seccomp、kexec_file、USB 网卡 RTL8152/AX88179/LAN78XX/R8169。
- **仅缺软件包（apt 可装）**：perf/strace/gdb/tcpdump/iperf3/fio/sysstat/iotop/mtr/nmap、podman/buildah/skopeo、restic/borg/rclone、btrfs-progs/mdadm/lvm2、ufw/fail2ban/auditd、prometheus-node-exporter/netdata、nginx/caddy/certbot、数据库、tailscale；GPU 计算未配置（无 OpenCL vendor、未装 clinfo/vulkaninfo），`DRM_ACCEL` 未开（NPU 走 fastrpc）。
- **平台限制**：无 TPM（`TCG_TPM` 未开且无硬件接口）、无 KVM、无硬件看门狗。

### 基础生态缺口（09:16 只读复核）

- **启动与固件**：无 `/sys/firmware/efi`，仅设备树（`OnePlus 11 (salami)`）；无 GRUB/shim/Secure Boot、无 `flash-kernel`，内核经 Fastboot 写 `boot_a`；无 fwupd，基带/DSP/GPU 固件随原厂底包或手工提取，`/lib/firmware` 277 M 仅 `linux-firmware-qualcomm-{graphics,wireless}` 来自 Ubuntu。
- **内核来源**：未装 `linux-image-generic`（候选 `7.0.0-56.56`），运行项目自建 `7.3.5`，仓库 `patches/` 102 个补丁；树外模块 `phb110_vcm phb110_aux mxm1120_slider salami_hall_runtime_overlay qcom_iris msm`，`tainted=4100`（含 OOT 位）；Ubuntu 安全通告/Livepatch 不覆盖。
- **模块生态**：已于 2026-12-26 `unified-psi` 补齐 `linux-headers-7.3.5-salami-phosh-adsp-rpmh-trial`（含 ARM64 `fixdep`/`modpost`、`/lib/modules/$(uname -r)/build` 软链与 `CONFIG_IKHEADERS=m`），实机验证本机编译并加载/卸载树外内核模块通过；`dkms` 可按需 `apt` 安装。
- **崩溃诊断**：已于 2026-12-25 23:23 安装 `systemd-coredump`（配置 `config/salami-coredump.conf`，`MaxUse=1G`/`KeepFree=2G`）与 `needrestart 3.11`；两层看门狗已生效；`kdump-tools` 与 `unattended-upgrades` 未装。
- **发行版集成**：无 snapd；`ubuntu-server`/`ubuntu-standard` 元包未装（桌面最小派生）；`netplan.io` 有但网络由 NetworkManager + `systemd-networkd(usb0)` 混管；20 个 `+salami` 包分叉 Ubuntu 版本，无钉选。
- **硬件抽象**：无 ACPI/SMBIOS（`dmidecode`、多数基于 DMI 的工具无输出），hwmon 52 项但无 lm-sensors 配置，UFS 无健康描述符读取。

### 崩溃现场留存方案（2026-12-25 已分两步推进）

- **已具备**：DT `ramoops@e2000000`（2 MiB，`ecc: 0`）已注册为 pstore 后端，`PSTORE_CONSOLE`/`PMSG` 开；`systemd-pstore.service` 在目录非空时自动归档；`/var/log/journal` 持久；`sysrq=176`。warm reset 后 ramoops 内容是否被 XBL 保留**未验证**。
- **第一层已真机生效（免刷机，未改 `boot_a`）**：2026-12-25 18:03 已部署 [`config/salami-watchdog/90-salami-watchdog.conf`](../config/salami-watchdog/90-salami-watchdog.conf) 到 `/etc/sysctl.d/`（`panic=10`、`panic_on_oops=1`、`softlockup_panic=1`、`softlockup_all_cpu_backtrace=1`、`panic_on_rcu_stall=1`、`hung_task_timeout_secs=300`、`hung_task_panic=1`、`hung_task_all_cpu_backtrace=1`）。
- **第二层已正式刷写 `boot_a` 并生效（2026-12-25 19:40）**：`unified-wdt-20261225`（[`config/phosh-watchdog.config`](../config/phosh-watchdog.config)、[`config/phb110-unified-wdt-20261225.sha256`](../config/phb110-unified-wdt-20261225.sha256)，`boot_a` = `d35c71bc...`）已在真机冷启动验收通过：`nmi_watchdog=1`/`watchdog=1`/`hardlockup_panic=1`（Buddy 硬卡死检测+自动重启）、`softdog`（`soft_margin=60 soft_panic=1`）开机自载并由 PID 1 活跃喂狗（`WatchdogDevice=/dev/watchdog0`、`RuntimeWatchdogUSec=1min`、`RebootWatchdogUSec=3min`）；原厂 COS15 `.831` 固件未暴露 `gunyah-wdt` 硬件看门狗。`unified-v2`（`6bfd4116...`）保留作回退镜像，且 `boards`/`phb110-dockerd`/`apply` 均已兼容双版本。详见[验证记录](validation.md#12-月-25-日两层看门狗推进与-immich-死机加固)。
- **第三层已正式刷写 `boot_a` 并生效（2026-12-26 00:37）**：`unified-psi-20261225`（[`config/phosh-unified-extras.config`](../config/phosh-unified-extras.config)、[`config/phb110-unified-psi-20261225.sha256`](../config/phb110-unified-psi-20261225.sha256)，`boot_a` = `e079aeade40a...`）在保留全部两层看门狗与 `unified-v2` 能力的基础上，补齐 `CONFIG_PSI=y`（`/proc/pressure/{cpu,memory,io}` 实机可读）、`CONFIG_IKHEADERS=m`（`/sys/kernel/kheaders.tar.xz` 实机通过）以及配套 ARM64 `linux-headers-7.3.5-salami-phosh-adsp-rpmh-trial` `.deb`（initramfs 自动提供 `/lib/modules/$(uname -r)/build` 软链），并在真机实测本机编译、加载并卸载树外 `.ko` 模块通过。同步安装 `systemd-coredump`（[`config/salami-coredump.conf`](../config/salami-coredump.conf)）与 `needrestart 3.11`，锁定全部 20 个 Ubuntu 同名定制包（[`config/salami-held-packages.txt`](../config/salami-held-packages.txt)）。`unified-wdt-20261225`（`d35c71bc...`）与 `unified-v2`（`6bfd4116...`）均保留作回退基线；远端日志（netconsole/rsyslog）按机主意见暂不启用。详见[验证记录](validation.md#12-月-26-日-unified-psi-内核psi本机驱动编译头文件崩溃留档与-needrestart-验收)。
- **仍待后续验证**：暖重启后 ramoops 内容保留与长稳运行（2026-12-26 09:26 机主已目视确认 `unified-psi` 冷重启后实屏正常）。

## NFS 文件共享

新打包的 Phosh 镜像均包含 `nfs-kernel-server`、`nfs-common` 和匹配内核的 `nfsd` 模块，支持 NFSv4。无需设置 `SALAMI_SERVER=1`。默认不开机启动 NFS 或 rpcbind，也不导出目录。旧镜像若缺少 `CONFIG_NFSD`，仅安装软件包无法提供内核服务端。

在可信局域网中，将下例的 `192.168.1.20` 换成获准读取的客户端地址。首次配置时在手机上执行，目标文件为新建的 `salami.exports`。

```bash
sudo install -d -m 0755 /srv/nfs/share /etc/exports.d
echo '/srv/nfs/share 192.168.1.20(ro,sync,root_squash,no_subtree_check)' | sudo tee /etc/exports.d/salami.exports
sudo systemctl enable --now nfs-server.service
sudo exportfs -rav
sudo exportfs -v
```

在装有 NFS 客户端的 Linux 电脑上，将 `192.168.1.10` 换成手机地址，然后执行 `sudo mount -t nfs -o vers=4,ro 192.168.1.10:/srv/nfs/share /mnt`。用完执行 `sudo umount /mnt`。若手机上没有其他共享，执行 `sudo systemctl disable --now nfs-server.service` 可关闭服务并取消自启。

### 旧内核的 PHB110 离线包

内置 split1 的 `/proc/config.gz` 显示 `# CONFIG_NFSD is not set`。保留该内核时可用用户态 NFS-Ganesha 和 VFS 后端。它使用 `/etc/ganesha/ganesha.conf`，不读取上面的 `salami.exports`。同一台机器只启动一种服务端。

在构建机的 Git 根目录执行下列命令。`rootfs` 指向可联网、带有 Ubuntu Resolute 软件源索引的 ARM64 Phosh 构建副本，`out` 使用新目录。此入口单独生成升级包，不改动 split1 或 k2 启动镜像。

```bash
sudo bash scripts/package-phb110-nfs.sh "$rootfs" "$out"
(cd "$out" && sha256sum -c phb110-nfs.tar.gz.sha256)
```

将 `phb110-nfs.tar.gz` 传到手机并核对构建机提供的摘要。解压后在包目录运行 `sha256sum -c SHA256SUMS`，再用 `apt-get -s --no-install-recommends --no-remove install ./packages/*.deb` 核对安装计划。包内包含为旧系统准备的依赖，若会替换现有库，先检查版本。安装前确认没有正在使用的 RPC 服务。安装后在配置共享前保持 `nfs-ganesha.service`、`rpcbind.service` 和 `rpcbind.socket` 关闭。

**12 月 16 日实机验证**　PHB110 / 22811 的 COS15 831 modem、dtbo_a、vendor_boot_a 和 split1 的 boot_a 摘要匹配。20:41 在配对的 Bootloader Fastboot 复读已解锁、当前 A 槽可启动且成功，正常重启回原内置 Ubuntu 26.04.1 ARM64，核验 Linux 7.3.5 split1、设备树、六盘主备 GPT 和 ext4 根。运行内核提供 `FHANDLE`，未开启 `NFSD`。从 `phb110-nfs-20261216-02` 安装 Ganesha 和 VFS 6.5-8、nfs-common 及依赖，共新增七包，无升级或移除。包 SHA-256 为 `106e1c53a7a5bd63730cfb7d4f2cd9df3dd68723c8d9dfb8e3656dd33d1e5b1e`。

用 `sudo bash scripts/probes/server/check-ganesha.sh` 复验。独立网络命名空间内不运行 rpcbind，首次启动因 RQUOTA 注册失败退出。关闭该选项后成功挂载，首次读取因匿名身份与目录权限不匹配失败。显式设置匿名 UID/GID 为 65534，临时目录属主为 nobody。两次 NFSv4.1 回环读写均通过，串行输出 `read-4MiB-pass`、`write-size=4194304 owner=nobody` 和 `NFS_PHONE_PASS`。原始随机文件、挂载点读回与写回文件逐字节一致。测试中的 `soft` 挂载仅用于限制临时探针等待时间。

测试已卸载并清理。服务端和 rpcbind 均禁用且未运行，宿主 111、2049 端口无监听，无持久共享。软件包及依赖检查通过，临时 Wi-Fi 保活已恢复，systemd 失败单元为零。未刷写或切槽。未目视确认重启画面，未验证其他设备经局域网访问或内核版 NFSD 实机运行。

构建机 `/opt/salami-build/nfs-20261216-01/ganesha/` 下的 `bundle2` 另含现机已有的 libevent 和 liburcu，合计九包。用 Ubuntu 26.04.1 ARM64 副本离线安装，在未开启 NFSD 的 Linux 7.3.5 服务器版 QEMU 中验证。首次仅有回环接口时显式绑定地址失败。复验添加隔离 veth，使用默认监听地址，导出仅允许回环客户端只读访问。启动 Ganesha、挂载 NFSv4、文件比对、卸载和停服均通过，见 `install2.log` 和 `retry/serial.log` 的 `GANESHA_PASS`。

## 在线安装

通过 SSH 登录手机后，在手机上的项目目录执行安装脚本。脚本从现有 APT 软件源安装[服务器软件包](../config/server-packages.txt)，先模拟安装，遇到需要升级或移除已装软件的计划会退出。默认命令可给现有 Docker Engine 补齐插件。

```bash
sudo bash scripts/install-server-tools.sh
```

软件包包含 Git、curl、wget、rsync、tmux、jq、htop、lsof、`dig`、压缩工具、Python `venv`、Docker Compose 和 Buildx。远程操作可以通过现有 OpenSSH 登录，用 `tmux` 保留终端会话，通过 `sudo docker` 访问本机 Docker。

在全新 Ubuntu 上，使用以下命令安装 Ubuntu 软件源的 Docker Engine 及插件。运行中的内核和模块可提供桥接时，Docker 使用发行版默认设置。缺少支持时，安装器写入[无桥接配置](../config/docker-daemon-no-bridge.json)。若已有这份配置，则予以保留。加密恢复包已含 Docker。

```bash
sudo bash scripts/install-server-tools.sh --with-docker
```

## 2026 年 12 月 11 日实机验收

内置 Ubuntu 26.04.1 ARM64，内核 `7.3.5-salami-phosh-adsp-rpmh-trial`。APT 新增 27 个软件包（含依赖）。在临时目录创建 Python 虚拟环境并运行其中的 `pip` 成功。

| 检查 | 结果 |
| --- | --- |
| 手机和服务连续性 | 安装前后 boot ID 相同。`ssh.service`、`docker.service`、`containerd.service` 均为运行中且开机自启，主进程 PID 和启动时间相同。`rsync.service` 处于未运行状态。 |
| Docker Engine 和插件 | Engine `29.1.3`（`linux/arm64`）、Compose `2.40.3`、Buildx `0.30.1`。Buildx 可识别运行中的本机 ARM64 构建器。 |
| Compose 容器 | 对本地 ARM64 `hello-world` 运行 `docker compose run --rm`，使用 `network_mode: none` 和 `pull_policy: never`。容器正常退出，测试项目未留下容器或网络。 |

## 内置版容器网络

**Docker NAT 已修复。** k2 的常驻服务通过 IPv4 测试，split1 普通重启后默认网桥恢复。12 月 16 日 [split1 上的隔离实例](phb110-server-2026-12-16.md#内置系统临时测试)和 [k1 临时联合版](phb110-split-server-2026-12-16.md#phb110-实机联合验收)还通过了 IPv4、IPv6 实际 HTTP 流量和规则计数检查。原 split1 没有开启宿主全局 IPv6 转发，常驻业务从外部设备访问仍待验。

12 月 16 日更新的[启动入口](../scripts/peripherals/phb110-dockerd.sh)同时支持 [12 月 15 日整合版 k2](full-2026-12-15.md) 和[中断分流版 split1](phb110-irq-2026-12-16.md)。每次启动核对内核 notes、内置设备树和通话运行清单是否属于同一组，同时核对模块清单是否存在及原配置文件摘要。全部匹配才用[默认配置](../config/docker-defaults.json)。回到 link6、进入 watch1 或管理员改动原配置后，按原路径读取 `/etc/docker/daemon.json`。该文件仍保留无桥接配置。核对实际状态可用 `sudo docker network inspect bridge`。

[服务覆盖配置](../config/phb110-docker.conf)保留当前 Ubuntu 软件包的套接字和 containerd 参数。升级软件包时复核发行版的 `ExecStart`。临时启动和首次内置重启后均通过真实 Docker 的 IPv4 出站伪装、入站端口转发和自建网络的容器名解析。测试端点位于隔离的本机网络命名空间。IPv6 验证覆盖规则提交。[此前的 RAM 试验](../build/coordination-20261211/nat-field-live-20261211/netfilter-live.log) · [Docker 的 iptables 规则](https://docs.docker.com/engine/network/firewall-iptables)

通话与 NAT 联合 RAM 镜像在 ARM64 QEMU 上复验了 nftables、出站 MASQUERADE、入站 DNAT 和自建桥的容器名解析。临时根本身使用 overlay，默认 `/var/lib/docker` 下的容器层不能作为另一个 overlay 的上层。试机应沿用独立验证入口，在 `/run` 的 tmpfs 上创建该轮的 Docker 数据目录。[默认目录复现](../build/coordination-20261211/voice-ram-docker-default-storage.log) · [独立数据目录复验](../build/coordination-20261211/voice-ram-docker-qemu.log)

## 复测 Docker 桥接

这里测试的是 `scripts/build.sh phosh` 生成的外置系统内核。12 月 13 日内置版和 `--f11-usb` 保持原有配置，均不含 NF_NAT 和 NF_TABLES。切勿将外置版同名内核模块混装到内置版。

以下命令在 Linux 构建机执行。`$phosh` 是标准 Phosh 构建目录，`$out` 是新的验证目录。模拟机使用独立的小型 ARM64 根文件系统，外部网络关闭。测试覆盖 20 项内核配置、模块依赖、IPv4 和 IPv6 规则、容器桥接出站、端口转发和容器名解析。若已有配套的 `$out/qemu/root`，可跳过创建测试根的两步。

```bash
tests=scripts/probes/docker-nat
mkdir -p "$out/qemu"
mirror=https://ports.ubuntu.com/ubuntu-ports
sudo mmdebstrap --mode=root --architectures=arm64 --variant=minbase \
    --components=main,universe --aptopt='APT::Install-Recommends "false"' \
    --include='docker.io,iptables,containerd,nftables,iproute2,kmod,busybox-static' \
    resolute "$out/qemu/root" "deb $mirror resolute main universe" \
    "deb $mirror resolute-updates main universe" "deb $mirror resolute-security main universe"
bash "$tests/check-package.sh" "$phosh" "$out/package-verified"
release=$(cat "$phosh/work/kernel-build/include/config/kernel.release")
sudo bash "$tests/run-qemu.sh" "$out/qemu" "$phosh/work/kernel-build/arch/arm64/boot/Image" \
    "$phosh/work/kernel-package/linux-image-$release.deb"
```

12 月 11 日使用 docker.io 29.1.3-0ubuntu4.1、iptables 1.8.11-2ubuntu3 和 containerd 2.2.2-0ubuntu1.2。新建测试根时软件源可能提供更新的版本。
