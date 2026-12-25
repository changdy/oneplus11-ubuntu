# PHB110 自动亮度与旋转

**split1 和 k2 的内置升级使用[统一构建与升级入口](phb110-mobile.md)。** 下文的单独安装步骤只记录早期 k2 方案。两种安装方式不能混用。

**2026-12-17：转动方向与物理方向相差 180°，已修正并在真机确认自动旋转跟随屏幕方向。**

12 月 15 日的 QEMU 模型直接把 Phosh 期望的读数写入 libssc 模拟器，未覆盖 SSC
加速度计 X/Y 相对屏幕旋转 180° 的安装方向。机主在实机启用后反馈旋转方向正好相反。
[udev 规则](../config/81-salami-ssc-accelerometer.rules)增加
`ACCEL_MOUNT_MATRIX="-1, 0, 0; 0, -1, 0; 0, 0, 1"`，只翻转 X/Y 并保留 Z 的平放方向。
为快速验收，直接在手机上更新同一规则并重新加载 udev、重启 `iio-sensor-proxy`；未重启手机。
机主现场确认自动旋转方向已与屏幕一致。代理包版本升至 `3.9-1+salami3`，下次完整构建
需重新打包；[桌面回归](../scripts/probes/ssc-display/verify.py)
改为向模拟器写入翻转后的 SSC 原始 X/Y，继续核对四向变换和平放 `face-up`；
[启动检查](../scripts/probes/ssc-display/check.sh)同时核对安装矩阵属性（QEMU 回归尚未重跑）。
方向锁、触控坐标、重启后的自动恢复和自动亮度回归仍待复验。

