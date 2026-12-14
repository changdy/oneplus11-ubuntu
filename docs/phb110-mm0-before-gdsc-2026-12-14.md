# PHB110 P　先申请数据带宽，再打开显示电源域

2026-12-14，国行 PHB110（22811），ColorOS 15.0.0.831，Ubuntu 26.04.1，Linux 7.3.5。

**这是一版独立的时序实验。** [G 至 O 实机记录](phb110-mm-evidence-2026-12-14.tsv)中，MM0 与 MM1 都完成归零后，6 轮至少一分钟的显示挂起都在恢复时超时。保留 MM1 的 [M](phb110-mm1-defer-2026-12-14.md) 在同等或更长时间内有 3 次成功。P 不保留 MM1，也不提高带宽，重点改变从零恢复时向普通 APPS 控制器提交 MM0 的时刻。

## .831 供电和时钟顺序

[国行源码](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/57664e711cd1e284f91fe907feb45db790d8e452/vendor/qcom/opensource/display-drivers/msm/msm_drv.c#L1943-L1976)的运行时回调会根据 `priv->mdss` 选分支。[Kalama 显示配置](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/57664e711cd1e284f91fe907feb45db790d8e452/vendor/qcom/opensource/display-drivers/config/gki_kalamadispconf.h)启用 SDE 和 RSC，未定义 MDP5。[同一提交的 msm_kms.h](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/57664e711cd1e284f91fe907feb45db790d8e452/vendor/qcom/opensource/display-drivers/msm/msm_kms.h#L188-L215) 在 MDP5 关闭时提供空的旧 MDSS 初始化函数。这里按该配置、普通 SDE 分支、RSC 客户端有效且允许切换分析。未读取 Android 运行时寄存器或固件内部状态。

| 环节 | .831 常规 SDE 请求 | 当前主线 H 及之后的对照 |
|---|---|---|
| 开始恢复 | 先申请 MDP 到 LLCC，再申请 LLCC 到 DDR。两段峰值分别为 2.5 和 0.8 GB/s | 通用电源域框架先恢复性能状态，调用 `genpd_power_on`，再调用 MDSS 驱动 |
| 电源和配置 | 请求 MMCX 供电、配置总线低档，随后请求 RSC 时钟态 | MDSS 驱动向单条 MDP 到 DDR 通路请求 400 MB/s，随后申请配置总线 CN1 |
| 时钟 | 从空闲退出时，RSC 有自己的电源和时钟资源。状态允许切换且确实进入过低功耗模式时，执行 Mode 2 退出。主显示时钟在 RSC 更新成功后启用 | MDSS 数据、配置请求均成功后才启用整组时钟并访问寄存器 |
| 关闭 | 先请求 RSC 空闲，再释放主显示时钟、配置总线、供电请求，最后逆序释放数据带宽 | G 以后先关时钟、释放配置和数据，驱动返回后才由通用电源域框架尝试关闭显示域 |

[原厂电源函数](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/57664e711cd1e284f91fe907feb45db790d8e452/vendor/qcom/opensource/display-drivers/msm/sde_power_handle.c#L852-L964)、[RSC 仲裁](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/57664e711cd1e284f91fe907feb45db790d8e452/vendor/qcom/opensource/display-drivers/msm/sde_rsc.c#L877-L996)、[Mode 2 切换](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/57664e711cd1e284f91fe907feb45db790d8e452/vendor/qcom/opensource/display-drivers/msm/sde_rsc_hw_v3.c#L330-L412)、[设备树](https://github.com/OnePlusOSS/android_kernel_modules_and_devicetree_oneplus_sm8550/blob/57664e711cd1e284f91fe907feb45db790d8e452/vendor/qcom/proprietary/display-devicetree/display/kalama-sde.dtsi#L155-L245)。原厂 RSC 有独立的显示时钟和 `MASTER_MDP_DISP` 通路。普通 MMCX 请求、RSC 退出及 Linux 的 `mdss_gdsc` 操作只能比较先后关系，不能彼此等同。原厂显示专用 MM0 使用另一个投票者，详见 [Kalama 互连定义](https://github.com/OnePlusOSS/android_kernel_oneplus_sm8550/blob/71aa060ec9aa99352406edf9298099367b56b864/drivers/interconnect/qcom/kalama.c#L2260-L2265)。

[原厂 ARM64 回放](../scripts/probes/test-phb110-stock-power.py)校验 8 个输入源文件的摘要，提取实际供电、数据请求及 RSC 更新函数，模拟底层回调。正常启停顺序及 6 个失败位置均符合预期。[回放日志](../build/mm-lab-20261214/oem-P.log)中大写 M、E、V、B、R、C 分别表示前后两段数据、供电、寄存器通路、RSC、主显示时钟，小写表示撤回。还有一处值得留意的错误处理差异。设备树配置了编号 0 和 2 的数据通路，编号 1 缺省。原厂异常清理循环遇到空的编号 1 就停下。在编号 2 或更后步骤注入失败时，编号 0 的缓存值仍为 2.5 GB/s。正常关闭不受这一分支影响。该结果不能说明原厂在本机实际保留带宽，也没有把这种行为移植到 P。

## P 实现

[内核补丁](../patches/salami-mm0-before-gdsc.patch)仅由 `--lab P` 叠加到 [H](phb110-mm0-split-2026-12-14.md)。选择 H 的原因是它已把共享内存命令和首次 MM0 命令拆开，而 [I](phb110-mm0-domain-2026-12-14.md) 的 MMCX 提档发生在域已打开之后。P 保留原关闭顺序，单独检查恢复方向。

1. 只在 Salami 的 SM8550 MDSS、运行时恢复、非中断路径、启动已交接、此前 MM0 正常撤回且域处于 OFF 时尝试。借用该驱动通过 devres 管理的同一条空闲数据通路。检查设备、起止节点和请求值，不增加新客户端或长期持有路径。域锁外发起带宽请求。
2. `pre-gdsc` 之后先完成共享内存请求，再单独等待 MM0 `0x600001df`。失败则停止，不执行本次域上电。成功后在域锁内重查原状态，再执行正常上电。只有 `gdsc-on` 的两个状态标志都为 1 才能证明软件观察到 OFF → ON。若中间另一使用者上电，该轮不能计为覆盖。
3. 不跳过驱动的原有确认。第二次 MM0、CN1、时钟、回调须逐步成功。若域上电、设备启动或驱动失败，在域锁外撤回仍有的提前请求，保留首次错误。若在途命令占用共享 SH1，第二次 MM0 或 CN1 超时可能使安全撤回也失败，此时记录错误，不能强行清除在途请求。
4. [检查脚本](../scripts/probes/check-phb110-mm0-cycle.py)要求同一任务的两笔 MM0 申请各有独立 IRQ 及完成记录，域状态转换夹在两者之间，之后才有 CN1 和 `gdsc-resume`。检查自交接后没有新增 MM1 投票。找不到预期通路、跳过提前请求、回执错序和域已开都不能作为通过。这是针对本机的实验钩子，未作为通用电源框架变更部署。

## 离线验证

构建机在 07:33 自动升级 GCC，首个构建因工具链版本变化停止。用本机缓存的已核验安装包在私有挂载空间临时使用 Ubuntu GCC `13.3.0-6ubuntu2~24.04.1`，保留宿主机新版。P2、P3 为两个独立构建目录，P4 用[入库的隔离脚本](../scripts/probes/with-phb110-gcc.sh)再次复现。三者是同一版，均校验原始基线，未修改原有摘要要求。

- 三次构建的 15 项摘要一致。[首次比对](../build/mm-lab-20261214/check-P.log)和[第三次复现](../build/mm-lab-20261214/check-P4.log)均通过。MSM、Iris 模块、设备树、内存盘和交接脚本与 G 相同。P 启动镜像 SHA-256 为 `1e130b9e5ca0b454bddb177bcbd310fe1c3f1f31a42d3f0cf5347b13aa16f5cd`，内核 notes 为 `1e3104e7447df7232c1412e873e614a6de5fdd8ba01d1849eeb8e616772ce171`。
- [模拟启动](../build/mm-lab-20261214/qemu-P.log)两次正常、两次错误输入拦截，四次写入范围检查通过。[驱动回调](../build/mm-lab-20261214/func-P.log)、[显示提交保护](../build/mm-lab-20261214/commit-P.log)通过。[D 回放](../build/mm-lab-20261214/replay-P.log)39 笔原始投票一致，该回放不执行新增的通用电源域回调。
- [ARM64 集成测试](../scripts/probes/test-phb110-before-gdsc.py)从实际构建提取通用电源域、显示驱动、互连和投票函数。电源域、锁、设备资源及控制器响应由测试桩模拟。[128 次正常循环和 15 个故障或边界场景](../build/mm-lab-20261214/before-P.log)通过。包括提前的内存及 MM0 超时、上电失败、驱动复核失败、CN1 超时、时钟失败、撤回失败、未满足条件和并发上电。首次 MM0 单独超时未打开显示域，模拟 CPU 请求仍能通过。后续复核超时仍可能牵连共享通路。
- [8 组日志测试](../build/mm-lab-20261214/sim-P.log)已通过，包括拒绝缺少标记、上电与回执顺序颠倒、伪造重申请、MM1 中途变化等。旧 17 份记录重新生成的摘要表与已提交版本相同。F1.1 和 M 连续重启记录回归通过。

### 在测试机复核

从 WSL 里的仓库内层目录运行。依赖此前的基线、原厂存档、命令表和实机日志。原始记录和启动镜像仅保留在测试机。隔离脚本只用现有缓存，不安装包。指定新的输出目录即可重建。

```sh
d=/opt/salami-build/boot-repro-20261213
a=/opt/salami-build/phosh-hardened-mdss-icc-modclk-20261210/work
new=/opt/salami-build/mm-lab-20261214
b=build/mm-lab-20261214
pin=scripts/probes/with-phb110-gcc.sh
bash "$pin" bash scripts/rebuild-phb110-boot.sh "$d/base1" "$a" "$new/repro-P" --lab P
cmp "$new/build-P2/SHA256SUMS" "$new/repro-P/SHA256SUMS"
bash "$pin" python3 -B scripts/probes/test-phb110-stock-power.py \
  ../build/phb110-stock831-crosscheck-20261213/op-modules/vendor/qcom "$b/P/msm_kms.h"
bash "$pin" python3 -B scripts/probes/test-phb110-before-gdsc.py \
  "$d/port1/kernel" "$new/repro-P" build/rpmh-field-20261207/stock-rpmh-command-database.txt \
  "$b/G/failure.log" "$b/series-O1/O/idle-mid.log"
python3 -B scripts/probes/test-phb110-mm0-cycle.py -v
```

## 12 月 14 日首次实机记录（北京时间）

**P 启动未能验收，60 秒挂起与唤醒未执行。重启后已确认回到原内置版。** 本轮按日志验收。P 没有传回新的内核启动标识、面板状态或 MM0 记录，不能判定实屏，也不能把本次计入 [G 至 O 的 17 轮唤醒记录](phb110-mm-evidence-2026-12-14.tsv)。

- 08:04:54 内置系统通过机型、根盘、`boot_a` 和 16 项摘要检查。08:06:19 确认空闲，随后同步文件系统，正常重启到引导程序。[主机记录](../build/mm-lab-20261214/series-P1/P/events.log)显示当前 A 槽可启动，08:06:34 唯一一次 `fastboot boot` 的传输和启动请求均返回 OKAY。未刷写分区或切槽。
- [Windows USB 记录](../build/mm-lab-20261214/series-P1/usb-timeline.log)显示原 USB 网卡在 08:06:24 离线，引导程序于 08:06:28 出现，08:06:35 离线。到 08:19:10 核查时仍未观察到新的手机 USB 设备。08:12:54 启动检查超时。试验前内置系统的[内核记录](../build/mm-lab-20261214/series-P1/relay.log)停在正常关机同步阶段，不能用来定位 P 停在何处。
- [挂起脚本](../build/mm-lab-20261214/series-P1/window.py)只在系统上线并通过预检后才设置试验结束的重启定时器。本轮没有进入该脚本。初始内存盘的恢复计时在[切换根盘前](../build/mm-lab-20261214/P/handoff#L230)取消，不能保证启动后自动重启。

### 如何区分启动和唤醒故障

[复核 H、O、P 的实发镜像](../build/mm-lab-20261214/series-P1/packaging.log)，三者的启动头页、内核配置、设备树、初始内存盘、交接脚本和 MSM、Iris 模块相同，每个镜像内的内核数据都与各自构建的 Image 一致。该结果不能排除内核行为或启动时序差异。

[H 至 O 的八次首启](../build/mm-lab-20261214/series-P1/boot-comparison.csv)从引导程序返回到主机首次读出新系统用时 61.4 至 69.6 秒。按各自的内核运行时间，首次读出在 59.9 至 68.1 秒，启动带宽交接在约 121.8 秒，首次记录 MM0 归零在 约 189.8 至 245.4 秒。P 的[提前申请分支](../patches/salami-mm0-before-gdsc.patch)要求交接完成且之后已成功撤回 MM0。没有证据说明本轮执行到了 `pre-gdsc`，也不能排除设备已启动但通信中断。

### 恢复与后续判定

机主反馈手机已重启。[USB 网卡](../build/mm-lab-20261214/series-P1/usb-status-return.log)于 08:23:10 重新出现，08:23:50 [重新认证](../build/mm-lab-20261214/series-P1/events.log)。新启动标识 `213e7d66`、内核 notes 与内置版匹配。未再次发出重启指令。第 78 秒[采到登录界面、面板开启和背光 102](../build/mm-lab-20261214/series-P1/observed-return/display.log)，随后按空闲策略[熄屏](../build/mm-lab-20261214/series-P1/observed-return/window.log)，MDSS 始终处于常开控制。这里没有做运行时挂起。

[持久日志](../build/mm-lab-20261214/series-P1/observed-return/monotonic.log)中上一轮是试验前的内置版 `cf421ab3`，中间没有 P 的启动记录。恢复初期手机尚未校时，按主机时间、启动标识和内核运行时间对齐。P 的[内核配置和设备树](../build/mm-lab-20261214/series-P1/kernel-context.log)启用 ramoops 控制台并预留 2 MiB。恢复后 pstore 为空，systemd 归档也未找到 P 的记录。缺少日志不足以证明故障发生在挂载根盘前。

08:25:47 [内置版复核](../build/mm-lab-20261214/series-P1/observed-return/installed.log)通过，含 16 项摘要与 64 KiB UFS 直读。第 121.8 秒释放启动带宽保护，未见 MM0 卡死、显示超时、存储错误或阻塞线程。相对试验前多出一组 [PCIe 非致命完成超时](../build/mm-lab-20261214/series-P1/observed-return/restored-reviewed.log)，与[历史记录](../build/mm-lab-20261213/night-f1-1/v2/after-net.log)逐行一致。[第 203 秒复查](../build/mm-lab-20261214/series-P1/observed-return/final-health.log)计数仍为 1，Wi-Fi、蜂窝网络已连接，蓝牙和 GPU 准备服务正常，无遗留重启定时器。

后续有完整的真实归零记录时，使用 `--before-gdsc` 复核。首次提前申请单独超时可另传 `--expect-timeout` 核对寄存器。未经确认的启动不进入连续重启验收。
