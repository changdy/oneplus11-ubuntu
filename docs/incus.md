# 一加 11（PHB110）Incus 6.0 LTS 系统容器部署与验收

更新于 2026-12-26。本机运行内核 `7.3.5-salami-phosh-adsp-rpmh-trial` 从 EL1 启动，缺少 `/dev/kvm`（参见 [kvm-el2-2026-12-11.md](kvm-el2-2026-12-11.md)），因此采用 **Incus 6.0.7 LTS 非特权系统容器**方案，共享宿主内核、不改动 `boot_a`/`boot_b` 启动分区、不重划 GPT 或 `userdata`。

## 软件源与版本

- **软件源**：Zabbly Incus 6.0 LTS（DEB822 配置 `/etc/apt/sources.list.d/zabbly-incus-lts-6.0.sources`）
  - URI：`https://pkgs.zabbly.com/incus/lts-6.0`
  - Suite / Component / Arch：`resolute` / `main` / `arm64`
  - 签名密钥：`/etc/apt/keyrings/zabbly.asc`（`https://pkgs.zabbly.com/key.asc`）
  - 指纹：`4EFC 5906 96CB 15B8 7C73 A3AD 82CC 8797 C838 DCFD`（`Zabbly Kernel Builds <info@zabbly.com>`，有效期至 `2030-08-17`）
- **安装策略**：使用 `--no-install-recommends`，先执行 `apt-get install -s` 模拟，禁止安装 `dbus-broker` 及 GNOME 桌面元包，禁止移除或升级 `dbus-daemon` 及 [`config/salami-held-packages.txt`](../config/salami-held-packages.txt) 中的全部 20 个锁定定制包。
  - 说明：Zabbly 的 `incus-ui-canonical` 依赖 `incus`（其内部打包 QEMU/OVMF，不会拉取发行版 `qemu-system-arm`/`swtpm`/`virtiofsd`）。
- **已验证包版本（2026-12-26）**：
  - `incus` / `incus-base` / `incus-client` / `incus-ui-canonical`：`1:6.0.7-ubuntu26.04-202612191731`（`incus version` 客户端与服务端均为 `6.0.7`）
  - `uidmap`：`1:4.17.4-2ubuntu3.2`（连带 `login.defs`/`passwd` 安全更新 `1:4.17.4-2ubuntu3 -> 1:4.17.4-2ubuntu3.2`）
  - `lxcfs`：`6.0.5-2`
  - `dnsmasq-base`：`2.92-1ubuntu0.5`
  - `apparmor`：`5.0.2-0ubuntu1~26.04.1`
  - `squashfs-tools`：`1:4.7.5-1`
  - `attr`：`1:2.5.2-4ubuntu0.1`
  - `xz-utils`：`5.8.3-1ubuntu0.1`
- **D-Bus 与锁定包复核**：`dbus-daemon`（`1.16.2-2ubuntu4.1`）保持运行，`dbus-broker` 未安装；`apt-mark showhold` 仍为 20/20；`dpkg --audit` 与 `apt-get check` 干净。

## 宿主配置与内核协同

- **子 UID/GID 映射**：`/etc/subuid` 与 `/etc/subgid` 保留既有 `salami:100000:65536`，并追加 `root:1000000:1000000000`。
- **管理组**：将 `salami` 加入 `incus-admin`（GID `981`），普通用户可直接执行 `incus list` 等命令。
- **sysctl 调优**：[`config/salami-incus/90-salami-incus.conf`](../config/salami-incus/90-salami-incus.conf) 安装至 `/etc/sysctl.d/90-salami-incus.conf`（`fs.inotify.max_user_instances=1048576`、`fs.inotify.max_user_watches=1048576`、`fs.inotify.max_queued_events=1048576`、`kernel.keys.maxkeys=2000`、`vm.max_map_count=262144`）。
  - 注：Zabbly 软件包同时带有 `/usr/lib/sysctl.d/50-incus.conf`（设置 `fs.aio-max-nr=16777216`、inotify/keys、`vm.max_map_count=262144` 覆盖 Ubuntu `55-map-count.conf` 的 `1048576`，以及 `kernel.apparmor_restrict_unprivileged_unconfined=0`）。`90-salami-incus.conf` 仅作显式覆盖留档。
