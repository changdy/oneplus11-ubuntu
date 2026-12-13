# PHB110 G 版显示挂起顺序实验　2026-12-13

## 2026-12-14　G 首次实测完全撤回

**G 在本机复现 D 的失败。先撤显示寄存器带宽，仍不足以让 MM0 完全撤回后再次启动。** 本次经机主同意，按系统状态验收，开机、唤醒及恢复均未目视确认。试验结束后已正常回到原内置版。

沿用上文 PHB110、ColorOS 15.0.0.831 和 Ubuntu 根盘。核对 15 项构建摘要、G 实际启动镜像与昨日同为 `b5a658f2…ba3f0`。[ARM64 模拟](../build/mm-lab-20261214/path-G.log)和 [QEMU](../build/mm-lab-20261214/qemu-G.log) 先行复测，两次正确启动和两次拒绝错误输入均通过。机主授权无人值守尝试，临时启动一次，全程不刷分区、不切槽。原系统为 `7578069d`。启动前手机空闲，电量 100%，电池温度 25.7 °C。

03:30:18 Bootloader 接受临时加载，启动标识前缀 `34cb3d2c`。首帧在第 58.816 秒，图形登录会话、背光与 DSI 已开启。121.823 秒交接后自然熄屏。对照原系统未发现新增内核错误。仅本次启动有效的定时器安排 85 秒后在核对空闲和同步文件后请求普通重启。确认定时器活动后才允许显示挂起，使用登录会话接口请求一次唤醒，不做整机深睡。

| 启动后（秒） | 实际记录 |
|---:|---|
| 200.471273 | MDSS 所在任务的 CN1 归零批次完成，返回 0，请求值 `0x40000000`，要求回执 |
| 200.471293 | 同一任务撤回 MM0，原始和提交值均为 `0x40000000` |
| 200.471324 | MM0 归零收到 `0x10101` 回执，随后批次返回 0 |
| 202.736623 | MM0 重新申请 `0x600001df`，距离归零完成 2.265281 秒 |
| 212.959089 | 未收到对应回执，等待 10.222466 秒后返回 `-110`。MDSS 保持挂起，面板关闭，显示常开策略已恢复为 `on` |

[现场记录](../build/mm-lab-20261214/G/after.log)和[超时寄存器](../build/mm-lab-20261214/G/failure.log)通过同一次归零的发布时间戳对应。CN1 只能确认整个批次的结果。唤醒的五条命令中 MC0、SH0、ACV 均有完成位。SH1 和 MM0 状态同为 `0x101`，其中只有 MM0 要求回执。USB 日志中记录到一次明确的 MM0 卡住，随后出现 5,375 条 CPU 的 `Failed to set bandwidth[0]` 报错。现有超时保护拒绝与卡住批次共享地址的请求，不能把这些报错逐条当作硬件故障。

停止追加唤醒。USB 在线且 64 KiB UFS 直接读通过，03:35:05 的普通重启定时器执行。03:36:27 重新采到[内置版登录状态](../build/mm-lab-20261214/return/display.log)，启动标识 `21820ce7`。03:38:23 [内置版复核](../build/mm-lab-20261214/return/installed.log)通过。试验前、G 运行中和恢复后共 16 项分区摘要逐项相同，内置驱动、原常开策略和存储直读正常。

使用下列只读回放复核故障。省略 `--expect-timeout` 和寄存器路径时要求成功唤醒，故障记录必须被拒绝。用副本分别修改保底、次序、任务、错误码、完成位、时间戳的六个用例也都被拒绝。

```sh
g=build/mm-lab-20261214/G
python3 -B scripts/probes/check-phb110-mm0-cycle.py "$g/before.log" "$g/after.log" --expect-timeout "$g/failure.log"
```

[匹配 .831 的原厂源码对照](../../build/phb110-stock831-crosscheck-20261213/findings.md)进一步确认原厂包含分段路径、供电交接及独立显示资源控制器。此次只验证了撤回顺序。尚不能推断修改带宽数值或单独分批便能彻底恢复。

## 2026-12-13　开机验证

**G 版首次实机临时启动通过，机主确认一加标志后直接出现清晰的 Ubuntu 登录页。** 本轮只测开机，保留显示常开。G 调整了挂起时的带宽撤回顺序，完全撤回 MM0 后能否正常唤醒仍待验证。

