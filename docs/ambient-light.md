# PHB110 环境光实机验证

2026-12-14 在国行一加 11 项目 22811 上测试，底包为
`PHB110_15.0.0.831(CN01)`，Ubuntu 构建为
`phb110-ubuntu-userdata-20261205T050700Z`，内核为
`7.3.5-salami-phosh-adsp-rpmh-trial`，使用 A 槽。当前没有拿到真机 lux。

## 验收方式

在手机上保持同一条 `ssccli --sensor=light` 订阅，或锁定直接通道找到的单个光感。
每条有效读数记录带时区的接收时间、相对第一条读数的间隔和 lux。
直接通道保留事件头的 `event_ns` 并据此计算间隔，丢弃重复和倒序事件。
通过 libssc 订阅时只得到文本，使用接收端单调时钟计算间隔。
首条与至少一秒后的读数数值不同时通过。
零照度有效。跳过负数、未完成的行和其他设备输出。脚本不设置背光，也不打开手电。
接收时间与事件时间分开记录。直接通道的时间单位已通过真机注册表事件核对，尚待光感实测。

| 退出码 | 采样结果 |
| --- | --- |
| 0 | 输出两次不同照度和 `PASS` |
| 1 | 收到样本，未确认照度变化 |
| 2 | 未得到有效样本、服务缺失或客户端失败 |

