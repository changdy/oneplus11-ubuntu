# PHB110 蜂窝重连崩溃修复

2026 年 12 月 14 日。经机主授权，已在国行 PHB110 内置 Ubuntu 26.04.1 ARM64 安装 `1.25.95-1ubuntu1+salami1`。三轮 LTE 数据连接重建未触发 ModemManager 崩溃。蜂窝外网 HTTPS 仍未通过。原版回退在 QEMU 中验证，手机保留修复包。

## 内置版安装和三轮重连

08:38 至 08:41 只读检查了内置系统。原版 ModemManager 日志自 12 月 12 日晚到 14 日 07:45 共保留 22 条 `status=11/SEGV` 退出记录。未逐一取得堆栈，不能将所有退出归为同一原因。[安装前 LTE](../build/phb110-cellular-reconnect-20261214/before-install.log)接口收发正常，但三个 HTTPS 目标均超时。两处[明文联网检查](../build/phb110-cellular-reconnect-20261214/before-transport.log)均返回 302，目标域名 `a.189.cn`，未跟随跳转。

安装前等待独立的显示试验 P2 结束。根据[本轮 Fastboot 读数](../build/mm-lab-20261214/series-P2/P/fastboot.log)核对解锁状态和 A 槽。08:53:34 [内置版恢复核验](../build/mm-lab-20261214/series-P2/return/installed.log)完成。经已配对的 USB NCM SSH 确认启动标识前缀 `40c88d6d`、项目 22811、COS15 831 配套分区、内置版内核、根盘、原版包与运行进程摘要。没有活动电话，81voltd 未运行。08:53:57 安装修复包，未刷写启动镜像、切槽、更换基带、启动 IMS 或发起整机重启。安装前的 qmapmux0.0 索引为 5，升级后于 08:54:19 观测到索引 6。

| 开始时间（北京时间） | qmapmux0.0 接口索引 | 服务 PID | 自动重启次数 | 绑定蜂窝的 HTTP |
| --- | --- | --- | --- | --- |
| 08:54:35 | 6 → 7 | 5515 | 0 | 302，电信门户 |
| 08:54:52 | 7 → 8 | 5515 | 0 | 302，电信门户 |
| 08:55:08 | 8 → 9 | 5515 | 0 | 302，电信门户 |

[现场记录](../build/phb110-cellular-reconnect-20261214/live-install.log)中的每轮使用同一个 NetworkManager GSM 配置，确认旧接口消失，再建立连接，均为 LTE。每轮三个 HTTPS 目标仍超时，随后 HTTP 检查的接收和发送计数分别增加 312 和 307 字节。该结果验证了连接重建、服务稳定性和往返流量，不能证明普通外网访问正常，也不能据此确认门户重定向的原因。

08:55:44 [安装后复核](../build/phb110-cellular-reconnect-20261214/verified-install.log)确认磁盘文件及运行进程均使用修复版摘要，服务无新崩溃记录，失败服务数为零，Wi-Fi 与 GSM 已连接。现场临时安装文件已从内存清理。10:43 [正常重启验证](phb110-volte-boot-2026-12-14.md)确认运行进程仍使用修复版，LTE 与 IMS 自动恢复。长期自然掉网和跨基站切换仍需观察。

## 问题范围

