# PHB110 三段拨杆、传感器和自动显示

现机内置系统从 [split1](phb110-irq-2026-12-16.md) 启动，保留 [k2](full-2026-12-15.md) 回退。两者都报 `7.3.5-salami-phosh-adsp-rpmh-trial`，内核 notes 和设备树配对值不同。12 月 14 日实测正常的拨杆包只认更早的内核。换内核后 systemd 跳过了它。当前发布入口同时产出新旧启动镜像和一份对应的用户空间升级包。[离线验证与待验项](validation.md#12-月-16-日-phb110-外设统一升级)

| 项目 | 随包内容 | 开机行为 |
| --- | --- | --- |
| [三段拨杆](hall-slider.md) | Hall 识别、MXM1120、动态设备树覆盖模块，档位、振动和 Phosh 提示 | 匹配内核与设备树后启用 `salami-hall-slider.service` |
| [传感器](ambient-light.md) | FastRPC 直接通道工具、SSC 初始化、六路采样工具和 libssc2 | 在开机早期执行一次初始化，检查节点 5 上的 QRTR 400 服务。六路采样按需运行 |
| [自动亮度和自动旋转](auto-display.md) | SSC 版 iio-sensor-proxy、udev 规则、就绪条件和 Phosh 默认值 | 就绪后启动代理。默认开启自动亮度、解除方向锁定，保留用户已有的选择 |

## 构建

在 Git 根目录使用 Linux root 和新输出目录。按[内核构建记录](phb110-irq-2026-12-16.md#离线复验)准备 `base guard usb inputs installed mods split k2`。`installed` 是原配套语音 deb 目录，`mods` 是完整模块构建目录，`split` 和 `k2` 都要保留构建目录，单个 boot.img 不够。`phosh` 指向带 `rootfs` 和 `kernel-build` 的 ARM64 Phosh **work**，`hex deps glib` 见[自动显示构建](auto-display.md#构建和离线复验)。构建机需有 `glib-compile-resources`、QEMU ARM64 和已启用的 binfmt。下列两个入口选一个。

```bash
set -euo pipefail
JOBS=6 bash scripts/probes/with-phb110-gcc.sh bash scripts/build.sh phb110 --rebuild \
    "$base" "$guard" "$usb" "$inputs" "$installed" "$k2" \
    "$phosh" "$hex" "$deps" "$glib" "$out"
```

已有完整模块、split1 和 k2 时可以只重建外设与升级包。

```bash
set -euo pipefail
bash scripts/probes/with-phb110-gcc.sh bash scripts/build.sh phb110 \
    "$base" "$guard" "$mods" "$split" "$k2" "$phosh" "$hex" "$deps" "$glib" "$out"
```

[统一脚本](../scripts/peripherals/build-phb110-mobile.sh)检查两套发布清单、模块树、内核配置、符号表和两次设备树覆盖。`--rebuild` 先生成 `modules/` 和 `kernel/`，外设工作目录为 `paired/`。两种方式都从 `$out/artifacts/` 取以下结果。

- `split1.img`、`k2.img` 和 `SHA256SUMS` 供核对和留档。内核配套的完整模块与语音包沿用对应构建目录，随同保留。
- `mobile.tar.gz` 是唯一需要传入已匹配手机的外设包，内含 `upgrade.py`、三个 ARM64 deb、SSC 工具、两套启动身份和校验清单。没有原厂私有校准数据。
- `build-id.txt`、`source.commit`、`inputs.sha256`、`modules.sha256`、`proxy-sources.txt`、`mobile/packages.tsv` 记录版本与输入。未提交的源码用输入摘要追溯。

后续替换内核时先复验新内核和回退版，更新受信任的发布清单与配对定义。模块 ABI、FastRPC、底包或固件变化要重新适配和回归。当前仅接受清单中的 split1 和 k2，其他同版本内核及临时服务器版不在范围内。两种镜像的首尾各 64 KiB 相同，早期 SSC 还核对包含内核 notes 的 4 KiB 页。预检、安装准备和启动后复核都完整只读校验 `boot_a`。

## 离线验收

使用可运行 [Phosh 外置根回归](../scripts/verify-phosh.sh)的普通 Phosh 工作目录 `test_phosh` 和对应的 `../artifacts`，为 `test_out`、`desktop_out` 指定新路径。`old_hall` 为原 `1+20261214004438` 安装包。完整重建时把 `split` 设为 `$out/kernel`。

```bash
set -euo pipefail
(cd "$out/artifacts" && sha256sum --strict -c SHA256SUMS && python3 -IB mobile/upgrade.py verify)
bash scripts/probes/test-phb110-mobile.sh "$test_phosh" "$out/artifacts" \
    "$split" "$k2" "$old_hall" "$test_out"
pair=$out
if test -d "$out/paired"; then pair=$out/paired; fi
bash scripts/probes/with-phb110-gcc.sh bash scripts/probes/qemu-salami-ssc-display.sh \
    "$test_phosh" "$pair/proxy/packages" "$deps" "$desktop_out"
```

[升级回归](../scripts/probes/test-phb110-mobile.sh)在隔离的 ARM64 根副本上从旧拨杆包升级，模拟校准资料和 systemd 总线，实际执行 dpkg、检查启用状态、拒绝错配、验证默认值，并启动 QEMU 外置根。图形回归另用模拟 SSC、虚拟背光和 Phosh 验证亮度、四向旋转、平放保持、手动设置与恢复。

## 获授权后的内置升级

遵循[实机要求](../AGENTS.md)。每次操作前重新核对 PHB110、22811、COS15 831、解锁状态、A 槽、内置 Ubuntu 构建、启动日志和回退路径。内置部署、普通重启和启动镜像变更分别确认范围。记录现有 deb 版本、服务及覆盖文件、用户设置，保存原安装包。已有手动 SSC 方案或已安排一次性试验时，先查清来源并处理冲突。

1. 只传 `mobile.tar.gz` 到私有 RAM 路径。下列命令在手机 root shell 中执行。`archive` 是传入的归档绝对路径，`expected` 从可信构建端 `artifacts/SHA256SUMS` 单独取得。解包目录不能放其他文件。

   ```bash
   set -eu
   umask 077
   printf '%s  %s\n' "$expected" "$archive" | sha256sum --strict -c -
   work=$(mktemp -d /run/salami-als.XXXXXXXX)
   tar -xzf "$archive" -C "$work"
   cd "$work"
   python3 -IB upgrade.py preflight
   ```

2. 获得内置部署授权后，在同一目录运行 `python3 -IB upgrade.py install`。安装器只读取得本机原厂资料，生成仅 root 可读的 `/var/lib/salami-ssc-display` 私有快照，解包并配置全部软件包、启用服务并复核。不得上传或跨设备复用快照。检查临时挂载和映射均已释放。安装器不刷写分区、不切槽、不主动重启。不要手动启动早期 SSC 服务。
3. 单独获准普通重启后再启动。按第 1 步重新校验、解包到 RAM，运行 `python3 -IB upgrade.py check`。检查已装文件、拨杆输入、启动服务结果、就绪标记、QRTR 和 D-Bus 光感与加速度计能力。早期服务正常退出后可以是 inactive。失败时查看 `journalctl -b -u salami-hall-slider -u salami-ssc-display -u iio-sensor-proxy`，不要在晚启动阶段补做 FastRPC 附着。
4. `check` 通过后，按需执行 `LD_LIBRARY_PATH="$PWD/bin" python3 -IB bin/check-salami-light.py --ssccli "$PWD/bin/ssccli" --seconds 10 --survey`，核对前置光感、加速度计、陀螺仪、磁力计和接近传感器。`ssccli` 不提供后置光感，另在独立的 RAM 目录使用[双路只读采样工具](ambient-light.md#双路只读采样)核对前后光感。机主确认在场后验证冷启动初始档、三档切换和振动、遮光与强光、四向旋转、平放、方向锁和手动亮度。唤醒和重启恢复分别提前提醒，复查多次冷启动和待机功耗。

## 回退

- 更新已受管的快照时，安装器输出上次私有快照的本机路径。切换快照后的校验失败会尝试恢复旧快照。dpkg 操作不具备整组自动回滚能力，发生中断先检查 `dpkg --audit`、已装版本及两个单元，未恢复一致前不要重启。
- 仅回退至 k2 时，同一升级包可匹配其启动身份。启动镜像与配套模块的恢复仍走[已有流程](validation.md#这台-phb110-的回退路径)，需另行授权。恢复后重新执行 `check` 和实测。
- 回退外设软件时，先停用早期 SSC 单元和代理，恢复原有软件包、服务启用状态、配置和对应的私有快照。早期单内核 Hall 包仅适用于与其匹配的旧内核。不要在运行中强拆已挂载的 Hall 覆盖。