构建、校验、挂载或启动失败时还要查看对应错误，只有采样器的 `PASS` 能作为通过依据。
先前的 [QEMU 桌面接口验证](validation.md#12-月-6-日-ssc-光感与旋转的桌面接口) 使用模拟数据。

## 本次观测

- 原厂传感器清单含 `ambient_light` 和 `ambient_light_rear`。当前 libssc 的
  `light` 请求使用前者。ADSP 诊断握手确认有 `msm/adsp/sensor_pd`。
- 12:10 左右尝试独立重载 ADSP 后，USB 和 Wi-Fi 断开，手机意外整机重启。没有获得可确认重启原因的日志。
  重新连接后核对 A 槽 `boot_a` 摘要未变，重新运行 GPU 准备服务及 UPower，确认充电阈值为
  75% 和 80%，图形登录进程在运行。实屏未目视验证。此次代码不操作 remoteproc。
- 重启后首次连接前曾在内存中单独试验 SMEM 130（5236 字节）和 SMP2P 的
  `sleepstate` 位 12。临时模块已卸载，共享内存项可能保留至下次启动。未将这些试验集成进工具。
- 12:12 的首次 FastRPC 连接使用原合并目录。ADSP 请求了 `sns_reg_config`、
  `sns_cm`、`alsps_platform.config` 及 TCS3701 配置。配置访问不证明芯片成功上电或开始采样。
  500 个注册表组中，仅 `sns_reg_config` 的 JSON 内容发生变化。其索引含所有原厂路径及新增的合并路径。
- 原厂索引分别列出 88 个 Vendor 和 17 个 ODM 路径。两边都有 `qsh_ble.json`。
  新版文件服务分别映射 `/vendor/etc/sensors/config` 和 `/odm/etc/sensor/config`，
  保存原始 `sns_reg_config` 和 JSON 修改时间。真机确认 105 个路径及时间戳与索引全部匹配。
  原有 initramfs 构建继续使用默认的合并模式。
- 12:34 在同次开机内关闭临时监听器、换用新版本，完整等待 120 秒，没有观察到新的文件请求。
  QRTR 节点 5 未发布 SSC 服务 400。
- 12:39 经机主授权正常重启当前 Ubuntu 一次。在本次开机的首次 FastRPC 连接前开启 ADSP 诊断。
  分目录版本记录到 498 个注册表文件解析返回 0。前后光感平台、TCS3701 和 `sns_cm` 均成功。
  工厂色温测试文件 `spectrum_test_data` 缺少组所有者，返回 5，未修改该文件。
  随后固件报告 `Successfully initialized registry`，默认配置含 `ambient_light`。
  索引重写消失，120 秒内仍未发布服务 400。原厂 Context Hub 使用的时差同步也已独立调用，
  传感器进程收到偏移值，服务未出现。
- 直接通道使用 `dsp_a` 上经过校验的原厂库。用静态 FastRPC 映射和私有 64 KiB DMA 缓冲区，
  为该缓冲区实现共享和释放回调。固件创建通道并返回了真实的 SUID 查询事件。
  查询全部公开条目后逐项读取属性，16 项中含注册表、设备模式、直接通道和数据记录服务，未看到光感。
  固件的采集引擎报告 `avail=0`、`sdc_state=3`，并记录 SDC 活跃比例 100%。
  这些现象仍不足以确定故障原因。
- 约 13:00 电话测试会话完成另一次正常重启。该次首次连接仅在临时 RAM 副本中把
  `dae.use_sdc` 从 1 改成 0，固件读到该组且解析成功。默认工具保持原厂设置。
  随后同一直接通道返回 `registry` 标识列表非空，`ambient_light` 和
  `ambient_light_rear` 列表均为空。尚未验证实际照度事件的编码、校准或变化。
  两次正常重启后均重新核对并恢复 UPower 的 75% 和 80% 充电阈值。
- 13:11 收尾时释放了临时监听器、挂载、映射、锁和四个 RAM 工作目录。
  固件已加载的临时设置和 SMEM 项可能保留至下次启动。系统未报告失败单元，
  Wi-Fi、USB 和 ADSP 在线，`boot_a` 摘要未变。
- 13:16 重新按名称查询，`registry`、`timer`、`device_mode`、`async_com_port` 均有标识。
  前后光感、`cct_rear`、`alsps`、`proximity`、`accel`、`gyro`、`mag`、
  `sensor_temperature` 和 `data_acquisition_engine` 的返回列表为空。
  这次查询覆盖了多类硬件，无法把问题定位到某一枚光感芯片。
- 13:17 直接读取固件内的注册表，收到五个消息号 514 的读回事件，含前后光感平台组、
  `default_sensors.ambient_light`、`sns_cm` 和 `dae`。固件内 `use_sdc=0`，
  原厂只读副本仍为 1。读回只证明注册表的值，无法证明采集引擎实际切换了模式。
  13:20 已清理此次 RAM 目录，USB 和 Wi-Fi 在线，阈值 75% 和 80%。此轮未重启。
- 13:26:59 至 13:27:24 在原内核同一次启动中使用新版采样器执行 `direct 120`。
  105 个路径与时间戳核验成功，注册表标识非空。前后光感在 15 秒发现窗口内均未发布标识，
  返回 2，未进入 120 秒采样阶段。没有照度样本。13:27:38 清理了临时目录和锁，
  核对 ADSP 正在运行、FastRPC 空闲、USB 和 Wi-Fi 在线、充电阈值 75% 和 80%。
- 13:27:54 只读检查当前内核的设备清单。三个 IIO 设备均未导出照度通道。
  现有 I²C 适配器的设备树地址是 `a90000`、`a98000` 和 `884000`，
  注册的客户端为触控、功放和霍尔器件。`geniqup@9c0000` 及其 I²C 子节点均为
  `disabled`。不能以固件中的 `bus_instance` 直接匹配 Linux 的 `/dev/i2c-N` 编号。
  未对总线发起扫描、读写寄存器或更改控制器归属。

## 待验证的内核时序

[独立内核试验补丁](../patches/salami-ssc-early-trial.patch) 在启动 ADSP 前准备全局
SMEM 项 130，保留已存在的项。Salami 设备树在 ADSP 边增加 `sleepstate`，
内核在发布时设置位 12，休眠时清零，恢复时置位。原先的临时模块是在 ADSP 启动后才补充这些信息。

在单独的 Linux 7.3.5 构建树用 `git apply --check` 核对补丁，再应用并编译
`drivers/soc/qcom/smp2p.o`、`drivers/remoteproc/qcom_q6v5_pas.o` 和
`qcom/sm8550-oneplus-salami.dtb`。反编译 DTB 确认 ADSP 节点与新增项。
ARM64 QEMU 使用模拟内存调用补丁里的函数，验证机型、目标处理器、已有数据和休眠位处理。

完整镜像已离线构建。补丁只在 `--ssc-trial` 时应用，默认构建不变。
使用 [基线脚本](../scripts/rebuild-phb110-base.sh) 的输出和原 AOSP 工具仓库，
在 Linux 文件系统上运行以下命令。此次 GCC 13 使用原构建的 Ubuntu
`13.3.0-6ubuntu2~24.04.1`，通过隔离挂载使用旧工具，不改系统编译器。

```sh
bash scripts/rebuild-phb110-boot.sh "$base" "$aosp_tools" "$new_ssc_output" --ssc-trial
bash scripts/probes/qemu-salami-ssc-boot.sh "$new_ssc_output"
```

构建先复现内置镜像，再编译内建的 SMP2P 和 ADSP 驱动。核对内核配置、内建符号、
initramfs 和配套模块。反编译设备树后仅允许 ADSP 的 `sleepstate` 子节点不同。
试验镜像通过 AVB 哈希核验。QEMU 使用该次构建的驱动函数检查 SMEM 边界和休眠位，
并启动实际 ARM64 Image，在虚拟机上如期拒绝六个几何参数不匹配的虚拟磁盘并关机。
此测试不包含真机 ADSP、光感和 Ubuntu 桌面启动。
另外单独重建既有 `--usb-trial`，镜像与内核 notes 均匹配
[第二版 USB 记录](phb110-usb-2026-12-14.md)。同时指定两种试验会在构建前被拒绝。

| 2026-12-14 产物 | SHA-256 |
| --- | --- |
| 重建的内置镜像 | `cf08fba56d73bfd83775a9b5024257a1fdabde0c12818faf3844eca1898d2071` |
| `ssc-trial/boot.img` | `b0560a026117c4fa21e50346398b9f4f014675667468a648be3c9e2588b46441` |
| 试验内核 notes | `ec2df0bb5eb94f2c22ba97e3507a28ccc9df3f3a4155fbcced757c8f11e5e4b0` |
| 更新事件时间的采样工具 | `92401cc84a9860f4c72eea6e1014acbe884082002470a2fbeb1ee487cfda1248` |

现场无人，按机主要求未试启动。以后如获授权且具备恢复条件，只临时加载已核验的
试验镜像。首次 FastRPC 连接前核对内核 notes、`sleepstate` 节点、ADSP 和启动
日志中的 `Salami SEE`、`Salami SSC`。使用原厂配置和下方 `direct` 入口，
分别记录服务 400、前后 SUID 和有效照度。试验后正常重启回原内置系统并复核。

## 复验流程

遵循 [实机操作与回退](../AGENTS.md) 的设备、底包、解锁状态、槽位和恢复条件核对要求。
单独运行采样工具无需更换内核、安装常驻服务或写入原厂分区。请勿通过停止 ADSP 来重试。
构建使用 Linux 文件系统、新输出目录、已初始化的主线参考子模块和配套 Ubuntu ARM64 根。
先从 [HexagonRPC](https://github.com/linux-msm/hexagonrpc/pull/27) 获取包含
`40e50412812adce9dddc2be9a4510ebce05eef89` 的仓库。从
[Debian libssc 软件包目录](https://deb.debian.org/debian/pool/main/libs/libssc/)
准备 `libssc-bin` 和 `libssc2` 的 `0.4.4-2.1_arm64.deb`。
构建脚本核对摘要，运行 ARM64 QEMU 测试，再生成 `ssc-tools.tar.gz`。

```sh
bash scripts/peripherals/build-salami-ssc.sh "$hexagonrpc" "$deb_dir" "$arm64_root" "$new_out"
```

把归档传入手机上 root 独占的新目录 `mktemp -d /run/salami-als.XXXXXXXX`，核对归档
SHA-256 后在该目录解包。按需要选择一种模式，使用新目录重复每次准备操作。

| 手机命令 | 用途 |
| --- | --- |
| `bash bin/run-salami-light.sh sample 120` | 仅使用已经可用的 SSC 服务采样，默认模式 |
| `bash bin/run-salami-light.sh stage` | 只检查配置提取和工厂索引，不连接 FastRPC |
| `bash bin/run-salami-light.sh attach 120` | 在空闲的 ADSP 上准备 RAM 副本，启动临时文件服务，最多等 120 秒发现 SSC，再订阅光感 |
| `bash bin/run-salami-light.sh direct 120` | 服务 400 缺失时，经 FastRPC 查询注册表和两个光感。最多等待 15 秒发现标识，再给首个可用光感单独开通道 |

`attach` 和 `direct` 遇到已发布的 SSC 直接使用 libssc，已有其他进程持有 FastRPC 时退出。
准备文件树前核对内核、ADSP 和原厂分区，使用只读 dm 映射与禁止日志重放的 persist 挂载。
监听器仅能写入 RAM 中的注册表副本，退出时停止，并设置独立运行时限。试验目录含本机校准数据，
只应保留在私有 tmpfs。结束后核对挂载和监听器均已释放，再清理本轮临时目录。

## 本机记录

[构建与 QEMU](../build/phb110-als-20261214/test6.log) ·
[首次连接](../build/phb110-als-20261214/second-start.log) ·
[目录与时间戳](../build/phb110-als-20261214/mtime.log) ·
[新工具真机提取](../build/phb110-als-20261214/test3-live.log) ·
[再次连接](../build/phb110-als-20261214/reattach.log) ·
[配置请求和启动摘要](../build/phb110-als-20261214/final-status.log) ·
[试验后状态](../build/phb110-als-20261214/final-status2.log) ·
[分目录首次连接](../build/phb110-als-20261214/normal-registration.log) ·
[时差同步](../build/phb110-als-20261214/time-trial.log) ·
[直接通道属性](../build/phb110-als-20261214/dc9-result.log) ·
[SDC 对照](../build/phb110-als-20261214/sdc-loaded.log) ·
[直接光感查询](../build/phb110-als-20261214/test6-direct.log) ·
[内核编译产物](../build/phb110-als-20261214/early-objects.sha) ·
[模拟 SMEM 验证](../build/phb110-als-20261214/early-logic.log) ·
[收尾状态](../build/phb110-als-20261214/clean-status.log) ·
[扩展标识查询](../build/phb110-als-20261214/dc12-result.log) ·
[注册表读回](../build/phb110-als-20261214/dc13-result.log) ·
[再次清理](../build/phb110-als-20261214/review-clean.log) ·
[整机编译](../build/phb110-als-20261214/sscboot2.log) ·
[镜像清单](../build/phb110-als-20261214/sscboot2/SHA256SUMS) ·
[USB 回归](../build/phb110-als-20261214/usb-control.sha256) ·
[试验内核 QEMU](../build/phb110-als-20261214/qemu-ssc-final.log) ·
[新版采样器测试](../build/phb110-als-20261214/test7.log) ·
[新版真机复测](../build/phb110-als-20261214/test7-final-direct.log) ·
[临时资源清理](../build/phb110-als-20261214/final-direct-clean.log) ·
[当前内核控制器](../build/phb110-als-20261214/final-controllers.log)。
本机日志、私有校准数据、二进制和固件不随代码分发。