12 月 11 日的[手机堆栈](../build/peripheral-goal-20261210/mm-native-watch-20261211-complete.log)记录到 ModemManager 在 `mm-netlink.c:242` 崩溃。重连时曾在 `qmapmux0.0` 出现后约 20 毫秒复现。原程序移除事务后还要从该事务读取完成回调。[上游提交 9317cbc](https://chromium.googlesource.com/external/gitlab.freedesktop.org/mobile-broadband/ModemManager/+/9317cbc4702c7d6283e42a498cd9812e19eeccf3)提前保存回调，再移除事务。此次只应用对应的[回移补丁](../patches/modemmanager-netlink-lifetime.patch)，保留发行版插件、服务文件、安装脚本和依赖。没有合入短信、IMS、通话或内核试验。运营商拒绝 NR、无线掉网和短信投递失败需另行判断。

## 软件包与验证

本机目录为 `build/phb110-cellular-reconnect-20261214/`。原版来自 Ubuntu resolute main 的 ARM64 软件源，源包和原版 deb 均按签名索引核对。修复版是本地构建。复编时用原包时间 `SOURCE_DATE_EPOCH=1797207229` 生成 deb，避免归档时间变化。12 月 14 日从源码重新编译，守护进程与原先完全一致，固定时间后 deb 也逐字节一致。以下摘要可与 [SHA256SUMS](../build/phb110-cellular-reconnect-20261214/SHA256SUMS) 交叉核对。

| 文件 | SHA-256 |
| --- | --- |
| modemmanager_1.25.95-1ubuntu1+salami1_arm64.deb | `c92b4974dcad462da9f6f020565da70ac608bfb70ed536458f0f4306f5025a39` |
| modemmanager_1.25.95-1ubuntu1_arm64.deb | `67c05be7e5b78585d04f24807a902445b2287821001c0cfc2919c25e932614d0` |
| 修复版 /usr/sbin/ModemManager | `3064a0ca6815308e25034c4e1a62afc536f333039d302c291bd0ec96ecd6a977` |
| 原版 /usr/sbin/ModemManager | `ce1c22f8225d22c1305d02aea93e157c212dcc8b91c03aad59d7e0b22739625b` |

- [程序及依赖核对](../build/phb110-cellular-reconnect-20261214/test-netlink.log)通过。包内变更限于服务程序、版本字段及程序校验值。导出符号列表和动态依赖与原版一致。使用同一次编译的 Netlink 对象在 ARM64 用户态模拟下完成 100 轮，每轮 24 次并发只读查询。
- [两次启动](../build/phb110-cellular-reconnect-20261214/qemu.log)使用同一份一次性 USB 根盘。首次从原版升级，确认服务重启后进程摘要、D-Bus 和通用插件。再重启一次服务，关机后第二次引导确认仍运行修复版。两次引导各运行 2,400 次查询，再安装原版，核对原进程文件摘要和包状态。共 7,200 次查询针对回环接口，不涉及真实基带。
- [离线根文件系统测试](../build/phb110-cellular-reconnect-20261214/test-staging.log)验证错误摘要和不匹配的基础版本均被拒绝，正确包可安装，`dpkg --audit` 和 `apt-get check` 通过。

## 追加的 RMNET 虚拟接口回归

在 [ARM64 QEMU](../scripts/probes/qemu-mm-reconnect.sh) 中，单独的[测试进程](../scripts/probes/test-mm-rmnet-reconnect.c)链接本次服务程序构建出的 `mm-netlink.c.o`，在独立的网络命名空间中使用 veth 和内核 rmnet 驱动。每轮创建 `qmapmux0.0`，经过 ModemManager 的异步 SETLINK 接口启用并调整 MTU，核对内核状态，再禁用并删除接口。随后对已删除的接口索引提交一次请求，确认返回错误，下一轮用新的索引。

首轮测试假定 GLib 收到正的 ENODEV。查看 1.25.95 源码后确认它直接传递内核的负错误码。修订测试以核对该版本实际返回的通用 I/O 错误和事务消息，排除发送失败或超时。修复包未改动。[两次引导](../build/phb110-cellular-reconnect-20261214/qemu-links.log)各完成 32 轮，共 128 次成功的启停请求和 64 次符合预期的已删除接口错误。每次测试前后服务 PID 一致，自动重启计数为零，回退通过。这项测试不经过真实的高通基带。

真机安装前，另用模拟命令[验证了现场脚本](../build/phb110-cellular-reconnect-20261214/simulated-runner.log)的正常三轮、连接失败回退、通话中拒绝更新、原文件摘要不匹配拒绝更新四种情况。

## 重建与加入镜像

使用 Ubuntu 24.04 x86-64 Linux 构建环境，准备 resolute 的 ModemManager 1.25.95-1ubuntu1 源包三件套和同版 ARM64 deb。需要 Meson、Ninja、GNU AArch64 工具链、dpkg-dev、patchelf、gettext、pkg-config、ARM64 开发库及其 Meson 交叉编译文件。用已验签的 resolute ARM64 包展开 sysroot，包含 libc6-dev、libglib2.0-dev、libqmi-glib-dev、libmbim-glib-dev、libqrtr-glib-dev、libudev-dev、libsystemd-dev、libpolkit-gobject-1-dev 及其依赖，保留合并的 /usr 布局。下方命令生成本次使用的 Meson 配置，无需任何短信试验代码。以下变量分别指向已验签的源包目录、原版 deb、交叉编译配置、ARM64 sysroot、已有 Phosh 构建的 work 目录和新的 Linux 输出目录。

```bash
bash scripts/mm-arm64-cross.sh "$sysroot" > "$cross"
bash scripts/build-salami-modemmanager-reconnect.sh "$src" "$stock" "$cross" "$out"
bash scripts/probes/test-mm-reconnect.sh "$out" "$stock" "$sysroot" "$work/rootfs"
sudo bash scripts/probes/qemu-mm-reconnect.sh "$work" "$out" "$stock" "$out/qemu"
```

新建 Phosh 镜像时，可在正常构建命令的环境中指定 `SALAMI_MM_RECONNECT_DIR="$out"`。目录需包含修复版 deb 和 SHA256SUMS。构建会核对原版及更新包，在交付目录记录 `modemmanager-reconnect.sha256`。未指定时继续使用发行版包。若 Ubuntu 已更新，先核实新版是否包含上游修复，避免把新版降级。

## 复验与回退步骤

获得本次内置部署授权后，核对设备、槽位、底包、解锁状态、当前安装版本及进程摘要。保留 USB 调试连接和原版 deb，确认没有通话、短信任务、其他试验或包管理操作。安装会短暂断开蜂窝数据。

1. 在手机的包目录执行 `sha256sum -c SHA256SUMS` 核对两个包，再用 `sudo dpkg -i ./modemmanager_1.25.95-1ubuntu1+salami1_arm64.deb` 升级。检查服务的 MainPID 和对应 `/proc/<PID>/exe` 摘要，记录 NRestarts 和启动时间。
2. 确认恢复原 GSM 连接。用 [verify-cellular.py](../scripts/verify-cellular.py) 验证绑定蜂窝接口的 HTTPS。连续执行至少三轮原数据连接断开和重连，逐轮确认重新建立数据承载、HTTPS 成功、收发计数增加、服务 PID 和 NRestarts 不变，检查新日志无 SIGSEGV。留意后续自然掉网的恢复情况。
3. 若新版本不能稳定启动或原数据连接无法恢复，在同一目录用 `sudo dpkg -i ./modemmanager_1.25.95-1ubuntu1_arm64.deb` 回退，复核原版进程摘要和数据连接。回退会重新带回原版重连故障。
