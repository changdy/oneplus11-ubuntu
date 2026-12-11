# 服务器环境

## 在线安装

通过 SSH 登录手机后，在手机上的项目目录执行安装脚本。脚本从现有 APT 软件源安装[服务器软件包](../config/server-packages.txt)，先模拟安装，遇到需要升级或移除已装软件的计划会退出。默认命令可给现有 Docker Engine 补齐插件。

```bash
sudo bash scripts/install-server-tools.sh
```

软件包包含 Git、curl、wget、rsync、tmux、jq、htop、lsof、`dig`、压缩工具、Python `venv`、Docker Compose 和 Buildx。远程操作可以通过现有 OpenSSH 登录，用 `tmux` 保留终端会话，通过 `sudo docker` 访问本机 Docker。

在缺少 NAT 支持的全新内置 Ubuntu 上，使用以下命令安装 Ubuntu 软件源的 Docker Engine 及插件。它会在安装前写入[无桥接配置](../config/docker-daemon-no-bridge.json)，遇到不同的现有 Docker 配置会退出。加密恢复包已含 Docker。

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

目前的内核未启用 `CONFIG_NF_NAT` 和 `CONFIG_NF_TABLES`。`/etc/docker/daemon.json` 仍使用 `"bridge": "none"`，并关闭 Docker 的 iptables、IP 转发和地址伪装设置。默认桥接出网与基于 NAT 的端口发布需要先启用匹配的内核功能，再恢复 Docker 桥接配置并验收。[Docker 的 iptables 规则](https://docs.docker.com/engine/network/firewall-iptables)
