# 服务器环境

[常开服务器待办](../TODO.md#常开可靠性) · [八项能力对照](../TODO.md#服务器八项) · [Immich 与转码](../TODO.md#照片与视频) · [构建与回归](build.md#qemu-回归)

12 月 16 日，[split1 服务器联合版](phb110-split-server-2026-12-16.md)先通过 ARM64 QEMU，再在 PHB110 完整 Ubuntu 上一次启动通过 CPU 与 I/O 限速、SMB、WireGuard、Docker 双栈网络、Cockpit、ZRAM 和策略路由。手机已回到原 split1，新增功能未常驻。前期[独立测试和纯内存探针记录](phb110-server-2026-12-16.md)保留作对照。下方的在线工具安装脚本不会更换内核或开启这些内核选项。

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
