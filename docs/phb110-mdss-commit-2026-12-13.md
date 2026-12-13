# PHB110 显示恢复与画面提交　2026-12-13

**D 版实机唤醒失败，已回到原内置版。** D 版验证了超时保护有效，也复现了显示硬件不再回应。后续 E 版短时实机唤醒成功一次，见[现场对照与 F 版验证](phb110-mm0-wake-2026-12-13.md)。

继[本轮 A、B、C 交接实验](phb110-mm-lab-2026-12-13.md)后，D 使用 B 的 120 秒带宽保护、互连记录和 MDSS 恢复错误处理，增加[画面提交前检查](../patches/salami-msm-checked-commit.patch)。这里的 D 属于 mm-lab-20261213，与 12 月 12 日的 D 不同。内置启动镜像仍以 cf08fba5 为对照。

## 找到的第二处错误

Linux 7.3.5 的显示控制器 DPU 是显示子系统 MDSS 的子设备。父设备恢复失败时，`drivers/base/power/runtime.c` 的 `rpm_resume()` 会把父设备留在挂起状态，子设备得到 `-EBUSY`。在这份实现里，恢复失败本身没有设置永久的 runtime_error。新的请求可以再次触发回调，这不保证用户空间会重新请求，也不保证卡住的硬件会恢复。

B、C 在 MDSS 申请带宽超时时已经会返回 `-ETIMEDOUT`。然而原有 `msm_kms.c` 直接使用 `drm_atomic_helper_commit()`。它会先交换 DRM 状态，再由 `msm_atomic_commit_tail()` 运行 `dpu_kms_enable_commit()`。后者忽略 `pm_runtime_get_sync()` 的错误，接下来仍会走向等待刷新和配置显示的流程。此时已经太晚，无法将失败作为正常提交错误返回。这个缺陷可以离线重现。历史启动失败时的首笔 RPMh 无回执仍有待解释。

D 只在 OnePlus Salami 和 SM8550 MDSS 匹配时启用新的提交回调。先用 `pm_runtime_resume_and_get()` 取得 DPU 使用引用，失败直接返回，不交换状态。普通和排队提交由提交尾部归还引用。提交失败或直接更新平面时没有尾部，提交入口自行归还。DPU 的状态、寄存器和快照读取也会检查恢复结果。未改动 MM0、MM1 保护时长、系统睡眠回调、UFS 配置、Iris 模块或固件。

## 验证

- [ARM64 联合测试](../scripts/probes/test-phb110-commit.py)从本机源码和构建输出提取实际的 `rpm_resume`、PM 引用接口、MDSS 恢复、DRM 提交、`msm_atomic_commit_tail`、DPU 启停与实验回调。硬件、PM 锁、设备依赖、排队和绘图操作由夹具模拟。B 的真实提交尾部在 DPU 仍处于挂起状态时调用了图层提交函数。没有在真机上注入超时或断电。[对照日志](../build/mm-lab-20261213/commit-D.log)
- [实机数据回放](../build/mm-lab-20261213/field-replay-D.log)把 A 的 41 笔原始带宽请求和回执送入 D 的保护函数。输出逐笔相同。回放只能核对保护逻辑，无法预测设备是否会回应新的请求。
- 在数据通路、寄存器通路分别注入超时，B 两次均报告成功，已交换状态，进入 DPU 未恢复的尾部。D 两次均返回 -16，交换次数和未上电尾部次数均为零。移除故障后下一笔提交成功。还验证了子设备恢复失败、四种 DRM 提前退出、两笔排队提交重叠、直接平面更新，以及使用引用计数归零。未模拟并发竞争、用户空间自动重试或整机深度睡眠。
- [驱动回归](../build/mm-lab-20261213/func-D.log)和[四次虚拟机检查](../build/mm-lab-20261213/qemu-D.log)通过。虚拟机使用小型模拟根盘和六个虚拟逻辑盘，包括同盘第二次启动、错误 GPT 及缺失 Iris 文件时拒绝写入。无真实的 SM8550 电源或显示硬件。
- [构建比对](../build/mm-lab-20261213/verification-D.log)确认 D 与 B 相同的内核补丁、DTB、配置、符号表和 Iris，模块源码差异只有 msm_kms.c 和 dpu_kms.c。单独编译的 msm.ko 与完整构建相同，四种混用模块组合均被拒绝。实验模块必须与整套镜像配对使用。D 的 boot.img SHA-256 为 `5259ab0f230267cbdc6e109c8a09f2848557b1b6b950504726777fc18f82a4b7`。

