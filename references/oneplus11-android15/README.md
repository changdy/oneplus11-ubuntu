# 一加 11（Salami / PHB110 / 22811）官方内核源码

主仓库跟踪本说明和官方 XML。下表三个独立仓库与 Windows 文件名副本仅在建档电脑保存，普通克隆不会自动下载。需要复现时，在 Linux 上从 `https://github.com/OnePlusOSS/<仓库名>.git` 获取表中提交，按清单放置。它们不参与主仓库的四个 Git 子模块更新。

这份本地副本包含 [OnePlusOSS 一加 11 Android 15 清单](https://github.com/OnePlusOSS/kernel_manifest/blob/9429a781afe67f89689269575937bb457ca158d2/oneplus_11_v.xml) 中的三个一加源码仓库。清单原件见 [oneplus_11_v.xml](oneplus_11_v.xml)。各仓库保留分支 `oneplus/sm8550_v_15.0.0_oneplus11` 的单次提交和对应的完整 Git 对象。

三个提交均标注国行 `PHB110_15.0.0.860(CN01)`。本项目的真机验证底包为 `PHB110_15.0.0.831(CN01)`。这份参考源码不包含厂商闭源组件、手机固件或清单中的第三方编译工具。

| 本地仓库 | 官方清单内路径 | 提交 |
| --- | --- | --- |
| [驱动模块与设备树](android_kernel_modules_and_devicetree_oneplus_sm8550) | `./` | `0241347436d48df011e2a6f6fe2d8740c26a379c` |
| [高通平台内核](android_kernel_oneplus_sm8550) | `kernel_platform/msm-kernel` | `c462ef8ffab7a58e035ee04705b16cdfced494b1` |
| [Android 通用内核](android_kernel_common_oneplus_sm8550) | `kernel_platform/common` | `22b8ad7a37dedc4783a1f83a366ff6a53511d8cc` |

可从 [Salami 22811 设备树](android_kernel_modules_and_devicetree_oneplus_sm8550/kernel_platform/qcom/proprietary/devicetree/oplus/salami-22811-kalama-overlay.dts) 开始查阅。

## Windows 文件名

两个内核仓库各有 13 对路径仅大小写不同，另有 3 个路径使用 Windows 保留名。每个仓库的这 16 个文件在索引中标记为 `skip-worktree`，可在 [windows-filenames](windows-filenames) 下按仓库名及原相对路径查看。大小写冲突的文件保留原名，`aux.c` 和 `aux.h` 分别存为 `_aux.c` 和 `_aux.h`。Windows 工作区中的符号链接以链接目标文本保存。

如需原始文件名、执行权限和符号链接，可在 WSL 中从本目录执行以下命令，离线展开到新的 Linux 临时目录。命令按照一加清单放置三个仓库的源码。

```bash
set -euo pipefail
out=$(mktemp -d)
git -C android_kernel_modules_and_devicetree_oneplus_sm8550 archive HEAD | tar -xf - -C "$out"
mkdir -p "$out/kernel_platform/msm-kernel" "$out/kernel_platform/common"
git -C android_kernel_oneplus_sm8550 archive HEAD | tar -xf - -C "$out/kernel_platform/msm-kernel"
git -C android_kernel_common_oneplus_sm8550 archive HEAD | tar -xf - -C "$out/kernel_platform/common"
printf '%s\n' "$out"
```
