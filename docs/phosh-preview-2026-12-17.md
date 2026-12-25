# PHB110 Phosh 窗口预览 · 2026 年 12 月 17 日

机身为一加 11（`salami`，PHB110，项目号 22811），内置 Ubuntu 26.04.1 ARM64，根为 `/dev/sda14` ext4，运行内核 `7.3.5-salami-phosh-adsp-rpmh-trial`。底包、解锁状态和槽位沿用此前 ColorOS 15 `PHB110_15.0.0.831(CN01)`、已解锁 A 槽记录；本轮只在内置 Linux 中操作，未重新进入 Bootloader 读取这些字段。

## 现象与根因

原机安装发行版 `phosh`、`phosh-common`、`phoc` 均为 `0.54.0-1`。打开应用后返回抽屉，应用卡片先转圈。15:34:47 至 15:34:48 返回「设置」抽屉时，Phoc 连续记录 `gbm_bo_create failed` 和 `Failed to allocate buffer`，Phosh 记录三次 `screencopy failed`。约 30 秒后的 15:35:18，Phosh 再记录 `App org.gnome.Settings.desktop didn't present a toplevel, hiding splash`。16:10 的其他应用也有同类错误。[复现日志](../build/phosh-preview-20261217/logs/pre-fix-journal.txt)

本机显示节点和 GPU 渲染节点分离，Phoc 0.54 却使用显示节点的分配器创建离屏缩略图，导致 GBM 分配失败。Phosh 0.54 的启动跟踪在存在 `app_id` 时提前返回，已显示的窗口没有从启动列表移除；30 秒超时又误触发「没有呈现窗口」，隐藏卡片。

## 构建与安装

从手机本机 Ubuntu 源的 `phosh`、`phoc` 0.54.0-1 源码构建，只加入仓库里的两份补丁：[Phosh 补丁](../patches/phosh-keep-window-preview.patch)和 [Phoc 补丁](../patches/phoc-thumbnail-render-node.patch)。设置 `DEB_BUILD_OPTIONS=nocheck nodoc` 和 `DEB_BUILD_PROFILES=nodoc`，版本改为 `0.54.0-1+salami.preview1`。在手机 ARM64 环境本地编译，未交叉编译或重新构建内核。构建入口见[构建脚本](../build/phosh-preview-20261217/build_phosh_preview.sh)，完整输出见[构建日志](../build/phosh-preview-20261217/logs/build.log)。

2026-12-17 16:20 安装 `phosh`、`phosh-common`、`phoc` 三个候选包。软件包校验和如下：

| 包 | SHA-256 |
| --- | --- |
| `phosh_0.54.0-1+salami.preview1_arm64.deb` | `6b50d0c7c34eda380ef74de84b949ffcd8485a094d2d4f30ef43edc835dda761` |
| `phosh-common_0.54.0-1+salami.preview1_all.deb` | `cd05dc8c7b7f2b7967db3104b5f74a439a6d3793980720e23147a5a06b8c4260` |
| `phoc_0.54.0-1+salami.preview1_arm64.deb` | `66fbff17e12571bcd4be9281022b26d43edb8771ddf5ffd5cda1417dadeee48c` |

完整产物和校验清单在[包目录](../build/phosh-preview-20261217/packages/)。安装后的 `phosh`、`phosh-common`、`phoc` 均为 `0.54.0-1+salami.preview1`。

## 真机验证

机主强制重启后，手机于 16:31:21 启动，启动标识 `ca748654-cd5f-4db5-a214-7d5bf54dfa5d`。登录 Phosh 后，运行的 `/usr/bin/phoc` 和 `/usr/libexec/phosh` 摘要分别与已安装候选二进制一致；Phoc 进程为 `phoc -v -S -C /usr/share/phosh/phoc.ini`。当前启动的完整 journal 未检出 `screencopy`、`gbm_bo_create failed`、`Failed to allocate buffer` 或 `didn't present a toplevel`，运行中的 Phoc 二进制包含 `Using renderer DRM node for offscreen thumbnails` 和 `Failed to allocate %dx%d thumbnail buffer`。[复核记录](../build/phosh-preview-20261217/logs/post-fix-state.txt)

