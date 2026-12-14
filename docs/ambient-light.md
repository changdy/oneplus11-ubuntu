# PHB110 环境光实机验证

2026-12-14 在国行一加 11 项目 22811 上测试，底包为
`PHB110_15.0.0.831(CN01)`，Ubuntu 构建为
`phb110-ubuntu-userdata-20261205T050700Z`，内核为
`7.3.5-salami-phosh-adsp-rpmh-trial`，使用 A 槽。当前没有拿到真机 lux。

## 验收方式

在手机上保持同一条 `ssccli --sensor=light` 订阅。每条有效读数记录带时区的接收时间、
相对第一条读数的单调时钟间隔和 lux。首条与至少一秒后的读数数值不同时通过。
零照度有效。跳过负数、未完成的行和其他设备输出。脚本不设置背光，也不打开手电。
时间为主机收到事件的时刻，无法据此还原 DSP 内部采样时刻。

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
  QRTR 节点 5 未发布 SSC 服务 400。还需在一次新开机的首次连接验证分目录版本，并在连接前采集传感器诊断。
  当前证据不足以确定索引重写与服务缺失之间的因果关系。

## 复验流程

遵循 [实机操作与回退](../AGENTS.md) 的设备、底包、解锁状态、槽位和恢复条件核对要求。
无需更换内核、安装常驻服务或写入原厂分区。请勿通过停止 ADSP 来重试。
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

`attach` 遇到已发布的 SSC 直接采样，已有其他进程持有 FastRPC 时退出。
`stage` 和 `attach` 核对内核、ADSP 和原厂分区，使用只读 dm 映射与禁止日志重放的 persist 挂载。
监听器仅能写入 RAM 中的注册表副本，退出时停止，并设置独立运行时限。试验目录含本机校准数据，
只应保留在私有 tmpfs。结束后核对挂载和监听器均已释放，再清理本轮临时目录。

## 本机记录

[构建与 QEMU](../build/phb110-als-20261214/test3.log) ·
[首次连接](../build/phb110-als-20261214/second-start.log) ·
[目录与时间戳](../build/phb110-als-20261214/mtime.log) ·
[新工具真机提取](../build/phb110-als-20261214/test3-live.log) ·
[再次连接](../build/phb110-als-20261214/reattach.log) ·
[配置请求和启动摘要](../build/phb110-als-20261214/final-status.log) ·
[试验后状态](../build/phb110-als-20261214/final-status2.log)。
本机日志、私有校准数据、二进制和固件不随代码分发。
