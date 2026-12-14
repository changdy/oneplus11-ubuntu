# 服务器环境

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

## 当前容器联网限制

A 槽常驻系统的 Docker 仍采用 `"bridge": "none"` 配置。Phosh 标准构建已加入 `CONFIG_NF_NAT`、`CONFIG_NF_TABLES` 及配套模块。12 月 11 日 13:03 的临时 RAM 启动在真机上成功提交 nftables 与 iptables-nft 规则。用单独的 Docker 实例验证了默认桥出站伪装和关闭用户态代理后的端口发布入站。等常驻系统装上通过验收的内核和模块后，现有 Docker 仍需单独切换桥接配置。[真机验证](../build/coordination-20261211/nat-field-live-20261211/netfilter-live.log) · [Docker 的 iptables 规则](https://docs.docker.com/engine/network/firewall-iptables)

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