**2026-12-16，已在内置 split1 部署。** 普通重启后 SSC 初始化成功，代理报告照度和方向，自动亮度开启、旋转锁关闭。[实测与待验项](validation.md#12-月-16-日-phb110-外设统一升级)

**2026-12-15，ARM64 QEMU 桌面通过。** 当时目标为国行一加 11
PHB110（22811）、ColorOS 15 `PHB110_15.0.0.831(CN01)`、Ubuntu 26.04.1
`phb110-ubuntu-userdata-20261205T050700Z` 和 [完整整合版](full-2026-12-15.md)
`full-phb110-20261215-01`。沿用 7.3.5 内核和 Ubuntu Phosh 0.54.0。
[上次实测](ambient-light.md#开机时序复验)确认了传感器数据，三次早期初始化中有一次失败。

## 开机和桌面行为

- [开机服务](../config/salami-ssc-display.service)沿用上次成功的 CPU 亲和性与优先级。
  每次开机只执行一轮，独立于原有的 `armed` 一次性试验。校验内核、设备树、模块、
  固件和启动分区首尾。超过 26 秒停止等待设备，达到 28 秒禁止新建 FastRPC 连接。
  已有节点 5 的 SSC 服务 400 时直接交给代理发现设备，避免重复附着。
- 需要初始化时，[隔离进程](../scripts/peripherals/run-salami-ssc-once.sh)只允许修改
  RAM 内的注册表副本。[直接通道](../scripts/peripherals/salami-ssc-direct.c)等待 6 秒后
  用 15 秒收集传感器标识。要求前置光感和加速度计均已发布且标识不同，不启动六路采样。
  退出后再确认节点 5 的服务 400，设置本次启动的就绪文件并异步请求代理启动。
  [代理启动条件](../config/90-salami-ssc-display.conf)拦住 FastRPC 设备刚出现时的过早请求。
  就绪文件只说明可以尝试启动代理，桌面验收还需检查实际读数。
- 服务无自动重试，60 秒超时。结束后 systemd 清理临时目录，保留本机私有快照。
  失败时不重启 ADSP、不切换系统，手动亮度和方向控制仍由 Phosh 处理。
- Ubuntu 的现有 3.8 包缺少 SSC 后端。这里使用 Debian 3.9-1 源码和
  [首次申请修复](../patches/salami-ssc-proxy-startup.patch)，配套 libssc2 0.4.4-2.1。
  [udev 规则](../config/81-salami-ssc-accelerometer.rules)补充加速度计。
  [Phosh 默认值](../config/91-salami-display.gschema.override)开启自动亮度、解除方向锁定，
  已有 dconf 选择和亮度偏移优先。保留原有亮度曲线和传感器安装矩阵。
  [白屏时的漏光](ambient-light.md#12-月-15-日白屏对照)未用于固定补偿。

## 构建和离线复验

从 Git 根目录运行，输出目录须为 Linux 文件系统上的新路径。HexagonRPC 版本见
[光感工具构建](ambient-light.md#复验流程)。`deps` 放入两个构建脚本和 QEMU 脚本中
SHA-256 清单所列的 Debian 源码压缩包及 ARM64 deb。主机需有
`aarch64-linux-gnu-gcc`、`glib-compile-resources` 和 QEMU。
`glib_dev` 是解包的 ARM64 GLib 开发根，本次使用 2.88.0。
`work` 是配套 Phosh 构建的 `work/`，含 `rootfs`、`kernel-build` 及其源码链接。

```sh
bash scripts/peripherals/build-salami-ssc.sh "$hexagonrpc" "$deps" "$work/rootfs" "$new_tools"
bash scripts/peripherals/build-salami-ssc-proxy.sh "$deps" "$glib_dev" "$work/rootfs" "$new_proxy"
sudo bash scripts/probes/qemu-salami-ssc-display.sh "$work" "$new_proxy/packages" "$deps" "$new_test"
```

| 检查 | 本机结果 |
| --- | --- |
| [工具与启动回归](../build/phb110-auto-display-20261215/boot2.log) | 20 项采样、19 项启动检查通过。包括一次性标记、重复启动、超时、其他客户端占用、发现不完整、节点错误、已有服务和私有快照。另测 ARM64 C 解析、标识冲突和文件隔离。 |
| [软件包构建](../build/phb110-auto-display-20261215/proxy1.log) | `iio-sensor-proxy_3.9-1+salami2_arm64.deb`，SHA-256 为 `3e699c899f6008e3314300fb1949f2a3e640720c27f942169970d6b22f8d8b75`。 |
| [桌面回归](../build/phb110-auto-display-20261215/qemu2.log) | `phosh-root-checks-20261215T020322Z` 的 USB 根副本。模拟 FastRPC 先出现时代理未启动。模拟 SSC 上线并放行后，普通用户的 Phosh 会话直接读到两个默认值。Phoc 输出变换为 0 → 1 → 2 → 3 → 0，左横屏后平放保持 1。照度 8 → 240 → 8 lux，模拟背光 26 → 55 → 27（上限 100）。锁定方向并关闭自动亮度后，两项保持不变，重新开启后变换为 1、背光 54。 |
| [安装与移除](../build/phb110-auto-display-20261215/root2.log) | 在独立 Ubuntu ARM64 根副本安装两个 deb，核对依赖、链接和 Phosh 默认值。移除后自动亮度默认值恢复为关闭，dpkg 审计通过。 |
| [外置根回归](../scripts/verify-phosh.sh) | [初次检查](../build/phb110-auto-display-20261215/root1.log)用 12 月 10 日的旧启动镜像，误接受目录形式的 `/sbin/init`。[复验](../build/phb110-auto-display-20261215/root2.log)使用 12 月 15 日配套的 `phosh-root-checks-20261215T020322Z`，预装两包的新根为 `auto-display-phosh-qemu-20261215T153628Z`。拒绝同名非 USB 盘、缺标记和 init 为目录的测试盘，有效 USB 根到达登录提示，非 USB 盘摘要不变。 |

桌面测试用 libssc 模拟器、虚拟背光、真实 systemd、logind、Phosh 和 Phoc。
就绪文件由测试程序在模拟器发布后创建。启动脚本另用模拟板级文件和命令测试。
QEMU 未验证 PHB110 的 ADSP 时间窗口、实际轴向、亮度舒适度和待机功耗。

## 授权后的内置集成和回退

仅适用于上述整合版。遵循 [实机要求](../AGENTS.md)，重新核对设备、底包、解锁状态、
A 槽、内置构建、摘要和救援路径。内置部署和普通重启需要本轮明确授权。
先记录原有软件包、配置和用户设置。已有同名单元、覆盖文件或私有目录时先查明来源。
不要与一次性试验共用。构建、测试和提交代码都不会更改手机。

1. 在手机上新建 root 独占的 `/run/salami-als.XXXXXXXX` 临时目录（用 `mktemp -d`）。
   传入 `ssc-tools.tar.gz` 和 `packages/`，对照构建端的 SHA-256 核验归档及包清单。
   在该目录解包后以 root 执行下列命令。预检完整读取 `boot_a`，只读取得同机原厂资料。
   `/var/lib/salami-ssc-display` 中的快照含私有校准数据，禁止上传或跨机使用。

   ```sh
   set -eu
   (cd packages && sha256sum --strict -c SHA256SUMS)
   sha256sum --strict --quiet -c SHA256SUMS
   python3 -IB bin/run-salami-ssc-once.py --prepare-display
   install -Dm644 bin/90-salami-ssc-display.conf /etc/systemd/system/iio-sensor-proxy.service.d/90-salami-ssc-display.conf
   install -m644 bin/salami-ssc-display.service /etc/systemd/system/
   systemctl daemon-reload
   apt-get install --no-install-recommends ./packages/libssc2_0.4.4-2.1_arm64.deb ./packages/iio-sensor-proxy_3.9-1+salami2_arm64.deb
   systemctl enable salami-ssc-display.service
   ```

2. 复核临时挂载和映射已释放，清理本次 RAM 目录。不要在已开机的系统手动启动早期服务。
   普通重启后检查 `journalctl -b -u salami-ssc-display -u iio-sensor-proxy`。
   早期服务正常结束后可以是 inactive。确认 `qrtr-lookup 400` 节点 5、
   `monitor-sensor` 的 lux 和方向事件，并在普通用户的 Phosh 会话检查下列选择。
   已有手动设置时按机主选择调整，避免重置整个 dconf。

   ```sh
   gsettings get org.gnome.settings-daemon.plugins.power ambient-enabled
   gsettings get org.gnome.settings-daemon.peripherals.touchscreen orientation-lock
   ```

3. 首次开机、唤醒和重启恢复前分别请机主确认在场。检查同一画面下环境变亮和变暗时的
   前置 lux、面板背光、手动覆盖、四向转动、方向锁、触控坐标及平放稳定性。
   未目视确认的项目单列。至少再核对一次普通重启后的自动恢复。
4. 回退时禁用并停止 `salami-ssc-display.service`，停止代理。只移除本轮新增的单元、
   代理覆盖文件、`/run/salami-ssc-display.ready` 和上述专用快照目录，执行
   `systemctl daemon-reload`。恢复原包版本或移除本轮新增且无其他依赖的软件包，
   核对设置恢复。无需刷写分区或手动重载 ADSP。
