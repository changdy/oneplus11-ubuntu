# 一加 11 Ubuntu 项目档案

2026-12-15 · PHB110 / 22811 · ColorOS 15 831 底包 · A 槽 Ubuntu 26.04.1 ARM64

**稳定标签 [`phb110-stable-2026.12.15`](stable-2026-12-15.md)** 对应内置 A 槽 `link6` 和配套服务，保留 12 月 13 日回退组。下次现场确认实屏和通话听感。[当前进度](status.md) · [USB 与通话整合记录](usb-voice-2026-12-15.md) · [实机操作约定](../AGENTS.md)

## 先选对版本

| 用途 | 识别依据 | 已确认的范围 |
| --- | --- | --- |
| [12 月 15 日现机内置版](usb-voice-2026-12-15.md) | `boot_a` 前缀 `4da2647ec4c8`，运行 notes 前缀 `6f022bc0f701` | 内置和追加 DTB 配套，默认 NCM 传输通过。安装 [IMS 修复](phb110-ims-boot-2026-12-15.md)后三次普通重启均自动注册。`96fd52993787` 仅为失败对照。 |
| [F1.1 + NCM 候选](phb110-usb-2026-12-14.md#晚间高速传输重置与内核修复) | `--f11-ncm`，`boot.img` 前缀 `79e0ebc7ff7c`，搭配本版拨杆包和显示脚本 | 含 USB 原厂信号参数、重连和 NCM 发送重试。两次构建一致，QEMU 通过，待实机临时启动。 |
| [12 月 13 日内置版](boot-a-2026-12-13.md) | `boot_a` SHA-256 前缀 `cf08fba56d73`，配套 Iris v3 | 16 次临时启动、写入后两次普通重启通过。12 月 14 日光感试验回程前再次确认分区摘要。保留作恢复与对照。 |
| [主线 F1.1 + USB](phb110-f1-1-2026-12-14.md#主线组合与重建) | `boot.img` 前缀 `f4f42a3ec18c`，ModemManager `+salami1`，配套拨杆包、显示脚本、IMS 和限充配置 | 主线组合见 `39033c7`。离线重建与 QEMU 通过，合并镜像尚未上机。USB 参数的 3 次重连、56 轮双向传输来自原内置版的临时试验。 |
| [12 月 11 日整机备份](reflash-2026-12-11.md) | #4 启动镜像前缀 `258aa4ad2c94`，配套加密根归档 | 11:26 采集，缺少 13 日使用的完整 Iris v3 配置。与 08:05 的离线重建包分开保存。 |

短摘要只用于查找。使用前按各目录的完整清单验证。同一个 `uname -r` 可对应不同镜像，还要核对内核 notes、相关模块和根盘软件包。单换启动镜像不会更新根盘上的 ModemManager。

## 最近几轮验证

| 主题 | 结果及证据 |
| --- | --- |
| 启动与假死 | [回归记录](freeze-regression-2026-12-12.md)、[功能复核](freeze-feature-audit-2026-12-12.md)、[合并试验](freeze-recovery-2026-12-13.md)记录从复现到受控启动的过程。[启动复核](phb110-boot-review-2026-12-13.md)、[互连交接](phb110-mm-research-2026-12-13.md)和[原厂 831 对照](phb110-stock831-crosscheck-2026-12-13.md)解释了为什么仍需验证 MM0 完全撤回后的唤醒。 |
| 连接与供电 | [USB 参数](phb110-usb-2026-12-14.md)临时实机对照有效。[拨杆与振动](hall-slider.md)在旧内置版通过。[限充](charge-limit.md)已启用，75% 恢复、80% 停充尚待真机跨阈值验证。 |
| 蜂窝与语音 | [LTE 重连](phb110-cellular-reconnect-2026-12-14.md)与[普通重启自动注册](phb110-volte-boot-2026-12-14.md)分别通过。[早期通话音频](voice-2026-12-11.md)未完成双向验收。[14 日复测](voice-2026-12-14.md)短号能接通，普通号码四次记录到 149，含一次重启后复测。独立核查被叫记录和运营商侧状态。 |
| 短信与外网 | [11 日合并候选](sms-2026-12-11.md)未部署。[14 日实发](sms-2026-12-14.md)在 `+salami2`、`+salami3` 和光感临时启动期间均返回 QMI 54 / RP 127 / TP 0，收件需独立验证。HTTP 跳到电信门户，普通外网 HTTPS 检查超时。 |
| 定位与光感 | [定位试验版](gnss.md) `+salami3` 在内置系统上完成按需搜星，[原位最多跟踪三颗卫星](phb110-gnss-tracking-2026-12-14.md)，未取得坐标。[射频排线检测与 L8B 差异](phb110-gnss-board-2026-12-14.md)仍属线索。[光感](ambient-light.md)暂无有效照度。 |
| 服务器与加速 | [Docker 网桥](server.md)在独立内核验证。[HTP](htp.md)通过独立模型数值对照，常驻服务仍需验收。[KVM](kvm-el2-2026-12-11.md)受当前 EL1 启动环境限制。 |

### Firefox 与 WebGL

12 月 14 日在独立 Phoc 虚拟显示中用 ARM64 Firefox 161.0.1 打开电信页面。[崩溃日志](../build/phb110-portal-20261214/ff-delay.log)有 dmabuf 提示和转储记录（`ff status 4`）。临时同时关闭硬件加速与 WebGL 后[取得截图](voice-2026-12-14.md#电信联网跳转的实机截图)。日常 Firefox 配置未改动。

**2026-12-25 已确认根因并修复**：原版 Mesa `26.2.4` 在 `aarch64` 漏调 `getHostCPUFeatures()`，回退 `llvmpipe` 时在无 SVE 的 Cortex-X3 上发射 `ptrue p0.s`（`0x2598e3e0`）触发 `SIGILL`（同时解释此前独立绘制程序的 SVE 异常）。部署回移上游 Mesa 26.2.5 修复的 [`26.2.4-1ubuntu1~26.04.1+salami1`](validation.md#12-月-25-日-firefox-webgl-与-mesa-llvmpipe-sve-非法指令崩溃修复mesa-salami1) 后，Firefox 在 `headless-pixman`（软件）与 `headless-gles2-drm`（Adreno FD740 硬件）下的 WebGL 1/2 与 30 帧 3D 测试全部通过；实屏目视待机主按需复核。

## 仓库和本机资料

本机 Windows 根目录为 `C:\project\oneplus11-ubuntu`，在 WSL 中为 `/mnt/c/project/oneplus11-ubuntu`。下列路径都从 Git 根目录算起。构建用的 Linux 文件系统仍在 `SalamiBuild-Ubuntu` 的 `/opt/salami-build`。

| 目录 | 保存内容 |
| --- | --- |
| `drivers/`、`tools/`、`scripts/`、`config/`、`patches/`、`docs/` | 外置驱动、独立用户态工具、构建脚本、配置、补丁清册和验证记录。入口见 [README](../README.md) 和 [补丁索引](../patches/README.md)。 |
| [backups/](../backups/README.md) | 原厂加密分卷和校验清单、Ubuntu 备份清单。明文、恢复密钥和个人根归档不进 Git。 |
| `references/` | 七个固定提交的[参考工程](../README.md#参考工程和取舍)，以及[一加 Android 15 来源清单](../references/oneplus11-android15/README.md)。公开源码为 860，真机底包为 831。三个大源码副本仅本机保存。 |
| `build/phb110-f11-usb-main-20261214/` | [主线配套包清单](../build/phb110-f11-usb-main-20261214/SHA256SUMS)，共 8 项。 |
| `build/phb110-usb-voice-field2-20261215/` | [内置版打包清单](../build/phb110-usb-voice-field2-20261215/field-final/SHA256SUMS)，[实机回读和验证记录](../build/phb110-usb-voice-field2-20261215/README.md)。 |
| `build/phb110-ubuntu-boot-a-20261213/` | [内置启动组清单](../build/phb110-ubuntu-boot-a-20261213/SHA256SUMS)，`repaired/` 和 `previous/` 分别保存修复版与旧版。 |
| `build/phb110-recovery-20261211/`、`build/phb110-pretrial-20261212-2330/`、`build/phb110-reconstructed-0805-20261211/` | [11 日恢复包](../build/phb110-recovery-20261211/SHA256SUMS)、[12 日试机前备份](../build/phb110-pretrial-20261212-2330/SHA256SUMS)、[08:05 重建包](../build/phb110-reconstructed-0805-20261211/README.md)。 |
| `build/host/wsl-distro/`、`build/migration-20261208/` | 前者是已注册的活动构建盘，后者是旧迁移包的 WSL tar、原始说明和校验清单。迁移清单按原 ZIP 布局记录，含当时的 Git 元数据，只用于原包。 |
| `build/local/`、`.tools/`、`.tmp/` | 本机接入说明、临时工具与工作缓存。构建、日志和私有数据均留在 Git 跟踪范围之外。 |

[历史验证记录](validation.md)中有 23 个早期文件在本机和原迁移清单中均未找到，已保留为“原档路径”。历史日志可能保留采集时的绝对路径。复跑时在新副本中把旧的重复目录前缀换成当前仓库根目录，保留原始记录与摘要。克隆 Git 无法重建全部本机资料。**不要对本仓库执行清除忽略文件的操作**，其中包含 WSL 磁盘和本机备份。

在仓库根目录的 WSL 终端核查关键产物，下列命令只读文件。

```bash
for d in phb110-f11-usb-main-20261214 phb110-ubuntu-boot-a-20261213 \
         phb110-recovery-20261211 phb110-pretrial-20261212-2330 \
         phb110-reconstructed-0805-20261211
do
    (cd "build/$d" && sha256sum --strict -c SHA256SUMS) || break
done
```

## 试验分支与恢复工作树

[源码归档](source-archive.md)记录 377 个原始路径与 364 个 Git 文件的对应关系，含原件校验、复核结果和取回方法。

- `archive/phb110-lab-20261214` 保存定位、短信、通话路由、Iris 服务和试机打包等未验收改动。专题记录中的试验命令按此分支的源码编写。`experiments/` 保存从本机产物中筛出的研究源码和回归工具，依赖的固件、模型、编译目录和实机日志需另备。
- `archive/phb110-mm-g-p-20261214` 保留 [G 至 P 的显示试验](phb110-f1-1-2026-12-14.md#复查后续实验)，最后提交 `0aa567b`。
- `recovery/phb110-boot-20261210` 保留较早的独立恢复工作树，最后提交 `a138495`。

查看试验实现无需切换主线。下列命令取回两个已发布分支，恢复工作树保留在建档机。

```bash
git fetch origin
git branch -avv
git diff --stat main...origin/archive/phb110-lab-20261214
git show origin/archive/phb110-lab-20261214:scripts/salami-gnss.py
git show origin/archive/phb110-lab-20261214:experiments/README.md
```
