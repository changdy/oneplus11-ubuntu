# 验证记录

测试日期为 2026-12-03，设备为国行一加 11 PHB110，项目号 22811，原厂系统为 `PHB110_15.0.0.831(CN01)`。真机测试使用已解锁的 Bootloader 和 A 槽，两次均执行 `fastboot boot`。

| 测试 | 结果 |
| --- | --- |
| 自编 RAM 探针 `probe-f0dde104-20261202T123559Z` | 手机运行 Linux `7.3.5-salami-probe`，通过 USB NCM 返回设备树和内核日志。探针自动重启，09:57 确认 ColorOS 完成开机。 |
| 上游 `v0.68-7.3.5` 原版维护镜像 | 11:28 读到构建编号 `salami-wireless-040` 和内核 `7.3.5-salami068`，USB 维护端口可达。六个 UFS 逻辑盘报告只读。11:31 超时回 Fastboot，执行普通重启后确认 ColorOS 完成开机。 |
| `phosh-f0dde104-20261203T021609Z` 桌面构建 | Ubuntu 26.04.1 LTS ARM64，Phosh 和 Phoc 0.54.0，Phrog 0.50.0。用 QEMU 通过虚拟 USB 盘切换根文件系统并启动至 Ubuntu 串口登录。最小测试盘改接为非 USB 块设备后，初始化脚本跳过同名分区并重启。 |

两次真机测试都保留了 Android 的启动槽和分区布局。真机 USB-C 主机供电、外置盘启动、Phosh 图形会话、内屏、触控和音频仍待测试。

## 镜像校验

| 文件 | SHA-256 |
| --- | --- |
| 自编 `boot-ramprobe.img` | `82f9dda7691b3463fe1fffdcbaf635e379895a6aa9c0ef87babf914599541710` |
| 上游 `v0.68-7.3.5/boot.img` | `83384e6eb80c5f3c2768271167b9c0c881c5910ed9e4682f5dd70fc08cc473d6` |
| 自编 `boot-phosh-usb.img` | `d88816171e31f95a07aa672a2ef8b4ce8f8b409e01e7dadcf5852aff0f21899f` |
| 自编 Phosh `rootfs.tar.xz` | `c8760fc0ba3937c82019e4199605eab1dc61327f8e519e6be2caab67394660f4` |

构建镜像和完整日志由本地构建目录保存。可用 `scripts/verify-phosh.sh` 复现 ARM64 用户空间与虚拟 USB 根文件系统启动验证。它接收 `scripts/build.sh phosh` 的输出目录和一个已存在的日志目录。需要以 root 运行，并安装 `qemu-system-arm`、`fdisk` 和 `e2fsprogs`。在 x86-64 上运行时，还需启用构建所需的 ARM64 用户态模拟。