## 复核步骤

在本机 SalamiBuild-Ubuntu 仓库内层目录运行，重新构建时选用空闲的新输出路径。

```sh
d=/opt/salami-build/boot-repro-20261213
x=/opt/salami-build/mm-lab-20261213
tools=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
bash scripts/rebuild-phb110-boot.sh "$d/base1" "$tools" "$x/another-D" --lab D
python3 -B scripts/probes/test-phb110-commit.py "$d/port1/kernel" "$x/final-B" "$x/another-D"
python3 -B scripts/probes/test-phb110-lab.py "$d/port1/kernel" "$x/another-D"
python3 -B scripts/probes/test-phb110-lab-boot.py "$x/another-D" D "$x/another-guest-D" --extra
```

[登录时的常开设置](../config/mdss-hold/salami-mdss-hold)会在 MDSS 活跃时把 power/control 改为 on。即使面板熄灭，MDSS 也可能继续保持带宽。因此要分别记录屏幕状态、控制器实际挂起时间、MM0 聚合命令和恢复回执。仅进入登录页没有覆盖这个故障。

## 真机复现与恢复

**D 能阻止带宽失败后的错误提交，不能使屏幕从这次真实挂起中恢复。** 这轮已回到内置 cf08fba5 版，维持原有常开设置。A、B、C、D、E 都没有刷入启动分区。下文时间为 2026-12-13 北京时间，手机事件用每轮启动的单调时钟区分。

机主在场并同意临时启动 D 一次，稳定后做一次真实挂起和唤醒。执行前从临时 A 核对 PHB110、项目号 22811、COS15 .831、启动分区、三个配套分区、六组主备 GPT、驱动、登录页、无通话和无运行容器。电量 100%，温度 27.3°C。正常停止登录服务、同步、进入 Bootloader。[核对解锁和 A 槽成功标记后临时加载一次](../build/mm-lab-20261213/attended-D/fastboot.log)，未切槽。原 Ubuntu 根盘按正常启动读写，系统会写入 userdata。