随后完成的[一小时稳定性测试](phb110-display-soak-2026-12-13.md)包含 60 轮内置版实机显示循环和 44 项 G 版虚拟机检查。内置版熄屏后仍有活动带宽请求。实机统计按运行版本分别记录。

## 为什么试这个顺序

[D 版实机](phb110-mdss-commit-2026-12-13.md#真机复现与恢复)曾在显示子系统真正挂起后发出 MM0 完全撤回命令，收到完成回执，约 2.108 秒后重新申请却超时。[F 版](phb110-mm0-runtime-2026-12-13.md)在三轮实测中保留 MM0 最低活动带宽，均成功恢复。F 证明了规避方案有实效，待机功耗及彻底撤回后的恢复仍待验证。

一加公开的 [SDE 资源管理源码](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/opensource/display-drivers/msm/sde_power_handle.c#L919)先关时钟，撤寄存器总线请求，放掉供电引用，再倒序撤回数据带宽。[Kalama 设备树](../references/oneplus11-android15/android_kernel_modules_and_devicetree_oneplus_sm8550/vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi#L216)还拆分了数据路径。参考源码来自 .860，目标机是国行一加 11 PHB110，项目号 22811，ColorOS 15.0.0.831，Ubuntu 26.04.1，内核 7.3.5。G 只取其中一项差异，未移植原厂的独立显示资源控制器、供电操作和分段路径。

| 开机保护结束后 | D | F | G |
| --- | --- | --- | --- |
| 显示已就绪时的撤回次序 | 数据、寄存器 | 数据、寄存器 | 寄存器、数据 |
| 无其他数据需求时的单独 MM0 撤回 | `0x40000000` | 保护生效时 `0x60004001` | `0x40000000` |
| 首次唤醒 MM0 请求 | `0x600001df` | `0x600001df` | `0x600001df` |
| 实机证据 | 有超时样本 | 三轮成功 | 开机通过，未测挂起 |

[G 驱动补丁](../patches/salami-mdss-reg-first.patch)从 D 出发。只对 Salami 且 KMS 已就绪、有寄存器路径的挂起操作调整顺序。关时钟仍在最前，初次探测和恢复函数保持原样。保留 120 秒启动保护、失败时拦截显示提交和存储保护。实验只改活动请求的调用次序，挂起与唤醒用的低功耗命令生成逻辑未改动。原有时钟关闭后的撤回失败仍会记录警告，不能仅凭挂起回调返回 0 认定撤回成功。

[内核记录补丁](../patches/salami-mm-history-cn1.patch)在现有环形历史中增加 CN1 记录。CN1 对应显示寄存器通路，地址 `0x50020`，MM0 为显示数据通路上的 `0x50030`。[命令表](../build/rpmh-field-20261207/stock-rpmh-command-database.txt#L71)来自项目存档。事件 `cn1-result` 的 a、b、ret 分别记录命令值、是否要求回执和整批提交返回码。该事件没有直接测量单个硬件中断。若发生重叠拒绝，`cn1-block` 表明这次没有发出该批请求。

## 电脑端验证

1. [ARM64 回调测试](../build/mm-lab-20261213/order-DG.log)使用 D 源码应用补丁，逐字比对 G 的构建源码。每版各通过 80 组顺序检查和 15 组回调检查，覆盖 KMS 就绪前后、寄存器通路缺失、双数据路径、其他机型和错误注入。
2. [请求对照](../build/mm-lab-20261213/paths-DG.log)将构建中的 MDSS、ICC 和高通 BCM 函数接到模拟的 RPMh 接口。D、G 各 16 组，包含其他消费者对 CPU、寄存器、显示数据通路的八种占用组合。无并行需求时，D 先提交含 MM0 的五条命令，再提交含 CN1 的三条命令。G 就绪后顺序反过来，MM0 完全撤回。共享资源 SH1 在两种顺序下都随最后一个请求释放，若 CPU 仍有需求则继续有效。若另一个使用者仍需 CN1 或 MM0，对应资源不会归零。上述负载组合均为模型输入。
3. 两版在模型中重新申请带宽的顺序和内容相同。首批五个地址、回执标志、MM0 值与 [D 的现场记录](../build/mm-lab-20261213/attended-D/relay.log)一致，其他共享资源的值会随负载变化。单独回放 [D 现场 39 笔投票](../build/mm-lab-20261213/replay-D-DEFG.log)，G 与 D 的 MM0/MM1 值没有差异，强制超时仍返回 -110，记录冻结，未打开时钟或访问寄存器。[E 的 44 笔](../build/mm-lab-20261213/replay-E-DEFG.log)只在空闲时的 MM0 保底值有一处差异。旧记录不含 CN1，不能用旧记录证明真实撤回顺序发生变化。
4. [提交失败回归](../build/mm-lab-20261213/commit-BDEFG.log)验证了两条路径超时均在交换显示状态前被拒绝。[G 的函数测试](../build/mm-lab-20261213/regression-G-G.log)覆盖迟到回执及超时等情形。A 至 F 的相关函数测试也重新运行通过。
5. [QEMU 启动验证](../build/mm-lab-20261213/qemu-G.log)使用镜像内核、合成根盘和六个模拟逻辑盘。首次及同盘第二次启动通过，错误 GPT 和缺少 Iris 文件的场景均被拒绝，四次写入范围检查通过。没有模拟真实面板、电源状态或固件响应。

## 开机实测

19:18:55 引导程序接受了一次 G 临时启动，启动标识前缀为 `9e2eb6c2`。机主连续观察，确认一加标志后不用按键便出现了清晰的 Ubuntu 登录页。下列时间以这次内核启动为零点。

| 启动后 | 实测记录 |
| --- | --- |
| 55.137 秒 | [面板日志](../build/mm-lab-20261213/attended-G/greeter-timing.log)显示 WQHD120 初始化完成，发出点亮命令 |
| 55.141 秒 | [内核历史](../build/mm-lab-20261213/attended-G/trace-62.log)记录到 `dsi-frame` |
| 61.292 秒 | 登录服务打开 greeter 会话 |
| 62.85 秒 | [第一次 USB 采样](../build/mm-lab-20261213/attended-G/retest-display.log)时面板已亮，背光读数 102，phoc 和 phrog 均在运行 |
| 121.825 秒 | [启动保护结束](../build/mm-lab-20261213/attended-G/mdss-status.log)，清零掩码为 `0x2`，仅清零 MM1 |
| 122.17 至 126.33 秒之间 | 面板从 On 转为 Off，显示控制器仍处于 `on / active`，登录会话持续运行 |
| 184.49 秒 | [启动后核对](../build/mm-lab-20261213/attended-G/postcheck.log)通过，运行中的内核和驱动符合 G，未见 MM 超时、显示提交受阻、vblank 超时或存储读写错误 |

显示帧完成比登录会话早约 6.15 秒，因此仅凭内核事件无法判断屏上的登录内容。实屏结论来自机主观察。

[193 条内核历史](../build/mm-lab-20261213/attended-G/history.log)中有 13 条 `cn1-result`，对应批次返回码均为 0。启动保护期间有三笔 MM0 原始值为 `0x40000000`，实际均提交了 `0x60004001`。保护结束后，自动熄屏时的三笔 MM0 请求均为 `0x600001df`，均收到 `0x10101` 回执。未出现 MM0 完全撤回的实际提交，因此本轮没有覆盖 D 的故障条件，也无法判定 G 的挂起顺序是否有效。

[USB 内核记录](../build/mm-lab-20261213/attended-G/relay.log)按启动标识分段。试验前内置版、G 和恢复后内置版均出现 `msm_dpu ... no GPU device was found`。G 在启动后检查时已有渲染设备，恢复后的[设备列表](../build/mm-lab-20261213/attended-G/return-drm-devices.log)显示 Adreno 对应 card0 和 renderD128，显示控制器对应 card1。这条提示在内置版也出现，不能据此认定 G 新增了显示故障。本次未测试 3D 或视频性能。

## 恢复内置版

机主确认，恢复内置版时一加标志后也直接出现了清晰的 Ubuntu 登录页。本轮 G 与内置版各观察一次，两次均无需按键。

[操作记录](../build/mm-lab-20261213/attended-G/events.log)显示 19:26:02 同步文件后发起一次普通重启。恢复后的启动标识前缀为 `f7f9bcd1`，内核标识匹配原内置版。[恢复日志](../build/mm-lab-20261213/attended-G/return-greeter-timing.log)显示启动后 62.697 秒发出点亮命令，68.822 秒登录会话开启。[首次采样](../build/mm-lab-20261213/attended-G/return-display.log)在 72.55 秒，面板已亮，登录界面进程在运行。

19:29:23 [恢复核对](../build/mm-lab-20261213/attended-G/installed.log)通过。[三次读回对比](../build/mm-lab-20261213/attended-G/audit.log)涵盖试验前、G 运行中和恢复内置版后。`boot_a`、`dtbo_a`、`init_boot_a`、`vbmeta_a` 及六组主备 GPT 共 16 项摘要全部一致。三次均通过 UFS 64 KiB 只读检查，采样时无失败服务或 D 状态线程。内置版的显示常开仍生效。本次使用可读写 Ubuntu 根盘，未刷写分区，未切换启动槽。原始记录和[本机校验清单](../build/mm-lab-20261213/attended-G/completed.SHA256SUMS)保存在构建目录。

## 产物和下一次实机判断标准

[两次独立构建](../build/mm-lab-20261213/verification-G.log)的摘要清单相同，boot.img 逐字节一致。与 D 相比，仅 `msm_mdss.c` 与 `bcm-voter.c` 发生内核源码变化。配置、DTB、符号表和 Iris 模块相同。初始文件系统的校验值随 MSM 驱动及包含该驱动摘要的启动脚本更新，12 个实验版交叉配对和混入内置版均被拒绝。产物在本机 [G 目录](../build/mm-lab-20261213/G/)，[摘要清单](../build/mm-lab-20261213/G/SHA256SUMS)记录完整校验值。

```text
boot.img  b5a658f22561aee88df814841b1513f5ba2a57dc63ba86f7debd3b25103ba3f0
```

12 月 13 日首次开机时制定了以下挂起判据。12 月 14 日按机主后续授权自动取证，未确认实屏。没有解除显示常开时，仅熄屏不会验证这条路径。

- 在新记录中核对 MDSS 的 `cn1-result` 先于 MM0 撤回，且 CN1 确实没有有效带宽、批次成功。检查 MM0 原始值和提交值均为 `0x40000000`，有完成回执，控制器挂起计数增长。若仍有其他消费者占用，单列为未覆盖条件。
- 再核对 `0x600001df` 恢复请求有 `0x10101` 回执，显示控制器恢复 active，并由机主确认实屏。恢复常开，检查 USB 与存储并正常重启回内置版。一次成功只说明这一轮走通，仍需重复和长期验证。
- 若超时或黑屏，停止追加试验，保留历史与 USB 记录。成功撤回 CN1 和 MM0 后仍超时，说明仅调整这两项顺序不足，下一步再独立研究供电引用、分段路径和显示资源控制器。

## 本机复核

从 SalamiBuild-Ubuntu 的仓库内层目录执行。依赖已验证的基线和本机存档，构建与虚拟机测试均使用新目录。不要把实验镜像刷入分区。

```sh
d=/opt/salami-build/boot-repro-20261213
x=/opt/salami-build/mm-lab-20261213
k=$d/port1/kernel
a=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
g=$x/another-G
o=build/mm-lab-20261213
bash scripts/rebuild-phb110-boot.sh "$d/base1" "$a" "$g" --lab G
python3 -B scripts/probes/test-phb110-lab.py "$k" "$g"
python3 -B scripts/probes/test-phb110-mdss-order.py "$k" "$x/final-D" "$g"
python3 -B scripts/probes/test-phb110-mdss-path.py "$k" build/rpmh-field-20261207/stock-rpmh-command-database.txt "$x/final-D" "$g"
python3 -B scripts/probes/test-phb110-commit.py "$k" "$x"/final-{B,D,E,F} "$g"
python3 -B scripts/probes/test-phb110-idle-replay.py "$k" "$x/final-D" "$x/final-E" "$o/attended-D/after-idle.log" "$x/final-F" "$g"
python3 -B scripts/probes/test-phb110-idle-replay.py "$k" "$x/final-D" "$x/final-E" "$o/attended-E/after-history.log" "$x/final-F" "$g"
python3 -B scripts/probes/test-phb110-lab-boot.py "$g" G "$x/another-guest-G" --extra
```
