# PHB110 源码归档

2026-12-14 · [项目档案](archive.md) · [逐文件清单](source-archive.tsv) · [实验源码与使用限制](https://github.com/changdy/oneplus11-ubuntu/tree/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments)

从本机 `build/` 核对了 **377 个原始路径，对应 364 个 Git 文件**。归档前，README、操作约定和专题文档直接引用的 71 份 Python、Shell、PowerShell 脚本及补丁都已定位。主线保留 6 份，另外 65 份链接到实验快照。

| 快照 | 原始路径 | Git 文件 | 用途 |
| --- | ---: | ---: | --- |
| [主线 3468229](https://github.com/changdy/oneplus11-ubuntu/tree/34682294f8b7b65888b2657a984e96233d53dc4c) | 50 | 37 | 已有补丁和工具、两次 F 启动复核、开机系统文件清单、USB 双向校验和传感器测试。两个 USB 脚本合并为一个入口，部分原件为同一源码的多份副本。 |
| [实验分支 ef9a4d4](https://github.com/changdy/oneplus11-ubuntu/tree/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44) | 327 | 327 | `experiments/` 沿用原目录结构。此前留存 44 份，本轮新增 283 份。分支另含 `scripts/`、`patches/`、`config/` 下未验收的改动，这些差异未计入本表。 |

## 查找和取回

清单按原路径排序。用脚本名搜索 `original`，结合日期定位当轮记录。`sha256` 对应原件字节，`commit`、`path` 和 `blob` 标识归档版本。分支继续演进时仍可从指定提交读取。

| 标记 | 含义 |
| --- | --- |
| `docs`、`usb`、`support`、`match` | 分别为 71 份文档引用、2 份 USB 传输原件、262 份配套源码及配置、42 份额外匹配到主线的文件。 |
| `same`、`eol`、`adapted` | 320 份字节一致，7 份只转换了换行符，50 份有其他差异，包括去除行尾空白、修订路径、脱敏和功能改写。 |

在完整克隆的仓库根目录执行以下命令。校验器只读 Git 和清单，不启动归档脚本。若只取回主线，可用 `--main-only` 检查其中的 50 条记录。

```bash
git fetch origin main archive/phb110-lab-20261214
python3 -B scripts/verify-source-archive.py
git show ef9a4d4:experiments/README.md
git show ef9a4d4:experiments/phb110-gnss-fix-20261214/board-1344/audit.py
```

建档机保留原件，可再运行 `python3 -B scripts/verify-source-archive.py --check-originals`。此检查还会逐个计算原件 SHA-256，并对未改写的文件比对 Git 内容。改写过的脚本不能直接替换旧证据包里参与校验的原件。

## 本轮复核

| 入口 | 已核实的范围 |
| --- | --- |
| [两次 F 启动对比](../scripts/probes/compare-phb110-f-boots.py) | 使用旧日志确认两次临时启动和两次回程，16 个保护区域读回一致。实验分支的双批次重启复核另生成 15 行结果，汇总文件与原表逐字节相同。其中 13 次检查无异常，另 2 次保留复查标记。 |
| [开机清单](../scripts/probes/phb110-boot-inventory.py)、[USB 双向传输](../scripts/probes/check-phb110-usb-transfer.py) | 用模拟 tar 和本地回传测试清单范围、上传与下载摘要、回传损坏和连接状态变化。USB 工具需要预先确认的主机密钥、开机标识和本机 USB 地址。本次没有连接手机。 |
| [传感器故障测试](../scripts/probes/test-salami-ssc-evidence.py) | 离线核对闪光灯故障、采样和退出时关灯等分支。 |
| [显示策略](../scripts/probes/test-phb110-mdss-idle.py) | 配合 13 日的日志通过 6 项测试。14 日的合并版测试拒绝了这组不同内核的系列日志，单独复跑其余 5 项通过。 |
| [实验工具](https://github.com/changdy/oneplus11-ubuntu/blob/ef9a4d4a93cbe0c1d95af9b8fb4f908c3d55ca44/experiments/README.md) | 定位、短信中心、通话、IMS 重试和光感的离线检查通过。板级脚本核对了 12 组设备树组合，无法据此判定射频或传感器硬件状态。 |

前两条测试使用合成输入，后两条需要建档机的历史材料。用 Linux 或 WSL，Python 3.11 以上。

```bash
python3 -B scripts/probes/test-phb110-archive-tools.py
python3 -B scripts/probes/test-salami-ssc-evidence.py
python3 -B scripts/probes/compare-phb110-f-boots.py build/mm-lab-20261213
python3 -B scripts/probes/test-phb110-mdss-idle.py --replay build/mm-lab-20261213 --series build/mm-lab-20261213/night-f1-1
```

## 保留范围

本次从 7,703 个候选源码路径中按文档、调用关系、内容匹配和近期试验筛选，并补收必要配置。未逐一收录旧变体、临时操作脚本、生成文件或第三方依赖。日志、备份、镜像、私有接入资料和 WSL 构建盘仍在本机。**请保留 `build/`。**

历史脚本可能要求指定版本的源码、固件、模型或实机日志，也可能重启设备、改变配置或发起通信。复核时先阅读对应版本的说明，再在隔离副本中准备所需输入。主线构建不依赖 `experiments/`。

## 2026-12-28 增补

本次单独复核了下列四个本机目录顶层的 37 份脚本。将 9 份诊断脚本复制到主线，保留本机原件。12 月 14 日的历史清单及其 377 条记录不变。旧清单在 Git 中校验通过，本机已缺少当时的 377 个原始路径，无法重做原件比对。

| 本机目录 | 数量 | 处理 |
| --- | ---: | --- |
| `build/camera-20261224` | 27 | [8 份相机诊断脚本](../scripts/probes/camera-20261224)沿用原名，覆盖设备枚举、图像缓冲区、主摄取景和连续切换。其余 19 份为当轮构建、补丁生成、现场调试或配置切换工具，留本机。 |
| `build/gh-20261226-01` | 3 | `watch-report.py` 收录为 [watch-gunyah-guard.py](../scripts/probes/watch-gunyah-guard.py)，只提取旧版 USB 报告中的分类。两份中间构建脚本留本机，正式诊断入口见 [Gunyah 记录](kvm-el2-2026-12-11.md)。 |
| `build/split-camera-20261224` | 6 | 针对旧启动镜像的刷写、配置、重启和联机验证脚本留本机。 |
| `build/unified-binder-20261227-01` | 1 | 当轮写入 A 槽的脚本留本机，部署依据见 [Waydroid 记录](waydroid.md)。 |

这些诊断脚本不参与默认部署或 CI 实机操作。相机编号、用户 ID 和日志路径沿用当次环境。部分脚本会打开摄像头或读取现场日志，输出只保留在本机。重启测试的版本和网络前提见[连续重启记录](reboot-stress-2026-12-26.md)。