16:41:27 启动 D，标识前缀 `cdff14b6`。核对内核和驱动构建编号、登录程序、GPU、Iris v3、存储 64 KiB 直读、启动与配套分区、六组主备 GPT 均正常。Iris 硬件活跃时间为零。登录页已自然熄屏，利用这次熄屏做了一次试验。只调整当前运行中的显示控制器电源策略，没有修改开机服务或执行整机深睡。[启动检查](../build/mm-lab-20261213/attended-D/postcheck.log) · [现场时序](../build/mm-lab-20261213/attended-D/idle.log) · [冻结的记录](../build/mm-lab-20261213/attended-D/after-idle.log#L147)

| 启动后秒数 | 实际发生的事件 |
| --- | --- |
| 62.456 | 记录到合格 DSI 完成帧。此前 MM1 一笔、MM0 两笔撤销均被保底。 |
| 121.823 | 保护结束，掩码 2，只撤掉了 MM1。 |
| 130.527 | 登录页自然熄屏。显示子系统仍为 active，MM0 聚合值 `0x600001df`，有回执。 |
| 191.889 | 在屏幕已灭、控制器仍常开的条件下切至 auto。MM0 原样发出 `0x40000000`，17.814 微秒后有完成回执。 |
| 193.90 | 实际进入 suspended，累计挂起时间由 203 毫秒增加到 2232 毫秒。 |
| 193.997 | 发起唤醒，再申请 `0x600001df`。距撤回完成约 2.108 秒。 |
| 199.55 | USB 回传的阻塞线程包括 Phoc、带宽监测和调频线程。[等待现场](../build/mm-lab-20261213/attended-D/relay.log#L252) |
| 204.252 | 等待约 10.255 秒后，五条指令中四条需要回执。仅 MM0 只有 `0x101`，缺完成位。其余需要回执的指令均为 `0x10101`。[硬件快照](../build/mm-lab-20261213/attended-D/relay.log#L324) |
| 204.256 | MDSS 返回 -110，保持时钟关闭，DPU 在交换显示状态前返回 -16。[两层错误](../build/mm-lab-20261213/attended-D/relay.log#L360) |
| 约 204.3 | 清理逻辑把 control 恢复到 on，但控制器仍为 suspended，面板仍为 Off。USB、文件同步和正常重启仍可用。 |

[交叉核算](../build/mm-lab-20261213/idle-audit.log)按启动标识截取 D 段。记录到一次明确的 MM 卡住，其后捕捉到 6,142 条 CPU 的 bandwidth[0] 报错。出现大量受牵连的错误，单凭错误数不能推断硬件超时次数。这里证明保留常开让系统避开了本轮的触发条件。关闭 MDSS 还涉及电源域和时钟变化，尚不能单独归因于 MM0 归零。MMCX 最近一次提交为 1，未要求硬件回执，不能当成物理电压读数。此前另一轮失败前仍有档位 5 的记录。

经机主另行同意，16:46:17 同步后发起一次正常系统重启，回到内置版，启动标识前缀 `ee440bd8`。没有强制断电。GPU 准备服务首次运行超时。确认固件存在、IOMMU 和 Adreno 已绑定、Phoc 正在使用渲染节点后，单独重跑该检查成功。未重新加载驱动。约第 238 秒复核，系统 running，无失败服务和阻塞线程，显示策略 on、控制器 active，存储直读成功，16 项摘要全部匹配。此前记录面板 On，之后登录页自动熄屏，机主未目视确认恢复后的画面。[启动与恢复事件](../build/mm-lab-20261213/attended-D/events.log) · [GPU 复查](../build/mm-lab-20261213/attended-D/recovery-gpu-final.log) · [恢复核对](../build/mm-lab-20261213/attended-D/installed.log) · [常开复核](../build/mm-lab-20261213/attended-D/recovered-hold.log)

## E 版上机前的电脑端对照

E 沿用 D 的两个模块、内置文件系统、DTB 和配置。只有 [BCM 投票器](../patches/salami-mm0-idle-window.patch) 有变化。仍用原 120 秒启动保护。要求合格帧已经完成，保护结束时 MM0 有需求且只撤销了空闲 MM1，撤销也没有失败。随后首次独立的 MM0 空闲命令可触发一次最小活动带宽，窗口设为 10 秒。重复撤销不延长时间。下一笔真实需求原样发出，成功后退出。没有后续请求时由延迟工作尝试撤销，工作延迟或硬件不响应时无法保证恰好 10 秒后完成。明确提前释放会禁用试验。此变化不改 MM1、WAKE/SLEEP 数据、时钟控制和冲突检查。

- [39 笔实机请求回放](../build/mm-lab-20261213/idle-replay.log)中，D 与实机发送值全部一致，E 只把第 191.889 秒的一笔 `0x40000000` 改成 `0x60004001`。两版均会报告注入的唤醒超时。回放只重建 MM0/MM1 部分并注入响应，无法预测硅片的真实响应。
- [函数回归](../build/mm-lab-20261213/func-E.log)、[虚拟机四项](../build/mm-lab-20261213/qemu-E.log)和[构建比对](../build/mm-lab-20261213/verification-E.log)通过。E 的 boot.img SHA-256 为 `d7ee853dfd750c4ee5a5c87700e971fdc9b0624ce6e7decaccacc0cbb86dfd6f`。
- 后续的[现场试验](phb110-mm0-wake-2026-12-13.md)确认保留最低 MM0 活动带宽时能短时恢复一次。视频 MM1 首次启动、整机睡眠、功耗和长期稳定性仍需单独验证。

在前述 WSL 环境中，E 通过相同入口加 `--lab E` 构建。保留的 D 和 E 产物可直接用于以下复核。

```sh
o=build/mm-lab-20261213
python3 -B "$o/audit-idle-D.py"
python3 -B scripts/probes/test-phb110-idle-replay.py "$d/port1/kernel" "$x/final-D" "$x/final-E" "$o/attended-D/after-idle.log"
python3 -B scripts/probes/test-phb110-lab.py "$d/port1/kernel" "$x/final-E"
```
