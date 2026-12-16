# split1 与服务器功能联合验收

**八项服务器功能已在一加 11 的同一次完整 Ubuntu 启动中通过。** [手机功能复核](#手机功能与回退)中，蜂窝 LTE 外网未通过，原 split1 也复现。手机已自动返回原系统，新增服务器功能随临时环境退出。

## 候选镜像与边界

本次目标是在 PHB110 的同一次 Ubuntu 启动中验证[八项服务器功能](phb110-server-2026-12-16.md#八项功能)、IRQ 分流、配套模块和原有系统服务。基线是已装在 A 槽的 [split1](phb110-irq-2026-12-16.md)，源代码起点为 `4dc00414d79ab4e72b50b5935670316d308c0232`。Ubuntu 26.04.1 ARM64，Linux 7.3.5，ColorOS 15 `PHB110_15.0.0.831(CN01)`。

| 项目 | 记录 |
| --- | --- |
| 构建 | `split-server-20261216-01/k1`，试验标记 `split1-server-a0da7d4bc627fd04` |
| 一次性 [boot.img](../build/split-server-20261216-01/k1/guard-trial/boot.img) | `99499a27627ce7e0a4f7a4d33805954dab357bc12f4f292d6b0131064999eda3`，Android v4，192 MiB，AVB 自检通过 |
| 原 A 槽 [split1](../config/phb110-split1-20261216.sha256) | `295225e10b806e48ffc9ac9b4d432e9b8a541e752c853c0932104f6d9e233c3e` |
| 配套文件 | [33 项摘要](../config/phb110-split1-server-20261216.sha256)，含内核、DTB、initramfs、模块清单、三件套语音包、[软件版本](../build/split-server-20261216-01/k1/server-packages.tsv)和构建输入 |

**k1 只供临时启动，不能刷入内置启动分区。** 它内置了强制返回逻辑。启动阶段保留原有的六个 UFS LUN 与双份 GPT 校验，`userdata` 使用 `ro,noload`，读写层放在内存里。保留图形目标、基带、手机账户、USB NCM 和语音服务。不需要外置盘。SSH 连接沿用原来的主机密钥。

- 使用 split1 的内核启动参数、USB 补丁、显示和中断分流，叠加 [服务器内核配置](../config/phosh-server.config)。内核版本字符串不变，须用内核 notes、设备树、模块和试验标记联合识别。全套 1,471 个模块及索引只读挂载，早期 UFS PHY 使用同一套构建。重编四个语音模块和上行格式模块后，逐字节验证与原件相同。
- 从校验过的 `phosh1` 提取服务端程序和依赖。Samba 只用回环地址、临时认证库和内存共享目录，Cockpit 只监听 `127.0.0.1:9090`。系统 Docker 与 containerd 使用独立内存数据目录。另起隔离的 Docker 实例测双栈流量，避免把测试端口、路由或容器发布到手机网络。
- 原系统的根分区不回放日志，试验不安装软件包。initramfs 交接前有 180 秒保护，交接后 systemd 于开机 360 秒请求重启，内核模块于 480 秒兜底。更早的卡死仍需现场按键。正式部署需单独制作去除试验计时器、带持久化数据和正式软件包的镜像，并重新验收。

## 构建与复验

以下在 Linux 文件系统构建，使用 WSL 中原有的已校验构建输入。每次换一个新的 `out`。`return-root1` 是仅供 QEMU 的 ARM64 Ubuntu 副本，带 Docker 和校验过的静态 BusyBox，不使用手机个人根文件系统。

```bash
set -euo pipefail
top=/opt/salami-build
base=$top/boot-repro-20261213/base1
stable=$top/stable-phb110-20261215-01
prev=$top/server-phb110-20261216-01
debs=$PWD/build/phb110-voice-service-20261215-0934
out=$top/split-server-20261216-01
mkdir "$out"
export JOBS=9
pinned() { bash scripts/probes/with-phb110-gcc.sh bash "$@"; }
pinned scripts/peripherals/build-phb110-full-modules.sh "$base" "$stable/guard" "$out/m1" --server
pinned scripts/peripherals/build-phb110-server-extras.sh "$base" "$stable/guard" "$out/m1" "$stable/inputs" "$out/e2"
bash scripts/peripherals/stage-phb110-server.sh "$prev/phosh1" "$out/u1"
pinned scripts/peripherals/build-phb110-usb-voice.sh "$base" "$stable/guard" "$stable/usb" \
    "$stable/inputs" "$debs" "$out/k1" --full "$out/m1" --irq-split --server-trial "$out/e2" "$out/u1"
for mode in reject systemd emergency; do
    python3 -uB scripts/probes/server/test-split.py "$base" "$out/k1" "$prev/return-root1" "$out/${mode}1" "$mode"
done
```

[模拟入口](../scripts/probes/server/test-split.py)从成品 boot.img 中提取内核和内置 initramfs，核对内嵌和追加的 Salami DTB。虚拟机使用 virt 的设备树，只复制已核验的配对属性。六个磁盘使用独立的 qcow2 写入层。QEMU 可验证 Ubuntu、服务、模块交接和回退逻辑，不能替代手机屏幕、GPU、射频、通话或真实中断验证。

## 模拟结果

- 从原有模块重建普通 `--irq-split` 分支，原有 initramfs、交接脚本和已安装文件清单均[逐字节相同](../build/split-server-20261216-01/qa/repro1.log)。
- [三组拒绝测试](../build/split-server-20261216-01/reject.log)分别覆盖错误 GPT、没有有效根文件系统、错误 DTB 语音配对。三次均拒绝交接，六个磁盘均零写入。
- 第一次完整系统在第 239.77 秒通过功能测试，第 368.81 秒重启，QMP 观察到客体主动请求重启。串口缺少 systemd 启动返回服务的时间戳，自动计时断言失败。在模拟根中为该服务增加一条启动前串口记录，不改镜像、定时器或重启命令。
- [第二次完整系统](../build/split-server-20261216-01/systemd.log)在第 136.52 至 240.45 秒之间通过[全部八项](../build/split-server-20261216-01/qa/checks.txt)，第 360.81 秒触发返回，第 368.83 秒重启。[独立兜底测试](../build/split-server-20261216-01/emergency.log)使用不执行重启的 PID 1，在第 480.05 秒由内核请求重启。两次均由 QMP 确认 `guest-reset`，六个磁盘的写入层均为空。

## PHB110 实机联合验收

2026-12-16，机主不在现场，明确授权模拟通过后远程临时启动一次，接受失联风险和临时服务中断。15:20:50 [重新核对设备和两套镜像](../build/split-server-20261216-01/field/launch.log)。PHB110、项目 22811、COS15 831、A/B 启动镜像、六盘主备 GPT 和 split1 一致，电量 98%，无通话、无运行容器。15:21:04 Bootloader Fastboot 实测解锁、A 槽成功可启动。15:21:10 接受一次 `fastboot boot`，首次 SSH 认证失败，稍后沿用原主机密钥连通。全程没有第二次临时启动。

[实机测试记录](../build/split-server-20261216-01/field/monitor.log)显示内核 notes、DTB 语音配对、只读根和两个计时器均匹配。通过 USB SSH 在 tmpfs 执行与 QEMU 相同的 [check-ram.sh](../scripts/probes/server/check-ram.sh)，参数为 `split1-server-a0da7d4bc627fd04`。第 177.51 秒开始，第 210.25 秒结束，八项全部通过。第 210 秒快照中六个 UFS 整盘均为 `ro=1 writes=0`。

| 功能 | 当次实际观测 |
| --- | --- |
| CPU 限额 | `cpu.max` 为 `25000 100000`，忙循环期间被限流 22 次 |
| Samba 和内核 CIFS | SMB 3.1.1 认证挂载，写入 64 KiB 中文文件名样本，卸载、改名、只读重挂后比对一致。测试后 445 端口关闭 |
| WireGuard | 隔离的两端建立隧道，双向各 2 个 ping，无丢包 |
| Docker | 系统服务和默认桥正常，数据目录位于内存。隔离实例用 Buildx 0.30.1 构建、本地 Compose 2.40.3 编排。容器 DNS、IPv4 和 IPv6 的出站 MASQUERADE 与入站 DNAT 全通过，两个地址族均有 HTTP 响应和规则命中。系统实例未接管原有容器 |
| Cockpit | 360 版，回环 HTTPS、登录页和健康检查通过，普通用户采集到 CPU、内存、磁盘与网络指标。未在浏览器输入账户完成登录 |
| ZRAM | 2,048 MiB、LZ4、交换优先级 100。临时第二设备将 4 MiB 样本压到 294,904 字节，测试后移除 |
| 块 I/O 限速 | 临时 ZRAM 上 `io.max` 双向各 1 MiB/s，4 MiB 直接写入和读取各 4.01 秒，数据一致。未测试物理 UFS 吞吐 |
| 双栈策略路由 | 两个源地址规则均命中表 101，IPv4、IPv6 各 2 个包无丢失，删除规则后目标路由消失 |

### 手机功能与回退

- [实测记录](../build/split-server-20261216-01/field/monitor.log)中 `apps_rsc` 和 `ufshcd` 分别在 CPU1、CPU2 上计数。图形目标、tty7 登录会话、Phoc 和 Phrog 在运行，Phoc 打开 DRM 渲染节点，面板枚举出 1440×3216，触控节点存在。Iris、GPU 准备和语音服务正常，蓝牙已上电，ALSA 播放和采集端点存在，IMS 已注册，限充阈值 75/80。USB NCM 高速，收发错误和丢弃为零。systemd 失败单元为零。粗略检索的 `DISPLAY errors=1` 命中的是 [ramoops 初始化行](../build/split-server-20261216-01/field/broad-label.log)中包含的 `oops:` 字样，按完整关键词核查，内核异常和显示超时均为零。
- Wi-Fi 绑定 IPv4 HTTPS 返回 204，收发计数增长。**蜂窝外网未通过。** 15:25 第一次蜂窝 HTTPS 失败，15:26:49 用 [verify-cellular.py](../scripts/verify-cellular.py) 对已连接的普通数据承载复核。ModemManager 与 QMI 均显示 LTE，有 IPv4 和 IPv6 地址，三个 IPv4 目标超时，两个 IPv6 目标超时、另一个无可用解析结果。当时无活动 NR 频段。启动前的原 split1 同样未通过蜂窝 HTTPS，[恢复后复测](../build/split-server-20261216-01/field/baseline-net.log)再次复现相同结果。现有证据不能将此问题归因于服务器改动。未切网、重配 APN 或更换固件。
- 15:27:17 USB 断开，15:28:25 主机重新识别 NCM。15:29:03 [确认返回原 split1](../build/split-server-20261216-01/field/return.log)，内置 ext4 根、内核、A/B 启动镜像、六盘主备 GPT、中断、Docker 默认桥和图形登录服务均恢复，失败单元为零。15:30:49 [恢复并核对原临时 Wi-Fi 保活服务](../build/split-server-20261216-01/field/wifi.log)。没有刷写、切槽、安装软件或持久化配置。
- 这是一次限时真机联合验收。未目视确认开机、唤醒、重启恢复画面，未实测触控交互、软键盘、通话听音、蓝牙配对、实际充放电、深度休眠或长期稳定性。未在这轮复验 Immich 全链路、NPU 或 KVM。