机主在实屏上打开「设置」和 Firefox 后返回抽屉：窗口卡片显示缩略图，等待超过 30 秒后仍在，不再持续转圈。本轮未保存抽屉截图。DPU 显示和渲染节点在本轮开机后编号互换了（GPU 为 `card1`/`renderD128`，显示控制器为 `card0`），Phoc 按设备标识判断节点分离，不受影响。

## 重启卡住与构建副作用

安装候选包后第一次执行 `systemctl reboot --no-block`，16:23:09 记录了该命令，16:23:10 开始关闭用户会话，但日志到此中断，没有产生新的启动标识。机主确认屏幕黑屏后强制重启，16:31:21 才进入新启动。该现象属于项目此前已记录的关机/重启卡住类问题，根因本轮未定位；不能据此把卡住归因于缩略图补丁，也不能排除同日大量软件包升级的影响。[前次启动尾部](../build/phosh-preview-20261217/logs/previous-boot-shutdown.txt)

为在手机上构建，`apt-get build-dep phosh phoc` 新增了 339 个软件包，并随软件源升级了 29 个既有软件包（包括 `dbus`、`libc6`、`dpkg`、`pango`、`libicu78` 等系统包更新）；没有卸载既有包。完整清单见[升级清单](../build/phosh-preview-20261217/upgraded-packages.tsv)和[新增清单](../build/phosh-preview-20261217/added-packages.txt)。临时 `deb-src` 源已移除，代理隧道已停止；编译依赖和 `/home/salami/phosh-fix` 下的源码、构建目录保留在手机中。

## 后续打包接入

标准 Phosh 构建已接入这两份补丁。[build-rootfs.sh](../scripts/build-rootfs.sh) 在 bootstrap 根副本中调用[build-phosh-preview-packages.sh](../scripts/build-phosh-preview-packages.sh)：只从 `resolute` 软件源取 `phosh`/`phoc` 0.54.0-1 源码，校验六个源码文件的 SHA-256，应用两份补丁并设置为 `0.54.0-1+salami.preview1`，使用 `DEB_BUILD_OPTIONS=nocheck nodoc` 和 `DEB_BUILD_PROFILES=nodoc`。编译副本只在构建期间存在，随后删除；交付镜像由[stage-phosh-preview.sh](../scripts/stage-phosh-preview.sh) 校验并安装三个 deb，要求原装的 `phosh`、`phosh-common`、`phoc` 均为 0.54.0-1，版本不符不会静默退回发行版包。[build-rootfs.sh](../scripts/build-rootfs.sh) 最后再次核对候选版本和 Phoc 中的补丁标记。构建时也可设置 `SALAMI_PHOSH_PREVIEW_DIR` 指向已校验的候选包目录，跳过源码编译。

把本机内置系统（含本轮已安装的编译依赖）复制为临时 ARM64 chroot 后，实际运行了新的源码构建脚本和安装脚本。构建产出三个候选包；安装脚本完成 SHA-256、包版本、架构和 Phoc 补丁标记检查，并成功安装。[chroot 构建日志](../build/phosh-preview-20261217/packaging-test/chroot-build.log) · [构建校验和](../build/phosh-preview-20261217/packaging-test/SHA256SUMS) · [安装清单](../build/phosh-preview-20261217/packaging-test/stage.sha256)。当前建档 Windows 环境没有 WSL，完整 `scripts/build.sh phosh`（含从 bootstrap 根安装编译依赖和最终镜像产物）本轮没有重跑；下次在 Linux 构建机出镜像时需确认该入口。

## 回退

原版 `phosh`、`phosh-common`、`phoc` 三个 `0.54.0-1` 包保存在手机 `/home/salami/phosh-fix/backup/`，本机另存于[备份目录](../build/phosh-preview-20261217/backup/)。模拟降级确认只会降级这三个包：

```bash
cd /home/salami/phosh-fix/backup
sudo apt-get install --no-install-recommends --allow-downgrades \
  ./phosh_0.54.0-1_arm64.deb ./phosh-common_0.54.0-1_all.deb ./phoc_0.54.0-1_arm64.deb
```

回退只还原本轮安装的三个包，不撤销上述 29 个既有软件包的升级。
