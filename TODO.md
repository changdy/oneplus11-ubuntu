# 一加 11 Ubuntu 待办与验收

[常开可靠性](#常开可靠性) · [服务器八项](#服务器八项) · [照片与视频](#照片与视频) · [服务器扩展](#服务器扩展) · [手机硬件](#手机硬件) · [虚拟化](#虚拟化) · [Sailfish OS](#sailfish-os-可借鉴的设计)

**2026-12-16 · PHB110 / COS15 831 · Ubuntu 26.04.1 ARM64 · Linux 7.3.5**。按常开家庭服务器的使用场景排序。当前最影响使用的是空闲掉线、整机停滞风险和故障后的恢复能力。

| 常问的问题 | 已有证据 | 还差什么 |
| --- | --- | --- |
| Docker NAT 修好了吗？ | [k2 内置版](docs/server.md#内置版容器网络)通过 IPv4 出站、端口映射和容器 DNS。[split1](docs/phb110-irq-2026-12-16.md) 重启后默认桥恢复，隔离实例通过双栈 NAT | 用常驻 Compose 服务从另一台局域网设备验证访问、重启及重连 |
| Immich 用上 NPU 了吗？ | **已打通并常驻启用 `salami-cdsp-npu.service`（[htp.md](docs/htp.md)）**。原版 `immich-machine-learning:qnn` 跑通人脸检测/识别（**10.4×**，`cos=0.99996`）与 CLIP 图/文（**3.1–3.2×**，`cos≥0.99997`），冷重启复验通过 | 按需启动 `docker-compose.immich-ml-npu.yml` 接入正式 Immich 主服务与整库批量索引 |
| 能跑硬件虚拟机吗？ | [原厂启动链](docs/kvm-el2-2026-12-11.md)下 Linux 运行于 EL1，缺少 `/dev/kvm` | KVM 受阻。优先验证共享内核的系统容器 |
| 八项服务器功能已装好了吗？ | [k1 联合版](docs/phb110-split-server-2026-12-16.md)在同一次真机临时启动中全部通过，随后自动回到 A 槽原版 split1 | 新增功能未持久化。**k1 带强制重启计时器，禁止刷入** |

**读表方法**　P0 关系到在线和数据恢复，P1 是日常主功能，P2 按用途扩展，P3 保留研究方向。难度为剩余集成和验收的估计，低为配置与复测，中为跨服务联调，高涉及驱动、启动链或长时间实测。手机交付必验项仍须逐一通过。

**勾选规则**　勾选只对应本行写明的环境和结果。更新时附构建号、入口、实测和日志位置，旧版通过与新回归并列保留。[当前进度](docs/status.md)汇总证据，[验证记录](docs/validation.md)按轮次追溯。配置可用、QEMU 通过、临时启动和内置常驻分开记录。

## 常开可靠性

- [x] **内置基础**　[split1 普通重启](docs/phb110-irq-2026-12-16.md#现场安装)后 RPMh、UFS 中断分别在 CPU1、CPU2 计数，USB NCM、Wi-Fi、图形登录和 Docker 网桥恢复。
- [x] **临时联合验收**　[完整 Ubuntu k1](docs/phb110-split-server-2026-12-16.md#phb110-实机联合验收)完成八项功能，六个 UFS 盘只读、零写入，返回原 split1。
- [ ] **P0 · 高 · 整机长稳**　[12 月 15 日软锁死](docs/phb110-irq-2026-12-16.md)的根因未定。先复读启动身份和上一轮日志，分别跑空闲、熄屏唤醒、照片索引与并发 I/O。过夜后扩到连续 7 天，记录启动次数、IRQ 增量、UFS 延迟和失联时段。无意外重启、卡死、阻塞及无法恢复的服务才通过。
- [ ] **P0 · 高 · Wi-Fi 空闲掉线**　[k2 过夜测试](docs/phb110-stability-2026-12-16.md)记录到 34 次中断。[split1 两次复测](docs/phb110-stability-2026-12-16.md#split1-空闲断线复测)均在空闲约 300 秒后断开。换接入点，核对接入点日志并比较过夜掉线、重连和电量。先用 USB 采样，避免探测流量干扰空闲，再用独立供电复核。熄屏后新建 SSH 和访问服务均应成功。
- [ ] **P0 · 高 · 持续供电与温控**　[限充](docs/charge-limit.md)已恢复 75/80，短负载可读频率和温度。实测跨阈值停充、续充、插拔与原装充电器功率。记录持续转码时的电量、温度、吞吐和降频，确认不会反复掉电或重启。
- [ ] **P0 · 中 · 业务备份与恢复**　[旧根归档](docs/reflash-2026-12-11.md)排除了容器卷。定期异机加密备份照片原件、数据库、Compose 配置和卷，列明排除项。用隔离目录恢复一次，核对文件摘要、照片数量和实际检索，记录恢复耗时。
- [ ] **P0 · 高 · 内核更新与回滚**　[外置回退](docs/validation.md#外置-ubuntu-的内核更新和回退)和[离线故障测试](docs/offline-recovery-2026-12-15.md)已有记录。新内核、DTB、initramfs 和模块成套验证。临时启动后演练退回已知可用组，核对根、服务和数据，再评估自动回滚。保留 [k2](docs/full-2026-12-15.md)、[link6](docs/stable-2026-12-15.md) 和 [12 月 13 日组](docs/boot-a-2026-12-13.md)。
- [ ] **P0 · 高 · 无人值守恢复**　现有计时器仅保护指定试验。先验证未登录、锁屏、Phosh 退出、断网重连和服务异常后 SSH 与容器可恢复。分别验证电池接管、低电关机和来电自启，记录哪些情况仍需现场按键。
- [ ] **P1 · 高 · 制作常驻服务器候选**　移除试验专用返回计时器和临时数据目录，打包配套模块与正式服务，保留现有数据、管理入口和回退组。先跑外置与联合版回归，获当次授权后再做内置验证。普通重启后逐项复验下表和手机必验项。

连续 7 天是建议的验收目标。出现假死、存储阻塞或不明重启时先保存上一轮证据，再决定是否继续。

## 服务器八项

[内置工具](docs/server.md)已覆盖 SSH、Git、rsync、tmux、Python venv、Docker Engine、Compose、Buildx 和 containerd。[原 split1 逐项核查](docs/phb110-server-2026-12-16.md#八项功能)与 [k1 临时联合实测](docs/phb110-split-server-2026-12-16.md#phb110-实机联合验收)使用不同环境。下表最后一列是常驻版验收条件。

| 用途 | 优先级 / 难度 | 原 split1 | k1 一次启动通过的范围 | 常驻版待验 |
| --- | --- | --- | --- | --- |
| Docker 应用联网 | P1 / 中 | 默认桥可恢复，双栈在独立实例通过 | Buildx 构建、Compose 编排、DNS、双栈出站伪装和入站端口映射 | 两台设备实测服务访问，核对预期监听接口、重启后卷与网络、断网重连 |
| CPU 配额 | P1 / 低 | 缺 `cpu.max` | 25% 配额下忙循环被限流 | 限制索引容器，核对实际 CPU 占用与前台响应 |
| Samba 共享与 CIFS 挂载 | P1 / 中 | 临时用户态读写通过，缺内核挂载 | SMB 3.1.1 认证、中文文件读写、只读重挂校验 | 电脑访问手机、手机挂 NAS，两种方向均验证权限和重连 |
| WireGuard 远程接入 | P1 / 中 | 缺模块和工具 | 隔离双端握手，双向 ping 无丢包 | 以实际对端验证访问范围、断线恢复及原 SSH 可用性 |
| Cockpit 运维 | P1 / 中 | 临时登录页与采集器可用 | 回环 HTTPS、健康检查、CPU 等四类指标 | 保留本机监听，验证浏览器登录、普通用户权限及注销 |
| ZRAM 缓解内存压力 | P1 / 低 | 无活动交换区，缺模块 | 2 GiB LZ4 交换区，独立设备压缩读回 | 重启自动启用，对比索引峰值内存、交换量、延迟及耗电 |
| 块 I/O 限速 | P1 / 中 | 缺 `io.max` | ZRAM 上读写各限 1 MiB/s | 在获准的数据盘用临时文件直读写，核对限速、校验和与前台延迟 |
| 双栈策略路由 | P2 / 中 | 缺多路由表 | 两个地址族命中表 101，清理后路由消失 | 实测 Wi-Fi、VPN 与蜂窝的选路、失联回退和管理链路连续性 |

构建入口见[外置服务器版](docs/phb110-server-2026-12-16.md#构建与复验)和[联合试验](docs/phb110-split-server-2026-12-16.md#构建与复验)。安装运维工具不会替换内核。

## 照片与视频

| 任务 | 优先级 / 难度 | 已有进展 | 完成条件 |
| --- | --- | --- | --- |
| Immich 人脸检测和识别 | P1 / 高 | **2026-12-25 已跑通原生 Ubuntu Hexagon v73 HTP（[htp.md](docs/htp.md#immich-原生-npu-端到端落地2026-12-25)）**：`salami-cdsp-npu.service` 冷重启自启；`buffalo_l` v2 检测 120 节点、识别 133 节点，合并 `/predict` 热身 **58.0 ms vs CPU 605.3 ms（10.4×）**、`box_delta=0.0 px`、`cosine=0.99996335`，无 CDSP 自动回退 CPU | 接入正式 Immich 主服务并验证大批量照片持续索引与重启恢复 |
| Immich 智能搜索 | P1 / 高 | **2026-12-25 已跑通原生 Ubuntu Hexagon v73 HTP**：`ViT-B-32__openai` v2 图像（266 节点，**48.3 ms vs 151.4 ms，3.1×**，`cos=0.99997015`）与文本（266 节点，**31.0 ms vs 100.2 ms，3.2×**，`cos=0.99999533–95`，Top-1 排序一致），冷重启复验通过 | 接入正式 Immich 主服务验证多语言/大图库召回与功耗 |
| Iris 与 FFmpeg | P1 / 高 | 12 月 24 日已在内置 PHB110 部署 [`+salami1` 四包补丁](docs/iris-ffmpeg.md)：H.264/HEVC 硬编通过 720p/1080p/竖屏/`854×480`/4K（4.7–35.1×，PSNR 38.6–41.6 dB）与 40/40 压测；1080p HEVC→H.264 全硬件转码 13.3×；新增 `av1_v4l2m2m` 硬解 MP4/WebM 与 `libdav1d` 逐像素一致（PSNR `inf`） | 接入 Immich/Jellyfin 验证容器权限、长片音画同步与温升，并跟踪 `hevc_v4l2m2m` 偶发 `ffmpeg_dec.c:755` 断言 |
| Immich 视频与 Jellyfin | P2 / 高 | 应用转码未验 | 分别提交真实转码任务，确认容器权限、硬件占用、输出可播放及不支持格式的软解回退 |
| Vulkan 计算与本地模型 | P2 / 中 | Adreno 图形渲染已验，计算负载待测 | 运行计算样例和小模型，核对结果、峰值内存、持续速度和每次任务耗电 |

## 服务器扩展

以下配置依据与 [split1 清单](config/phb110-split1-20261216.sha256)匹配的 `kernel.config`。模块或选项存在，只说明具备测试基础。未列入联合测试的功能继续单独验收。

| 用途 | 优先级 / 难度 | 现状和下一步 |
| --- | --- | --- |
| 多容器隔离与资源监控 | P1 / 中 | 内核已有命名空间、OverlayFS、Seccomp、内存、PID 和 CPU 集合控制。补实测容器限额与并发压力。新 Phosh 构建已接入 AppArmor，[精简 QEMU 强制策略测试](docs/validation.md#12-月-16-日-apparmor)通过，待完整镜像和真机验证容器策略。PSI 尚未启用 |
| 服务访问范围 | P1 / 中 | Cockpit 候选只监听回环，Samba 默认不自启。列出 NCM、家庭网、VPN 和蜂窝各自允许的服务，验证重启与切网后 IPv4 / IPv6 均符合预期 |
| 存储健康和告警 | P1 / 中 | 可读取 UFS 和系统日志。确认可用寿命、温度、空间与 I/O 错误指标，验证告警和日志轮转，缺失指标标明不可用 |
| USB 有线网络 | P1 / 中 | 已有 RTL8152、AX88179 和 CDC Ethernet 模块。用扩展坞验证 DHCP、双向传输、拔插和同时充电 |
| Linux 文件共享 | P2 / 中 | 有 NFS 客户端，缺 NFSD。按需启用服务端，从另一台机器挂载、断网重连、比对文件和权限 |
| 外置盘格式与加密 | P2 / 中 | ext4 已用，UAS、Btrfs 有支持。快照恢复待验，XFS、dm-crypt 未启用。仅在指定测试盘验证挂载、快照恢复与 LUKS 解锁 |
| 容器独立地址与限流 | P2 / 中 | TUN、VLAN、Macvlan、IPVS 有支持，IPvlan、HTB、CAKE 未启用。分有线和 Wi-Fi 验地址可达、限速与延迟 |
| 蜂窝备用出口 | P2 / 高 | 先恢复 LTE，复验 5G。再模拟主链路断开、恢复，验证 DNS、流量出口、回切及流量上限 |
| 多节点与多盘 | P3 / 高 | VXLAN、Geneve、Bonding、软件 RAID、LVM thin 和设备映射器快照未启用。出现多机或多盘需求后，再评估 Kubernetes、iSCSI 及故障恢复成本 |

## 手机硬件

[真机累计记录](docs/status.md#真机验收)包括旧版和临时试验。下列 P0/P1 项也影响服务器的管理或恢复。**交付时**要在同一套镜像复验内屏、触控、软键盘、GPU、无线、音频、充电、休眠唤醒、蜂窝数据及内核回退。首次开机、唤醒和重启恢复分别等机主在场确认，未目视的画面保留为未确认。

| 项目 | 优先级 / 难度 | 已实现或实测 | 待完成与验收 |
| --- | --- | --- | --- |
| [LTE 与 5G](docs/cellular.md) | P0 / 高 | k2 曾通过 LTE 和 5G。12 月 16 日原 split1、k1、回退后均有 LTE 注册但绑定 HTTPS 失败，当轮无活动 NR | 先查普通数据承载、账户与网络状态，复验 LTE 外网和重连。再同时核对 ModemManager、QMI、活跃 NR、绑定 HTTPS 和收发增量，保留 4G 回落 |
| [Wi-Fi 与 USB NCM](docs/phb110-irq-2026-12-16.md) | P0 / 高 | 两路 SSH 和 USB 双向校验通过，Wi-Fi 仍会空闲断线 | 完成上方过夜对照，复验 2.4 / 5 GHz、漫游与拔插重连 |
| [启动、UFS 与 OTG](docs/validation.md#这台-phb110-的回退路径) | P0 / 高 | A 槽内置 ext4、外置救援根、六盘 GPT 校验均有记录 | 冷启动、USB 角色切换和救援回程后核对根与服务。扩展坞、键鼠、外置声卡和盘供电待验 |
| [电池与挂起](docs/charge-limit.md) | P0 / 高 | 限充开关已装，熄屏联网时关闭自动挂起。RTC 清醒时闹钟通过 | 验证充电阈值、快充功率和温控。单测深度挂起、RTC / 按键唤醒，核对根盘、无线和耗电 |
| [内屏、GPU 与触控](docs/status.md#真机验收) | P1 / 中 | 1440×3216、120 Hz、Freedreno EGL 与 Turnip Vulkan 有记录，外置触控登录通过 | 实屏确认 Phrog、Phosh、软键盘、多点触控、刷新率切换、低亮度与 HBM。另验双击唤醒和手套模式 |
| [蓝牙](docs/validation.md#12-月-24-日蓝牙冷启动修复) | P1 / 中 | WCN7850 上电与扫描通过；12 月 24 日清除 `dbus-broker` 回退 `dbus-daemon` 后冷启动恢复（A2DP 端点已注册）。现内核未开 `CONFIG_BT_RFCOMM`/`CONFIG_UHID` | 配对实体蓝牙设备验证耳机播放与自动重连；后续按需在内核开启 `RFCOMM`（HFP 免提）与 `UHID`（BLE HID 键鼠） |
| [扬声器与麦克风](docs/validation.md#12-月-24-日音频-apm-超时与-gpr-端口未注册报错修复) | P1 / 中 | 双功放播放、双麦 PCM 录回通过；12 月 24 日修复开机 APM 超时与 GPR 端口未注册报错，重启、桌面音频重载及 33 轮开关压测均保持 `0` 条报错（未改启动分区，支持一键回退） | 实听左右声道与双麦回放，复测切换输出、音量和失真 |
| [短信与通话](docs/cellular.md#通话与短信) | P1 / 高 | IMS 能注册，旧版有双向短信、通话下行和数字上行音。12 月 16 日后续试拨对端未收到，短信发送失败 | 将信令、实际送达和语音分开。经授权验证短信界面收发、来电与呼出、双向真人复述、挂断后媒体恢复 |
| [SSC 与自动显示](docs/auto-display.md) | P1 / 高 | [split1 已部署并重启，六路有数据](docs/validation.md#12-月-16-日-phb110-外设统一升级)，自动亮度开启、旋转锁关闭 | 多次冷启动确认自动初始化，实测明暗变化、四向旋转、方向锁和唤醒恢复 |
| 运动、方向与距离 | P2 / 中 | 加速度计、陀螺仪、磁力计有静止读数，距离仅见远状态 | 运动响应、磁校准与航向、远近切换和通话近脸灭屏逐项验 |
| [按键、拨杆和振动](docs/hall-slider.md) | P2 / 中 | 旧版机主确认三档和振动，split1 新包重启后读到中档，电源、音量键已枚举 | 现场复核三档反馈、逐键按放及[截屏组合键](docs/validation.md#12-月-6-日-phosh-截屏组合键) |
| [手电筒](docs/validation.md#12-月-6-日-phosh-手电筒快捷设置回归) | P2 / 低 | 曾用后置光感测到亮灭，旧版出现过 PMIC 通道故障 | 在交付版反复点按快捷开关，确认亮度、关闭和异常后复位 |
| [GNSS](docs/gnss.md) | P2 / 高 | 能搜星和跟踪，尚无真实定位 | 开阔处验证首次有效定位、连续轨迹和停止后释放。单列北斗参与情况 |
| [NFC](docs/firmware.md#拨杆和-nfc-的-ram-探针) | P2 / 中 | 真机注册并轮询，模拟标签通过 | 用实体测试标签验证识别、NDEF 读取、无卡超时和射频关闭 |
| [四颗摄像头](docs/validation.md#12-月-25-日单机模组-eeprom-出厂校准salami3暗角与高光紫边修复及声画相机应用闭环验收) | P2 / 高 | 2026-12-25 已部署 `libcamera 0.7.0-1ubuntu2+salami3`（单机出厂 EEPROM OTP 双色温白平衡/`17×13` GPU 暗角补偿/三后摄 AF 行程、跳过序列号）与桌面收口（中文命名、隐藏原始节点、`dma_heap` ACL 修复、Snapshot 默认硬编）：`imx581`/`imx890` 四角提亮 `+10.2%`/`+16.6%`、高光紫边 `0.00%`、`imx890` AF 锁定 `bestPos=918`、GPU 12/12 切换零错；10s 扬声器→麦克风 `720p30` H.264/AAC 回环（SNR `64.7–69.3 dB`）与 Snapshot 50.0 实时取景 GUI 验收通过 | 机主方便时可选复核室外日光色感与手持近/远景对焦观感；后续做色卡矩阵精调、OIS（`bu63169` + `0x58` EEPROM）与多帧 HDR |
| 屏下指纹 | P3 / 高 | 无录入或认证通过记录 | 先确认驱动与可用认证接口，再评估录入、识别和失败回退 |
| [桌面与应用](docs/validation.md#12-月-25-日-firefox-webgl-与-mesa-llvmpipe-sve-非法指令崩溃修复mesa-salami1) | P2 / 中 | 缩略图修复仅过 QEMU；**2026-12-25 已安装 `mesa +salami1` 修复 Firefox WebGL / `llvmpipe` SVE `SIGILL` 崩溃**，软件虚拟显示与 Adreno FD740 硬件 WebGL 1/2 3D 均真机通过 | 真机验证返回抽屉后预览仍更新、实屏浏览 3D 网页观感及唤醒后交互 |

## 虚拟化

| 路线 | 优先级 / 难度 | 进度和验证目标 |
| --- | --- | --- |
| Incus / LXC 系统容器 | P2 / 中 | **2026-12-26 已部署并通过独立重启验收（[incus.md](docs/incus.md)）**：Zabbly Incus `6.0.7` LTS，`dir` 池 `default` + `incusbr0`（`10.118.0.1/24`）+ Docker 共存 + 蜂窝 `8443` 拦截 + Web UI/客户端证书双路径；`uid_map`、AppArmor、DNS/HTTPS、cgroup v2（`memory.max`/`cpuset`/`cpu.max`）、`proxy` 转发与真实普通重启自启均通过（Immich 4/4 健康、`0` 失败单元）。待补长期多容器压测与快照备份恢复 |
| 手机端 QEMU 软件模拟 | P2 / 中 | 当前 QEMU 结果来自构建机。手机上另测小型 ARM64 客体启动、内存和速度 |
| [KVM / EL2](docs/kvm-el2-2026-12-11.md) | P3 / 高，受阻 | 已开 `CONFIG_KVM=y`，日志仍为 `HYP mode not available`。取得适用于 PHB110 的受支持交接路径后，再验 KVM 设备和真实客体 |
| Gunyah 与硬件直通 | P3 / 高，受阻 | 当前没有可用客体管理入口。待厂商接口和设备隔离条件明确后再评估。没有 BMC / IPMI 带外管理证据，需保留现场救援 |

## Sailfish OS 可借鉴的设计

以下是 Ubuntu / Phosh 的候选做法，均未作为本项目新增功能验收。

| 参考 | 优先级 / 难度 | 本项目如何验证 |
| --- | --- | --- |
| [systemd 会话分层](https://docs.sailfishos.org/Reference/Core_Areas_and_APIs/#session-management) 与 [nemo-keepalive](https://github.com/sailfishos/nemo-keepalive) | P1 / 中 | 把常开服务与桌面会话分开。比较常开模式锁屏可达性与日用模式合并后台任务后的耗电。Wi-Fi 空闲掉线独立排查 |
| [MCE 充电策略](https://github.com/sailfishos/mce/blob/master/modules/charging.c) | P1 / 中 | 沿用现有 75/80 限充，评估一次充满选项，验证拔线或满电恢复原策略 |
| [按网络切换防火墙策略](https://docs.sailfishos.org/Support/Help_Articles/Firewall/) | P1 / 中 | 按接口划分管理和共享范围，检查从家庭 Wi-Fi 切到蜂窝时共享服务能否及时收回，同时保留 USB 管理 |
| [定时备份](https://docs.sailfishos.org/Support/Help_Articles/Backup/Backup_and_Restore/) | P1 / 中 | 只在选定网络和供电条件下备份，显示上次成功时间、遗漏和恢复结果 |
| [CSD 硬件自检](https://docs.sailfishos.org/Support/Help_Articles/Test_Tool_CSD/) | P1 / 中 | 将现有探针按硬件分组，结果分成自动通过、需人确认、失败与未测，导出时去掉设备标识 |
| [usb-moded](https://github.com/sailfishos/usb-moded#functional-overview) | P2 / 中 | 列明充电、NCM 维护和 OTG 当前模式。验证断线清理、失败恢复及外置根占用时的保护 |
| [主屏应用卡片](https://docs.sailfishos.org/Develop/Apps/UI/#home) | P2 / 中 | 在 Phosh 快捷设置或通知里显示备份、网络和限充状态，锁屏隐藏敏感内容。先通过已有缩略图回归 |