- **LXCFS 服务差异**：Zabbly 提供独立单元 `incus-lxcfs.service`（`/opt/incus/bin/lxcfs /var/lib/incus-lxcfs`），与 Ubuntu 的 `lxcfs.service` 分开。部署与校验脚本优先管理/检查 `incus-lxcfs.service`（重启后两个服务均处于 `enabled/active`）。
- **存储、网络与监听（`incus admin init --preseed`）**：
  - 存储池 `default`：`driver: dir`（直接使用 `userdata` ext4，无环回镜像与分区改动）。
  - 受管网桥 `incusbr0`：`ipv4.address: 10.118.0.1/24`、`ipv4.nat: "true"`、`ipv6.address: none`（避开 `172.17/16`、`172.18/16`、现场 Wi-Fi 网段、`192.168.77/24`）。
  - 默认 profile：`root` 挂载 `default`，`eth0` 接入 `incusbr0`。
  - HTTPS 管理地址：`core.https_address: "[::]:8443"`。
  - nftables 兼容性：`table inet incus`（`pstrt/fwd/in/out.incusbr0`）正常创建，无缺失模块报错；日志中仅见无 `/dev/kvm` 导致的 `virtual-machine` 类型良性提示。
- **蜂窝防护**：既有 [`config/salami-net-suite/salami-net-guard.nft`](../config/salami-net-suite/salami-net-guard.nft)（`table inet salami_net_guard`）已丢弃 `rmnet*` / `wwan*` 上的 TCP 与 UDP `8443`。
- **Docker 共存（Immich 保护）**：Docker 将 `table ip filter` 的 `FORWARD` 默认策略设为 `DROP`，若不放行则会阻断 `incusbr0` 转发。通过以下组件在开机后自动幂等放行：
  - [`scripts/salami-incus-docker-coexist.sh`](../scripts/salami-incus-docker-coexist.sh) → `/usr/local/sbin/salami-incus-docker-coexist.sh`（最多等待 30 秒直至 `incusbr0` 和 `DOCKER-USER` 就绪，幂等插入 `-i incusbr0 -j ACCEPT` 与 `-o incusbr0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT`）
  - [`config/salami-incus/salami-incus-docker-coexist.service`](../config/salami-incus/salami-incus-docker-coexist.service) → `/etc/systemd/system/salami-incus-docker-coexist.service`（`After=network-online.target docker.service incus.service`）

## 客户端证书与 Web UI

- 工作站浏览器客户端证书与 PKCS#12 包仅保存在已忽略目录 `build/local/incus-ui-client/`（受 `.gitignore` 的 `/build/` 排除，绝不入库，亦不包含在本记录中）：
  - `incus-ui.crt`、`incus-ui.key`、`incus-ui-salami.pfx` 与本地 `README.txt`
  - 手机端已通过 `incus config trust add-certificate incus-ui.crt --name workstation-browser` 信任。
- **Windows 访问提示**：Windows 版 `curl.exe`（含 Git 自带 `ucrt64` 版本）仅支持 Schannel，使用 PEM `--cert`/`--key` 会失败（`0x80092002`）。在 Windows 上做命令行 API 校验请使用 Python `ssl`（OpenSSL）配合 `.crt`/`.key`，或 .NET `HttpClient` / 浏览器配合 `.pfx`。
- **USB 与 Wi-Fi 双路径实测**：
  - USB（`192.168.77.2:8443`）与 Wi-Fi（`<Wi-Fi IP>:8443`）均返回 `GET /ui/` HTTP `200` 及 `GET /1.0` `"auth":"trusted"`（`server_version=6.0.7`）。

## 复现与验证入口

- **部署脚本**：[`scripts/deploy-salami-incus.sh`](../scripts/deploy-salami-incus.sh)（需 root，幂等执行软件源配置、模拟与安全检查、安装、调优、preseed 初始化、Docker 共存服务及 `salami_net_guard` 校验；不生成或写入客户端私钥）。
- **校验脚本**：[`scripts/probes/verify-salami-incus.sh`](../scripts/probes/verify-salami-incus.sh)（非破坏性，支持 `--client-cert`、`--client-key`、`--endpoint`、`--image`、`--proxy-port`、`--skip-container`）。
- **脚本注意事项**：非交互脚本调用 `incus launch` / `incus exec` / `incus config` 等子命令时应追加 `</dev/null`，避免 CLI 将脚本标准输入误作 YAML 读取。

## 实机验收摘要（2026-12-26）

完整证据见 [validation.md](validation.md#12-月-26-日-incus-607-lts-系统容器适配与独立重启验收)。

### 示例容器 `ubuntu-demo`

- 镜像：`images:ubuntu/26.04`（`https://images.linuxcontainers.org`，`resolute` arm64，`20261225_07:42`，`131.46 MiB`）
- 配置：`boot.autostart=true`，重启前/后均获 IPv4 `10.118.0.133`（`eth0`）
- 状态：`uid_map` 为 `0 1000000 1000000000`，容器内 systemd `running`（`0` 失败单元），AppArmor 配置 `incus-ubuntu-demo_</var/lib/incus>` 生效，DNS 与出站 HTTPS（`ports.ubuntu.com`）HTTP `200`。

### 独立校验（重启前 + 真实普通重启后）

- **临时非特权容器 `incus-verify-tmp`**（`images:ubuntu/26.04`，IP `10.118.0.192`，验后已强制停止并删除）：
  - `uid_map`：`0 1000000 1000000000`
  - 容器内 systemd：`running`，`0` 失败单元
  - AppArmor：`incus-incus-verify-tmp_</var/lib/incus>` 生效，覆盖容器内 systemd/journald/resolved/networkd 等进程
  - DNS + HTTPS：`ports.ubuntu.com` HTTP `200`
  - cgroup v2（控制器 `cpuset cpu io memory hugetlb pids`，`CONFIG_CFS_BANDWIDTH=y`、`CONFIG_CPUSETS=y`）：
    - `limits.memory=512MiB` → `memory.max: 536870912`
    - `limits.cpu=2` → **CPU 核绑定** `cpuset.cpus: 2-3`（`cpuset.cpus.effective: 2-3`，`nproc` = `2`），`cpu.max: max 100000`（不自动生成 CFS 配额）
    - `limits.cpu.allowance=25ms/100ms` → `cpu.max: 25000 100000`（注：百分比形式 `50%` 保持 `cpu.max: max 100000`）
  - `proxy` 设备转发：`tcp:127.0.0.1:18081` → 容器 `tcp:127.0.0.1:18080` 返回 HTTP `200`；移除设备后端口关闭（`000`）
- **Immich / Docker 共存**：重启前 4/4 容器 `Up (healthy)`；重启后 4/4 容器 `Up (healthy)`，`http://127.0.0.1:2283/api/server/ping` 均返回 `{"res":"pong"}`。
- **真实普通重启（`systemctl reboot`，57 秒恢复）**：`boot_id` 由 `81bd6c70...` 变为 `d66b2bd4...`，宿主 `systemctl is-system-running` = `running`、`0` 失败单元；`incus.service`、`incus.socket`、`incus-lxcfs.service`、`lxcfs.service`、`salami-incus-docker-coexist.service`、`salami-net-guard.service`、`docker.service`、`dbus.service` 全部 `active`；`DOCKER-USER` 与 `salami_net_guard` 规则保留；`ubuntu-demo` 自动启动并保持 DNS/HTTPS 正常；USB 与 Wi-Fi 的 Web UI `/ui/`（HTTP `200`）与 `/1.0`（`auth=trusted`）均一次通过。

## 后续边界与限制

- 当前内核运行于 EL1，无 `/dev/kvm`，Incus 仅用于系统容器（`virtual-machine` 类型不可用）。
- 未修改 `boot_a`/`boot_b` 或分区表；若需卸载，停删容器后可停用 `salami-incus-docker-coexist.service` 并卸载 Zabbly 包。
- 长期多容器负载压测、快照/备份恢复与跨网络访问策略仍待在日常运行中持续验收。
